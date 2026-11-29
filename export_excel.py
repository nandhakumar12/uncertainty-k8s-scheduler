import os
import pandas as pd
from src.bnn_model import BayesianSchedulerPredictor
from src.data_loader import GoogleTraceLoader
from src.schedulers import DefaultKubeScheduler, DeterministicMLScheduler, UncertaintyAwareScheduler
from run_experiments import run_experiment

# Exports BNN predictions (mu, sigma), Docker vs Wasm summary, and CA2 benchmark table to Excel
def export_to_excel():
    predictor = BayesianSchedulerPredictor(random_seed=42)
    loader = GoogleTraceLoader(wasm_ratio=0.5, random_seed=42)

    rows = []
    for _ in range(1000):
        job = loader.generate_job()
        mu, sigma = predictor.predict(job)
        rows.append({
            "job_id": job.job_id,
            "job_type": job.job_type,
            "cpu_req": job.cpu_req,
            "mem_req": job.mem_req,
            "true_runtime": round(job.true_runtime, 3),
            "burst_ratio": round(job.burst_ratio, 3),
            "predicted_mu": round(mu, 4),
            "predicted_sigma": round(sigma, 4),
            "safety_buffer_3.5x": round(3.5 * sigma, 4)
        })

    df = pd.DataFrame(rows)

    # Group summary comparing Docker vs Wasm uncertainty
    summary = df.groupby("job_type").agg(
        job_count=("job_id", "count"),
        avg_mem_req=("mem_req", "mean"),
        avg_true_runtime=("true_runtime", "mean"),
        avg_burst_ratio=("burst_ratio", "mean"),
        avg_mu=("predicted_mu", "mean"),
        avg_sigma=("predicted_sigma", "mean"),
        max_sigma=("predicted_sigma", "max"),
        avg_safety_buffer=("safety_buffer_3.5x", "mean")
    ).round(4).reset_index()

    # Run full 1,000-job benchmark comparison across all 3 schedulers
    schedulers = [
        ("Default Kube-Scheduler (LeastAllocated)", DefaultKubeScheduler()),
        ("Deterministic ML Scheduler (Point mu)", DeterministicMLScheduler()),
        ("Uncertainty-Aware Scheduler (Proposed UKS)", UncertaintyAwareScheduler(alpha=1.0, beta=2.5, gamma=0.8, burst_k=3.5, tier_sigma_budget=12.0)),
    ]
    bench_rows = []
    for label, sched in schedulers:
        r = run_experiment(label, sched, wasm_ratio=0.5, total_jobs=1000, seed=42)
        bench_rows.append({
            "scheduler": r["name"],
            "total_jobs": r["total_jobs"],
            "completed": r["completed"],
            "oom_kills": r["oom_kills"],
            "pending": r["pending"],
            "failure_rate_pct": round(r["failure_rate"], 2),
            "makespan_s": round(r["makespan"], 2),
            "avg_cpu_util_pct": round(r["avg_cpu_util"], 2),
            "avg_mem_util_pct": round(r["avg_mem_util"], 2),
            "mean_sched_latency_ms": round(r["avg_sched_latency_ms"], 3),
            "p95_sched_latency_ms": round(r["p95_sched_latency_ms"], 3),
            "budget_redirects": r["budget_redirects"],
        })
    bench_df = pd.DataFrame(bench_rows)

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
    os.makedirs(out_dir, exist_ok=True)
    complete_xlsx = os.path.join(out_dir, "uks_complete_results.xlsx")
    bench_csv = os.path.join(out_dir, "ca2_benchmark_results.csv")
    csv_path = os.path.join(out_dir, "bnn_predictions.csv")

    df.to_csv(csv_path, index=False)
    bench_df.to_csv(bench_csv, index=False)
    with pd.ExcelWriter(complete_xlsx, engine="openpyxl") as writer:
        bench_df.to_excel(writer, sheet_name="CA2_Benchmark_Comparison", index=False)
        summary.to_excel(writer, sheet_name="Docker_vs_Wasm_Summary", index=False)
        df.to_excel(writer, sheet_name="BNN_Predictions", index=False)

    print(f"Saved Complete Excel: {complete_xlsx}")
    print(f"Saved Benchmark CSV:  {bench_csv}")
    print(f"Saved BNN CSV:        {csv_path}")
    print("\nSummary (Docker vs Wasm):")
    print(summary.to_string(index=False))
    print("\nCA2 Benchmark Comparison:")
    print(bench_df.to_string(index=False))

if __name__ == "__main__":
    export_to_excel()
