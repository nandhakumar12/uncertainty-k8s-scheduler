import os
import pandas as pd
from src.bnn_model import BayesianSchedulerPredictor
from src.data_loader import GoogleTraceLoader

# Exports BNN predictions (mu, sigma) and summary stats to an Excel file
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

    out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
    os.makedirs(out_dir, exist_ok=True)
    xlsx_path = os.path.join(out_dir, "bnn_predictions.xlsx")
    csv_path = os.path.join(out_dir, "bnn_predictions.csv")

    df.to_csv(csv_path, index=False)
    with pd.ExcelWriter(xlsx_path, engine="openpyxl") as writer:
        df.to_excel(writer, sheet_name="BNN_Predictions", index=False)
        summary.to_excel(writer, sheet_name="Docker_vs_Wasm_Summary", index=False)

    print(f"Saved Excel: {xlsx_path}")
    print(f"Saved CSV:   {csv_path}")
    print("\nSummary (Docker vs Wasm):")
    print(summary.to_string(index=False))

if __name__ == "__main__":
    export_to_excel()
