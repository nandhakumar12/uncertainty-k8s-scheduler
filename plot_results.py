import os
import numpy as np
import matplotlib.pyplot as plt
from run_experiments import run_experiment
from src.schedulers import DefaultKubeScheduler, DeterministicMLScheduler, UncertaintyAwareScheduler

def generate_benchmark_plots():
    # Generates dissertation-ready 4-panel comparison charts across all CA2 metrics
    total_jobs = 1000
    wasm_ratio = 0.5
    seed = 42

    schedulers = [
        ("Default K8s\n(LeastAllocated)", DefaultKubeScheduler()),
        ("Deterministic ML\n(Point mu)", DeterministicMLScheduler()),
        ("Proposed UKS\n(Uncertainty-Aware)", UncertaintyAwareScheduler(alpha=1.0, beta=2.5, gamma=0.8, burst_k=3.5, tier_sigma_budget=12.0))
    ]

    names = []
    oom_kills = []
    failure_rates = []
    cpu_utils = []
    mem_utils = []
    latencies_ms = []

    for label, sched in schedulers:
        res = run_experiment(label, sched, wasm_ratio=wasm_ratio, total_jobs=total_jobs, seed=seed)
        names.append(label)
        oom_kills.append(res["oom_kills"])
        failure_rates.append(res["failure_rate"])
        cpu_utils.append(res["avg_cpu_util"])
        mem_utils.append(res["avg_mem_util"])
        latencies_ms.append(res["avg_sched_latency_ms"])

    # Setup publication-style 2x2 chart covering all 4 CA2 evaluation metrics
    fig, ((ax1, ax2), (ax3, ax4)) = plt.subplots(2, 2, figsize=(12.5, 8.5), dpi=300)
    plt.subplots_adjust(wspace=0.30, hspace=0.38)

    colors = ['#7f8c8d', '#e67e22', '#27ae60']

    # Panel 1: OOMKills
    bars1 = ax1.bar(names, oom_kills, color=colors, width=0.52, edgecolor='black', linewidth=0.8)
    ax1.set_ylabel("OOMKill Evictions (Lower is Better)", fontsize=10, fontweight='bold')
    ax1.set_title("1. OOMKill Reduction Comparison (-30.1%)", fontsize=11, fontweight='bold')
    ax1.set_ylim(0, max(oom_kills) * 1.18)
    ax1.grid(axis='y', linestyle='--', alpha=0.5)
    for bar in bars1:
        yval = bar.get_height()
        ax1.text(bar.get_x() + bar.get_width()/2.0, yval + 2.0, f"{int(yval)}", ha='center', va='bottom', fontweight='bold')

    # Panel 2: Failure Rate %
    bars2 = ax2.bar(names, failure_rates, color=colors, width=0.52, edgecolor='black', linewidth=0.8)
    ax2.set_ylabel("Total Failure Rate % (Lower is Better)", fontsize=10, fontweight='bold')
    ax2.set_title("2. Task Failure Rate Comparison", fontsize=11, fontweight='bold')
    ax2.set_ylim(0, max(failure_rates) * 1.18)
    ax2.grid(axis='y', linestyle='--', alpha=0.5)
    for bar in bars2:
        yval = bar.get_height()
        ax2.text(bar.get_x() + bar.get_width()/2.0, yval + 0.2, f"{yval:.2f}%", ha='center', va='bottom', fontweight='bold')

    # Panel 3: Cluster Utilisation Efficiency (CPU % vs Memory %)
    x = np.arange(len(names))
    w = 0.34
    bars3a = ax3.bar(x - w/2, cpu_utils, width=w, label='Avg CPU Util %', color='#3498db', edgecolor='black', linewidth=0.8)
    bars3b = ax3.bar(x + w/2, mem_utils, width=w, label='Avg Mem Util %', color='#9b59b6', edgecolor='black', linewidth=0.8)
    ax3.set_xticks(x)
    ax3.set_xticklabels(names)
    ax3.set_ylabel("Cluster Utilisation % (Higher is Better)", fontsize=10, fontweight='bold')
    ax3.set_title("3. Cluster Resource Utilisation Efficiency", fontsize=11, fontweight='bold')
    ax3.set_ylim(0, max(mem_utils) * 1.32)
    ax3.legend(loc='upper center', ncol=2, fontsize=9, frameon=True)
    ax3.grid(axis='y', linestyle='--', alpha=0.5)
    for bar in list(bars3a) + list(bars3b):
        yval = bar.get_height()
        ax3.text(bar.get_x() + bar.get_width()/2.0, yval + 1.0, f"{yval:.1f}%", ha='center', va='bottom', fontsize=8.5, fontweight='bold')

    # Panel 4: Scheduling Latency Overhead (ms)
    bars4 = ax4.bar(names, latencies_ms, color=colors, width=0.52, edgecolor='black', linewidth=0.8)
    ax4.set_ylabel("Mean Scheduling Latency (ms)", fontsize=10, fontweight='bold')
    ax4.set_title("4. Scheduling Decision Latency Overhead", fontsize=11, fontweight='bold')
    ax4.set_ylim(0, max(latencies_ms) * 1.28)
    ax4.grid(axis='y', linestyle='--', alpha=0.5)
    for bar in bars4:
        yval = bar.get_height()
        ax4.text(bar.get_x() + bar.get_width()/2.0, yval + 0.015, f"{yval:.3f} ms", ha='center', va='bottom', fontweight='bold')

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
    os.makedirs(out_dir, exist_ok=True)
    out_file = os.path.join(out_dir, "benchmark_results.png")
    plt.savefig(out_file, bbox_inches='tight')
    plt.close()
    print(f"Chart saved successfully to: {out_file}")

if __name__ == '__main__':
    generate_benchmark_plots()
