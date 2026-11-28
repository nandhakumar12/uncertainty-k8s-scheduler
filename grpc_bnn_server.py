"""
Local Python gRPC BNN Inference Server (Port 50051) + Prometheus Metrics (Port 9109).

Serves Bayesian Neural Network predictions (mu, sigma, safety_buffer) to the
Go kube-scheduler ScorePlugin over gRPC without embedding heavy ML runtimes
inside the compiled Go scheduler binary.
"""

import json
import os
import time
import logging
from concurrent import futures
import grpc
from prometheus_client import Counter, Summary, start_http_server

from src.bnn_model import BayesianSchedulerPredictor
from src.data_loader import Job

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [UKS-gRPC] %(message)s"
)
log = logging.getLogger("uks-grpc-server")

GRPC_PORT = int(os.environ.get("UKS_GRPC_PORT", "50051"))
METRICS_PORT = int(os.environ.get("UKS_METRICS_PORT", "9109"))
BURST_K = float(os.environ.get("UKS_BURST_K", "3.5"))

INFERENCE_COUNT = Counter(
    "uks_bnn_grpc_requests_total",
    "Total gRPC uncertainty inference requests handled",
    ["runtime"]
)
INFERENCE_LATENCY_MS = Summary(
    "uks_bnn_inference_latency_ms",
    "Latency of BNN Monte Carlo Dropout inference in milliseconds"
)


class UKSInferenceServicer:
    def __init__(self, predictor):
        self.predictor = predictor

    def predict(self, request_bytes):
        payload = json.loads(request_bytes.decode("utf-8"))
        is_wasm = bool(payload.get("is_wasm", False))
        job = Job(
            job_id=0,
            job_type="wasm" if is_wasm else "docker",
            cpu_req=float(payload.get("cpu_req", 1.0)),
            mem_req=float(payload.get("mem_req_gb", 1.0)),
            true_runtime=0.0
        )

        t0 = time.perf_counter()
        mu, sigma = self.predictor.predict(job)
        latency_ms = (time.perf_counter() - t0) * 1000.0

        runtime_label = "wasm" if is_wasm else "docker"
        INFERENCE_COUNT.labels(runtime=runtime_label).inc()
        INFERENCE_LATENCY_MS.observe(latency_ms)

        response = {
            "predicted_mu": round(mu, 4),
            "predicted_sigma": round(sigma, 4),
            "safety_buffer_gb": round(BURST_K * sigma, 4),
            "inference_latency_ms": round(latency_ms, 4),
        }
        return json.dumps(response).encode("utf-8")


def create_server(port=GRPC_PORT, start_metrics=True):
    if start_metrics:
        start_http_server(METRICS_PORT)
        log.info(f"Prometheus inference metrics listening on :{METRICS_PORT}/metrics")

    log.info("Training BNN predictor from trace dataset...")
    predictor = BayesianSchedulerPredictor(random_seed=42)
    servicer = UKSInferenceServicer(predictor)

    method_handlers = {
        "PredictUncertainty": grpc.unary_unary_rpc_method_handler(
            lambda req, ctx: servicer.predict(req),
            request_deserializer=lambda x: x,
            response_serializer=lambda x: x,
        )
    }
    generic_handler = grpc.method_handlers_generic_handler(
        "uks.UncertaintyPredictor", method_handlers
    )

    server = grpc.server(futures.ThreadPoolExecutor(max_workers=8))
    server.add_generic_rpc_handlers((generic_handler,))
    bound_port = server.add_insecure_port(f"[::]:{port}")
    server.start()
    log.info(f"UKS gRPC BNN inference server ready on port {bound_port}")
    return server, bound_port


def main():
    server, _ = create_server()
    server.wait_for_termination()


if __name__ == "__main__":
    main()
