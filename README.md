# Uncertainty-Aware Kubernetes Scheduler (UKS)

UKS is a Kubernetes scheduler designed for clusters that run both **Docker** containers and **WebAssembly (WasmEdge)** workloads together. Instead of trusting static YAML memory requests alone or relying on a single average ML prediction, UKS estimates runtime uncertainty before placing a pod on a node.

## Why Default Scheduling Falls Short

- **Static requests miss runtime bursts:** The default `kube-scheduler` (`LeastAllocated`) only checks declared `CPU` and `memory` requests. Volatile Docker jobs can spike well above their request (`1.25x` to `1.65x` in `35%` of runs in `src/simulator.py`), causing kernel `OOMKills`.
- **Point-prediction ML misses tail spikes:** Predicting only an expected mean (`mu`) still places unpredictable Docker jobs onto tight nodes. In our `1,000`-job benchmark, both default Kubernetes and deterministic ML suffered the same `103` `OOMKills`.
- **Docker and Wasm behave differently:** Lightweight Wasm tasks stay tightly bounded (`0.95x` to `1.05x`), while heavy Docker workloads carry higher variance and should not be stacked together on the same server.

## How UKS Works

1. **Bayesian Runtime & Uncertainty Estimation (`src/bnn_model.py`)**
   - A 2-layer NumPy neural network (`3 -> 64 -> 32 -> 1`) trained on Google Cluster Trace v3 workload profiles runs `30` stochastic forward passes with Monte Carlo Dropout (`dropout_rate = 0.15`) at prediction time.
   - This produces both the expected demand (`mu`) and predictive spread (`sigma`) in roughly `0.5–1.5 ms`.

2. **Three-Stage Risk-Aware Placement (`src/schedulers.py`)**
   - **Phase 0 (Cross-Tier Uncertainty Budget):** Tracks total `sigma` across cluster tiers (`cloud`, `worker`, `edge`). When a tier crosses `tier_sigma_budget = 12.0`, new jobs are redirected to safer tiers.
   - **Phase 1 (Burst Guardrail):** Checks whether candidate nodes have enough free memory to absorb `job.mem_req + burst_k * sigma` (`burst_k = 3.5`).
   - **Phase 2 (Headroom & Co-Location Scoring):** Ranks nodes using free capacity (`alpha = 1.0`), burst deficit penalty (`beta = 2.5`), and active co-location uncertainty penalty (`gamma = 0.8`). Steady Wasm pods pack densely while risky Docker jobs are kept apart.

3. **Kubernetes Integration & Multi-Cluster Routing**
   - **`scheduler_daemon.py`:** Standalone Python scheduler watching pods tagged with `schedulerName: uks-scheduler`.
   - **`go-scheduler-plugin/` + `grpc_bnn_server.py`:** Native Kubernetes `ScorePlugin` calling the Python BNN inference service over gRPC (`port 50051`) and exporting metrics to Prometheus (`port 9109`).
   - **`federation_controller.py`:** Balances workloads across Cloud Docker and Edge Wasm clusters under the `12.0` sigma budget.

## Benchmark Summary (`1,000` Hybrid Docker/Wasm Jobs)

Results from `run_experiments.py` (`50%` Docker / `50%` Wasm, `seed = 42`):

| Scheduler | Completed | OOMKills | Pending | Failure Rate | Avg CPU Util | Avg Mem Util |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| Default K8s (`LeastAllocated`) | 896 | 103 | 1 | 10.40% | 43.48% | 53.47% |
| Deterministic ML (`Point mu`) | 896 | 103 | 1 | 10.40% | 43.48% | 53.47% |
| **UKS (Proposed)** | **928** | **72 (-30.1%)** | **0** | **7.20%** | **44.52%** | **54.58%** |

- **Proactive tier protection:** `13` workloads redirected before exceeding the `12.0` sigma tier budget.
- **Decision speed:** `0.502 ms` mean latency in `results/ca2_benchmark_results.csv` (`1.480 ms` mean, `3.078 ms` p95 on the live Python run).

## Quick Local Simulation

```bash
pip install -r requirements.txt
python run_experiments.py
python federation_controller.py --simulate-multi-cluster
```

## Project Layout

- `src/` — BNN model (`bnn_model.py`), scheduler strategies (`schedulers.py`), SimPy cluster simulator (`simulator.py`), trace loader (`data_loader.py`), and Wasm metrics exporter (`wasm_metrics_exporter.py`).
- `go-scheduler-plugin/` — Custom Kubernetes `kube-scheduler` `ScorePlugin` in Go.
- `grpc_bnn_server.py` & `proto/` — gRPC inference service and Prometheus endpoint.
- `scheduler_daemon.py` & `federation_controller.py` — Live cluster daemon and multi-cluster controller.
- `k8s-manifests/` & `terraform/` — Kubernetes deployment manifests, monitoring, and AWS cluster definitions.
- `results/` — Benchmark CSV and Excel outputs.
