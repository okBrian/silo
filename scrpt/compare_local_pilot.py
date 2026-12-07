#!/usr/bin/env python3
"""Check matched pilot inputs and summarize reconciled per-run metrics."""

import argparse
import csv
import hashlib
import json
from pathlib import Path


def input_sequences(path):
    phases = {}
    with path.open(encoding="utf-8", newline="") as source:
        for row in csv.DictReader(source, delimiter="\t"):
            phase = phases.setdefault(row["phase"], {"high": [], "low": {}})
            if row["priority"] == "high":
                phase["high"].append((
                    int(row["request_id"]), int(row["scheduled_ns"]), row["batch_id"],
                    row["type"], row["worker"], row["home_warehouse"], row["input_seed"]))
            elif row["type"] == "Q2":
                phase["low"].setdefault(row["worker"], []).append(
                    (int(row["request_id"]), row["input_seed"]))
    result = {}
    for name, rows in phases.items():
        highs = sorted(rows["high"])
        if not highs:
            raise ValueError(f"missing high-priority requests in {name}")
        first = min(row[1] for row in highs)
        digest = hashlib.sha256()
        for _, scheduled, batch, kind, worker, warehouse, seed in highs:
            digest.update(f"{scheduled - first}\t{batch}\t{kind}\t{worker}\t{warehouse}\t{seed}\n".encode())
        result[name] = {"high_sha256": digest.hexdigest(), "high_count": len(highs),
                        "low_seeds": {worker: [seed for _, seed in sorted(values)]
                                      for worker, values in rows["low"].items()}}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("batch", type=Path)
    parser.add_argument("summary", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    metadata = json.loads((args.batch / "batch.json").read_text())
    with args.summary.open(newline="") as source:
        summary = {(row["run_id"], row["type"]): row for row in csv.DictReader(source)
                   if row["phase"] == "measurement"}
    runs = []
    grouped = {}
    for run_id in metadata["run_ids"]:
        directory = args.batch / run_id
        manifest = json.loads((directory / "manifest.json").read_text())
        if manifest["state"] != "finished" or manifest["exit_status"] != 0:
            raise ValueError(f"run failed: {run_id}")
        placement = manifest["cpu_placement"]
        signature = {key: manifest[key] for key in ("seeds", "queue", "phases_s", "q2_variant", "workload")}
        signature["placement"] = {key: placement.get(key) for key in
                                  ("process_mask", "worker_cpu_ids", "sender_cpu_id",
                                   "requested_memory_node")}
        sequences = input_sequences(directory / "stdout.log")
        metrics = {}
        for kind in ("All", "NewOrder", "Payment", "Q2"):
            row = summary[run_id, kind]
            if row["status"] != "complete" or row["reconciled"] != "True":
                raise ValueError(f"unreconciled {kind} in {run_id}")
            metrics[kind] = {
                "samples": int(row["end_to_end_n"]),
                "p99_us": float(row["end_to_end_p99_us"]) if row["end_to_end_p99_us"] else None,
                "p99_9_us": float(row["end_to_end_p99_9_us"]) if row["end_to_end_p99_9_us"] else None,
                "scheduled_p99_us": float(row["scheduled_p99_us"]) if row["scheduled_p99_us"] else None,
                "scheduled_p99_9_us": float(row["scheduled_p99_9_us"]) if row["scheduled_p99_9_us"] else None,
                "window_txn_s": float(row["window_throughput_txn_s"]),
                "rejected": int(row["rejected"]), "cancelled": int(row["cancelled"]),
            }
        run = {"run_id": run_id, "repeat": manifest["repeat"], "policy": manifest["policy"],
               "metrics": metrics}
        runs.append(run)
        grouped.setdefault(manifest["repeat"], []).append((manifest["policy"], signature, sequences))

    checks = []
    for repeat, group in sorted(grouped.items()):
        if sorted(policy for policy, _, _ in group) != ["cooperative", "linux-signal", "wait"]:
            raise ValueError(f"repeat {repeat} lacks one run per policy")
        baseline = group[0]
        for policy, signature, sequences in group[1:]:
            if signature != baseline[1] or set(sequences) != set(baseline[2]):
                raise ValueError(f"settings or phases differ in repeat {repeat}: {policy}")
            for phase in sequences:
                reference = baseline[2][phase]
                actual = sequences[phase]
                if (reference["high_sha256"], reference["high_count"]) != (actual["high_sha256"], actual["high_count"]):
                    raise ValueError(f"high arrivals differ in repeat {repeat}: {policy}, {phase}")
                if not reference["low_seeds"] or set(reference["low_seeds"]) != set(actual["low_seeds"]):
                    raise ValueError(f"Q2 workers differ in repeat {repeat}: {policy}, {phase}")
                for worker, expected in reference["low_seeds"].items():
                    observed = actual["low_seeds"][worker]
                    count = min(len(expected), len(observed))
                    if not count or expected[:count] != observed[:count]:
                        raise ValueError(f"Q2 input prefixes differ in repeat {repeat}: {policy}, {phase}, worker {worker}")
        checks.append({"repeat": repeat, "matched_inputs_and_settings": True})

    result = {"scope": "exploratory local pilot; native qualification pending",
              "batch": str(args.batch), "checks": checks, "runs": runs}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"Compared {len(runs)} runs in {len(checks)} matched groups")


if __name__ == "__main__":
    main()
