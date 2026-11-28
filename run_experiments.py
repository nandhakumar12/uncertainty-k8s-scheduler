import simpy
from src.simulator import KubernetesSimulator
from src.schedulers import DefaultKubeScheduler, DeterministicMLScheduler, UncertaintyAwareScheduler

def run_experiment(scheduler_name, scheduler_instance, wasm_ratio=0.5, total_jobs=1000, seed=42):
    # Runs one full simulation and returns the key metrics
    env = simpy.Environment()
    sim = KubernetesSimulator(env, scheduler=scheduler_instance, wasm_ratio=wasm_ratio, random_seed=seed)

    env.process(sim.job_arrival_process(total_jobs_to_run=total_jobs))
    env.run()

    total_failures = sim.oom_kills + sim.pending_rejections
    failure_rate = (total_failures / sim.total_jobs) * 100.0
    oom_rate = (sim.oom_kills / sim.total_jobs) * 100.0

    return {
        "name": scheduler_name,
        "total_jobs": sim.total_jobs,
        "completed": sim.jobs_completed,
        "oom_kills": sim.oom_kills,
        "oom_rate": oom_rate,
        "pending": sim.pending_rejections,
        "total_failures": total_failures,
        "failure_rate": failure_rate,
        "makespan": env.now,
        "avg_cpu_util": sim.get_avg_cpu_utilization(),
        "avg_mem_util": sim.get_avg_mem_utilization(),
        "avg_sched_latency_ms": sim.get_avg_scheduling_latency_ms(),
        "p95_sched_latency_ms": sim.get_p95_scheduling_latency_ms(),
        "budget_redirects": getattr(scheduler_instance, "budget_redirects", 0),
    }

if __name__ == "__main__":
    total_jobs = 1000
    wasm_ratio = 0.5  # 50/50 Docker and Wasm mix
    seed = 42

    print("=" * 116)
    print(f" UKS RESEARCH BENCHMARK: 1,000 HYBRID WORKLOAD RUN (WASM Ratio: {wasm_ratio*100:.0f}%)")
    print("=" * 116)

    schedulers = [
        ("Default Kube-Scheduler (LeastAllocated)", DefaultKubeScheduler()),
        ("Deterministic ML Scheduler (Point mu)", DeterministicMLScheduler()),
        ("Uncertainty-Aware Scheduler (Proposed)", UncertaintyAwareScheduler(alpha=1.0, beta=2.5, gamma=0.8, burst_k=3.5, tier_sigma_budget=12.0))
    ]

    all_results = []
    for name, sched in schedulers:
        print(f"--> Simulating: {name}...")
        res = run_experiment(name, sched, wasm_ratio=wasm_ratio, total_jobs=total_jobs, seed=seed)
        all_results.append(res)

    print("\n" + "=" * 116)
    print(" EXPERIMENT RESULTS & COMPARATIVE ANALYSIS")
    print("=" * 116)
    header = (
        f"{'Scheduler':<40} | {'Comp':<4} | {'OOMs':<4} | {'Pend':<4} | "
        f"{'Fail Rate':<9} | {'Makespan':<8} | {'CPU Util':<8} | {'Mem Util':<8} | {'Lat (ms)':<8}"
    )
    print(header)
    print("-" * 116)

    for r in all_results:
        row = (
            f"{r['name']:<40} | {r['completed']:<4} | {r['oom_kills']:<4} | {r['pending']:<4} | "
            f"{r['failure_rate']:>6.2f}%   | {r['makespan']:>7.2f}s | {r['avg_cpu_util']:>6.2f}%  | "
            f"{r['avg_mem_util']:>6.2f}%  | {r['avg_sched_latency_ms']:>6.3f}ms"
        )
        print(row)

    print("=" * 116)

    # How much better did the proposed scheduler do?
    def_res = all_results[0]
    prop_res = all_results[2]
    def_oom = def_res["oom_kills"]
    prop_oom = prop_res["oom_kills"]
    oom_reduction = ((def_oom - prop_oom) / max(1, def_oom)) * 100.0

    print("\n[KEY RESEARCH FINDING]")
    print(f"* Proposed scheduler reduced OOMKills by {oom_reduction:.1f}% ({def_oom} -> {prop_oom})")
    print(f"* Cluster utilization improved: CPU {def_res['avg_cpu_util']:.2f}% -> {prop_res['avg_cpu_util']:.2f}%, Mem {def_res['avg_mem_util']:.2f}% -> {prop_res['avg_mem_util']:.2f}%")
    print(f"* Mean BNN scheduling latency overhead: {prop_res['avg_sched_latency_ms']:.3f} ms (p95: {prop_res['p95_sched_latency_ms']:.3f} ms)")
    print(f"* Cross-cluster tier uncertainty budget (<=12.0 sigma) triggered {prop_res['budget_redirects']} proactive redirects.")
    print("=" * 116)
