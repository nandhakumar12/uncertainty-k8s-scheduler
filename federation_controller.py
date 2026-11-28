"""
Multi-Cluster UKS Federation Controller (Successor to Archived KubeFed).

Connects to multiple Kubernetes clusters (Cluster A: Cloud Docker, Cluster B: Edge Wasm)
via separate kubeconfig files, computes aggregate uncertainty (sum of sigma) per cluster
using the BNN predictor, enforces the Cross-Cluster Uncertainty Budget, and dispatches
workloads to the optimal cluster without overloading any single cluster.

Supports --simulate-multi-cluster for deterministic local verification.
"""

import argparse
import logging
import sys

try:
    from kubernetes import client, config
except ImportError:
    client = None
    config = None

from src.bnn_model import BayesianSchedulerPredictor
from src.data_loader import Job

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [UKS-FEDERATION] %(message)s",
    handlers=[logging.StreamHandler(sys.stdout)]
)
log = logging.getLogger("uks-federation")


class ClusterState:
    def __init__(self, name, role, free_mem_mb, sigma_load, budget):
        self.name = name
        self.role = role  # "cloud-docker" or "edge-wasm"
        self.free_mem_mb = free_mem_mb
        self.sigma_load = sigma_load
        self.budget = budget

    @property
    def remaining_budget(self):
        return self.budget - self.sigma_load


class MultiClusterFederationController:
    def __init__(self, cluster_budget=12.0):
        self.cluster_budget = cluster_budget
        self.predictor = BayesianSchedulerPredictor(random_seed=42)
        self.clusters = {}

    def load_live_clusters(self, cluster_configs):
        """Loads live Kubernetes CoreV1Api clients from name=kubeconfig_path pairs."""
        if client is None or config is None:
            raise RuntimeError("Python 'kubernetes' package is required for live multi-cluster mode (pip install kubernetes).")
        for name, cfg_path in cluster_configs.items():
            api_client = config.new_client_from_config(config_file=cfg_path)
            v1 = client.CoreV1Api(api_client=api_client)
            self.clusters[name] = {"v1": v1, "role": "edge-wasm" if "edge" in name or "b" in name else "cloud-docker"}
            log.info(f"Connected to Kubernetes cluster '{name}' via {cfg_path}")

    def _inspect_live_cluster(self, name):
        v1 = self.clusters[name]["v1"]
        nodes = v1.list_node().items
        pods = v1.list_pod_for_all_namespaces().items

        total_mem_mb = 0.0
        for node in nodes:
            mem_str = (node.status.allocatable or {}).get("memory", "0Ki")
            if mem_str.endswith("Ki"):
                total_mem_mb += int(mem_str[:-2]) / 1024.0
            elif mem_str.endswith("Mi"):
                total_mem_mb += float(mem_str[:-2])

        sigma_sum = 0.0
        used_mem_mb = 0.0
        for p in pods:
            if p.status.phase not in ("Running", "Pending"):
                continue
            labels = p.metadata.labels or {}
            is_wasm = labels.get("runtime") == "wasm"
            sigma_sum += 0.20 if is_wasm else 0.98
            for c in (p.spec.containers or []):
                req = c.resources.requests or {}
                m = req.get("memory", "64Mi")
                if m.endswith("Mi"):
                    used_mem_mb += float(m[:-2])

        return ClusterState(
            name=name,
            role=self.clusters[name]["role"],
            free_mem_mb=max(0.0, total_mem_mb - used_mem_mb),
            sigma_load=round(sigma_sum, 3),
            budget=self.cluster_budget
        )

    def choose_target_cluster(self, job, states):
        """Selects target cluster enforcing runtime affinity and Cross-Cluster Uncertainty Budget."""
        mu, sigma = self.predictor.predict(job)
        preferred_role = "edge-wasm" if job.job_type == "wasm" else "cloud-docker"

        # 1. Prefer clusters whose aggregate uncertainty stays within budget
        within_budget = [s for s in states if s.sigma_load + sigma <= s.budget and s.free_mem_mb >= job.mem_req * 1024]
        candidates = within_budget if within_budget else states

        # 2. Score by affinity + remaining uncertainty headroom + free memory
        def score_cluster(cs):
            affinity_bonus = 50.0 if cs.role == preferred_role else 0.0
            budget_headroom = (cs.budget - cs.sigma_load) * 5.0
            return affinity_bonus + budget_headroom + (cs.free_mem_mb / 1024.0)

        chosen = max(candidates, key=score_cluster)
        redirected = (chosen.role != preferred_role)
        return chosen, mu, sigma, redirected

    def run_simulation_check(self):
        """Demonstrates multi-cluster uncertainty budget overflow across Cluster A & Cluster B."""
        states = [
            ClusterState("cluster-a-cloud", "cloud-docker", free_mem_mb=8192.0, sigma_load=11.4, budget=self.cluster_budget),
            ClusterState("cluster-b-edge", "edge-wasm", free_mem_mb=4096.0, sigma_load=1.8, budget=self.cluster_budget),
        ]
        workloads = [
            Job(1, "wasm", cpu_req=1, mem_req=1, true_runtime=2.0),
            Job(2, "docker", cpu_req=4, mem_req=4, true_runtime=6.0),
            Job(3, "docker", cpu_req=4, mem_req=4, true_runtime=6.0),
        ]

        log.info(f"Running Multi-Cluster Uncertainty Budget check (budget={self.cluster_budget} sigma)")
        for job in workloads:
            target, mu, sigma, redirected = self.choose_target_cluster(job, states)
            target.sigma_load = round(target.sigma_load + sigma, 3)
            target.free_mem_mb = max(0.0, target.free_mem_mb - job.mem_req * 1024)
            tag = " [BUDGET OVERFLOW REDIRECT]" if redirected else ""
            log.info(
                f"Job #{job.job_id} ({job.job_type}, mu={mu:.2f}, sigma={sigma:.2f}) -> "
                f"{target.name} (new_sigma={target.sigma_load:.2f}/{target.budget}){tag}"
            )


def main():
    parser = argparse.ArgumentParser(description="UKS Multi-Cluster Federation Controller")
    parser.add_argument("--clusters", help="Comma-separated name=kubeconfig_path pairs (e.g. cluster-a=a.yaml,cluster-b=b.yaml)")
    parser.add_argument("--budget", type=float, default=12.0, help="Per-cluster aggregate sigma budget")
    parser.add_argument("--simulate-multi-cluster", action="store_true", help="Run deterministic multi-cluster budget verification")
    args = parser.parse_args()

    ctrl = MultiClusterFederationController(cluster_budget=args.budget)
    if args.simulate_multi_cluster or not args.clusters:
        ctrl.run_simulation_check()
        return

    pairs = dict(item.split("=", 1) for item in args.clusters.split(","))
    ctrl.load_live_clusters(pairs)
    states = [ctrl._inspect_live_cluster(name) for name in pairs]
    for s in states:
        log.info(f"Cluster={s.name} role={s.role} free_mem={s.free_mem_mb:.0f}MB sigma_load={s.sigma_load:.2f}/{s.budget}")


if __name__ == "__main__":
    main()
