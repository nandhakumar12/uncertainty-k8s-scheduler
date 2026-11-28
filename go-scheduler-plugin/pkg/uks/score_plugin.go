package uks

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"sync"
	"time"

	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
	"google.golang.org/grpc/encoding"
	v1 "k8s.io/api/core/v1"
	"k8s.io/apimachinery/pkg/runtime"
	"k8s.io/klog/v2"
	"k8s.io/kubernetes/pkg/scheduler/framework"
)

const (
	// Name is the Kubernetes Scheduler Framework plugin name
	Name             = "UKSUncertaintyScore"
	stateKey         = "uks-bnn-prediction"
	defaultGRPCAddr  = "127.0.0.1:50051"
	grpcMethod       = "/uks.UncertaintyPredictor/PredictUncertainty"
	defaultAlpha     = 1.0
	defaultBeta      = 2.5
	defaultGamma     = 0.8
	defaultBurstK    = 3.5
)

// jsonCodec allows Go gRPC clients to exchange JSON payloads directly with grpc_bnn_server.py
type jsonCodec struct{}

func (jsonCodec) Marshal(v any) ([]byte, error)   { return json.Marshal(v) }
func (jsonCodec) Unmarshal(d []byte, v any) error { return json.Unmarshal(d, v) }
func (jsonCodec) Name() string                    { return "json" }

func init() {
	encoding.RegisterCodec(jsonCodec{})
}

type workloadFeatures struct {
	PodName   string  `json:"pod_name"`
	Namespace string  `json:"namespace"`
	CpuReq    float64 `json:"cpu_req"`
	MemReqGB  float64 `json:"mem_req_gb"`
	IsWasm    bool    `json:"is_wasm"`
}

type uncertaintyResponse struct {
	PredictedMu        float64 `json:"predicted_mu"`
	PredictedSigma     float64 `json:"predicted_sigma"`
	SafetyBufferGB     float64 `json:"safety_buffer_gb"`
	InferenceLatencyMs float64 `json:"inference_latency_ms"`
}

func (u *uncertaintyResponse) Clone() framework.StateData {
	c := *u
	return &c
}

// Plugin implements PreScore, Score, and ScoreExtensions for uncertainty-aware placement
type Plugin struct {
	handle   framework.Handle
	grpcAddr string
	mu       sync.Mutex
	conn     *grpc.ClientConn
}

var (
	_ framework.PreScorePlugin  = &Plugin{}
	_ framework.ScorePlugin     = &Plugin{}
	_ framework.ScoreExtensions = &Plugin{}
)

// New initializes the UKS ScorePlugin and establishes a lazy gRPC channel to the BNN sidecar
func New(_ context.Context, _ runtime.Object, h framework.Handle) (framework.Plugin, error) {
	addr := os.Getenv("UKS_BNN_GRPC_ADDR")
	if addr == "" {
		addr = defaultGRPCAddr
	}
	klog.InfoS("Initialised UKS Go ScorePlugin", "grpcAddr", addr)
	return &Plugin{handle: h, grpcAddr: addr}, nil
}

func (p *Plugin) Name() string { return Name }

func (p *Plugin) getConn() (*grpc.ClientConn, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.conn != nil {
		return p.conn, nil
	}
	conn, err := grpc.NewClient(
		p.grpcAddr,
		grpc.WithTransportCredentials(insecure.NewCredentials()),
		grpc.WithDefaultCallOptions(grpc.ForceCodec(jsonCodec{})),
	)
	if err != nil {
		return nil, err
	}
	p.conn = conn
	return conn, nil
}

// PreScore performs a single asynchronous-bounded gRPC call to fetch BNN (mu, sigma) per pod
func (p *Plugin) PreScore(ctx context.Context, state *framework.CycleState, pod *v1.Pod, _ []*framework.NodeInfo) *framework.Status {
	var cpuCores, memBytes float64
	for _, c := range pod.Spec.Containers {
		if req := c.Resources.Requests; req != nil {
			cpuCores += float64(req.Cpu().MilliValue()) / 1000.0
			memBytes += float64(req.Memory().Value())
		}
	}
	isWasm := pod.Labels["runtime"] == "wasm" || pod.Spec.RuntimeClassName != nil && *pod.Spec.RuntimeClassName == "wasmedge"

	req := &workloadFeatures{
		PodName:   pod.Name,
		Namespace: pod.Namespace,
		CpuReq:    math.Max(0.1, cpuCores),
		MemReqGB:  math.Max(0.016, memBytes/(1024*1024*1024)),
		IsWasm:    isWasm,
	}

	resp := &uncertaintyResponse{PredictedMu: 2.0, PredictedSigma: 0.5, SafetyBufferGB: defaultBurstK * 0.5}
	conn, err := p.getConn()
	if err == nil {
		rpcCtx, cancel := context.WithTimeout(ctx, 50*time.Millisecond)
		defer cancel()
		if invokeErr := conn.Invoke(rpcCtx, grpcMethod, req, resp); invokeErr != nil {
			klog.V(3).InfoS("UKS gRPC fallback used", "pod", pod.Name, "err", invokeErr)
		}
	}

	state.Write(stateKey, resp)
	return nil
}

// Score evaluates node headroom against the BNN burst safety margin and co-location uncertainty
func (p *Plugin) Score(_ context.Context, state *framework.CycleState, pod *v1.Pod, nodeName string) (int64, *framework.Status) {
	nodeInfo, err := p.handle.SnapshotSharedLister().NodeInfos().Get(nodeName)
	if err != nil {
		return 0, framework.AsStatus(fmt.Errorf("getting node %q from snapshot: %w", nodeName, err))
	}

	predAny, err := state.Read(stateKey)
	pred, ok := predAny.(*uncertaintyResponse)
	if err != nil || !ok {
		return 50, nil
	}

	allocMemGB := float64(nodeInfo.Allocatable.Memory) / (1024 * 1024 * 1024)
	reqMemGB := float64(nodeInfo.Requested.Memory) / (1024 * 1024 * 1024)
	freeMemGB := math.Max(0, allocMemGB-reqMemGB)

	allocCPU := float64(nodeInfo.Allocatable.MilliCPU) / 1000.0
	reqCPU := float64(nodeInfo.Requested.MilliCPU) / 1000.0
	freeCPU := math.Max(0, allocCPU-reqCPU)

	var podMemReqGB float64
	for _, c := range pod.Spec.Containers {
		if req := c.Resources.Requests; req != nil {
			podMemReqGB += float64(req.Memory().Value()) / (1024 * 1024 * 1024)
		}
	}

	// Estimate node co-location risk from existing pods running on the node
	colocationRisk := float64(len(nodeInfo.Pods)) * 0.35
	remaining := freeMemGB - (podMemReqGB + pred.SafetyBufferGB)

	var riskPenalty float64
	if remaining < 0 {
		riskPenalty = defaultBeta * math.Abs(remaining) * 10.0
	}

	rawScore := defaultAlpha*(freeCPU+freeMemGB*2.0) - riskPenalty - defaultGamma*colocationRisk
	return int64(math.Round(rawScore * 100.0)), nil
}

func (p *Plugin) ScoreExtensions() framework.ScoreExtensions { return p }

// NormalizeScore scales raw UKS scores into Kubernetes standard [0, 100] range
func (p *Plugin) NormalizeScore(_ context.Context, _ *framework.CycleState, _ *v1.Pod, scores framework.NodeScoreList) *framework.Status {
	if len(scores) == 0 {
		return nil
	}
	minScore, maxScore := scores[0].Score, scores[0].Score
	for _, s := range scores {
		if s.Score < minScore {
			minScore = s.Score
		}
		if s.Score > maxScore {
			maxScore = s.Score
		}
	}
	span := maxScore - minScore
	for i := range scores {
		if span == 0 {
			scores[i].Score = framework.MaxNodeScore
		} else {
			scores[i].Score = ((scores[i].Score - minScore) * framework.MaxNodeScore) / span
		}
	}
	return nil
}
