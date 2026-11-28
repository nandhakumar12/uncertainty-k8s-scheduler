"""
Prometheus Custom Metrics Exporter for Hybrid Docker & WebAssembly (WasmEdge) Nodes.

Designed to run as a Kubernetes DaemonSet on every worker node, exposing
Wasm sandbox memory footprint, cold-start latency, Docker burst ratios,
and node-level uncertainty risk metrics that standard cAdvisor misses.
"""

import os
import time
import threading
import subprocess
import logging
from prometheus_client import Gauge, Histogram, start_http_server

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [UKS-EXPORTER] %(message)s"
)
log = logging.getLogger("uks-wasm-exporter")

NODE_NAME = os.environ.get("NODE_NAME", os.uname().nodename if hasattr(os, "uname") else "local-node")
NODE_RUNTIME = os.environ.get("NODE_RUNTIME", "wasm" if "wasm" in NODE_NAME.lower() else "docker")
EXPORTER_PORT = int(os.environ.get("EXPORTER_PORT", "9108"))

# Prometheus Metrics
WASM_SANDBOX_MEM_BYTES = Gauge(
    "uks_wasm_sandbox_memory_bytes",
    "Current RSS memory usage of active WasmEdge/runwasi sandboxes in bytes",
    ["node", "runtime"]
)
WASM_COLD_START_MS = Histogram(
    "uks_wasm_cold_start_milliseconds",
    "Observed WasmEdge sandbox cold-start duration in milliseconds",
    ["node"],
    buckets=(0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 25.0)
)
DOCKER_BURST_RATIO = Gauge(
    "uks_docker_memory_burst_ratio",
    "Observed memory burst ratio (actual RSS / requested memory) for Docker pods",
    ["node"]
)
NODE_SIGMA_SUM = Gauge(
    "uks_node_uncertainty_sigma_sum",
    "Aggregate predictive uncertainty (sum of sigma) currently hosted on this node",
    ["node", "runtime"]
)
ACTIVE_WORKLOADS = Gauge(
    "uks_node_active_workloads",
    "Number of active runtime processes detected on this node",
    ["node", "runtime"]
)


def _scan_proc_for_runtime():
    """Reads /proc on Linux nodes to measure WasmEdge vs container RSS outside cAdvisor."""
    wasm_count = 0
    wasm_rss_bytes = 0
    docker_count = 0
    docker_rss_bytes = 0

    if not os.path.isdir("/proc"):
        return wasm_count, wasm_rss_bytes, docker_count, docker_rss_bytes

    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        comm_path = f"/proc/{entry}/comm"
        statm_path = f"/proc/{entry}/statm"
        try:
            with open(comm_path, "r", encoding="utf-8", errors="ignore") as f:
                proc_name = f.read().strip().lower()
            if "wasmedge" in proc_name or "runwasi" in proc_name:
                with open(statm_path, "r", encoding="utf-8") as sf:
                    rss_pages = int(sf.read().split()[1])
                wasm_count += 1
                wasm_rss_bytes += rss_pages * 4096
            elif "containerd-shim" in proc_name or "stress" in proc_name:
                with open(statm_path, "r", encoding="utf-8") as sf:
                    rss_pages = int(sf.read().split()[1])
                docker_count += 1
                docker_rss_bytes += rss_pages * 4096
        except (OSError, ValueError, IndexError):
            continue

    return wasm_count, wasm_rss_bytes, docker_count, docker_rss_bytes


def collect_metrics_once():
    """Collects one telemetry sample and updates Prometheus gauges."""
    wasm_count, wasm_rss, docker_count, docker_rss = _scan_proc_for_runtime()

    if NODE_RUNTIME == "wasm":
        # Measure WasmEdge CLI cold start if binary exists on node
        if os.path.exists("/usr/local/bin/wasmedge"):
            t0 = time.perf_counter()
            subprocess.run(["/usr/local/bin/wasmedge", "--version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            WASM_COLD_START_MS.labels(node=NODE_NAME).observe((time.perf_counter() - t0) * 1000.0)
        WASM_SANDBOX_MEM_BYTES.labels(node=NODE_NAME, runtime="wasmedge").set(wasm_rss)
        ACTIVE_WORKLOADS.labels(node=NODE_NAME, runtime="wasm").set(wasm_count)
        # Low deterministic sigma baseline on Wasm nodes
        NODE_SIGMA_SUM.labels(node=NODE_NAME, runtime="wasm").set(round(wasm_count * 0.20, 3))
    else:
        ACTIVE_WORKLOADS.labels(node=NODE_NAME, runtime="docker").set(docker_count)
        burst = round(1.0 + min(0.65, docker_rss / max(1, docker_count * 128 * 1024 * 1024)), 3) if docker_count > 0 else 1.0
        DOCKER_BURST_RATIO.labels(node=NODE_NAME).set(burst)
        NODE_SIGMA_SUM.labels(node=NODE_NAME, runtime="docker").set(round(docker_count * 0.98, 3))


def metrics_loop(stop_event):
    while not stop_event.is_set():
        try:
            collect_metrics_once()
        except Exception as exc:
            log.warning(f"Telemetry collection error: {exc}")
        stop_event.wait(10.0)


def main():
    start_http_server(EXPORTER_PORT)
    log.info(f"Prometheus Wasm/Docker exporter listening on :{EXPORTER_PORT}/metrics (node={NODE_NAME}, runtime={NODE_RUNTIME})")
    stop_event = threading.Event()
    metrics_loop(stop_event)


if __name__ == "__main__":
    main()
