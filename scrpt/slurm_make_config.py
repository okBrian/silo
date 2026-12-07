#!/usr/bin/env python3
"""Build a matched three-policy pilot config from the job's CPU allocation."""

import argparse
from collections import defaultdict
import json
import os
from pathlib import Path
import sys


def select_cpus(allowed, workers, cpu_root):
    groups = defaultdict(dict)
    for cpu in sorted(allowed):
        if cpu >= 1024:
            continue
        directory = cpu_root / f"cpu{cpu}"
        try:
            socket = int((directory / "topology/physical_package_id").read_text())
            core = int((directory / "topology/core_id").read_text())
            nodes = [int(path.name[4:]) for path in directory.glob("node[0-9]*")]
        except (OSError, ValueError):
            continue
        if len(nodes) == 1:
            groups[(socket, nodes[0])].setdefault(core, cpu)
    for (socket, node), cores in sorted(groups.items()):
        selected = sorted(cores.values())
        if len(selected) >= workers + 1:
            return {"socket": socket, "numa_node": node, "producer_cpu": selected[0],
                    "worker_cpus": selected[1:workers + 1]}
    raise ValueError(f"allocation needs {workers + 1} distinct physical cores on one socket and NUMA node")


def make_config(selection, workers, repeats, duration, warmup, drain, interval):
    placement = {
        "worker_cpus": selection["worker_cpus"], "producer_cpu": selection["producer_cpu"],
        "cpus": [selection["producer_cpu"]] + selection["worker_cpus"],
        "numa_node": selection["numa_node"],
    }
    return {
        "name": "slurm-three-policy-pilot", "format": "queued", "policy": "wait",
        "variants": [dict(placement, workers=workers, warehouses=workers, policy=policy)
                     for policy in ("wait", "cooperative", "linux-signal")],
        "repeats": repeats,
        "phases_s": {"warmup": warmup, "measurement": duration, "drain_limit": drain},
        "timeout_s": max(900, warmup + duration + 2 * drain + 300),
        "queue": {"first_seed": 1, "interval_us": 1000, "batch_per_worker": 4,
                  "global_capacity_per_worker": 4, "worker_capacity": 4,
                  "q2_variant": "q2_min_stock_v1"},
        "yield_interval": interval,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workers", type=int, required=True)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--duration", type=int, default=30)
    parser.add_argument("--warmup", type=int, default=5)
    parser.add_argument("--drain", type=int, default=30)
    parser.add_argument("--yield-interval", type=int, default=64)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if (args.workers < 1 or args.repeats < 1 or not 1 <= args.duration <= 86400 or
            not 0 <= args.warmup <= 86400 or not 0 <= args.drain <= 86400 or
            not 1 <= args.yield_interval < 2**32):
        parser.error("invalid worker, repetition, phase or interval value")
    allowed = sorted(os.sched_getaffinity(0))
    try:
        selection = select_cpus(allowed, args.workers, Path("/sys/devices/system/cpu"))
        config = make_config(selection, args.workers, args.repeats, args.duration,
                             args.warmup, args.drain, args.yield_interval)
        sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "replication" / "experiments"))
        import run
        run.validate(config, allowed)
        with args.output.open("x", encoding="utf-8") as output:
            json.dump(config, output, indent=2)
            output.write("\n")
        print(json.dumps({"allowed_cpus": allowed, **selection}, sort_keys=True))
    except (OSError, ValueError) as error:
        parser.exit(2, f"{error}\n")


if __name__ == "__main__":
    main()
