# PreemptDB replication on Silo

This directory contains implementation notes, test evidence, and earlier project plans. Start with the [root README](../README.md) for the final report's code and result mapping. The final native experiment is [PACE job 7623193](../silo-slurm/pilot-7623193.czeymK/).

## Collect a new PACE batch

Stage the checkout and its initialized Masstree submodule on PACE, then load the required compiler and libraries. From the repository root, use the report's six repetitions and 10,000-read Cooperative interval:

```sh
SILO_REPEATS=6 SILO_YIELD_INTERVAL=10000 \
  sbatch --export=ALL -A coc -p coc-cpu --qos=coc-ice \
  scrpt/slurm_three_policy.sbatch "$PWD" 8
```

Replace the account, partition, and QoS with those assigned to your allocation. The second argument is the worker count. The script requests nine CPUs, 32 GiB, and two hours by default. If you change the worker count, request at least one additional physical core for the producer with `--cpus-per-task`. The script selects distinct cores on one socket/NUMA node, builds a separate checkout, and runs Wait, Cooperative, and Linux-signal. Without the environment overrides above, it uses three repetitions and a 64-read Cooperative interval.

New results go to `silo-slurm-results/` or `SILO_RESULTS_ROOT`. A complete collection includes raw request logs, configuration, source/build records, and accounting/comparison outputs. The committed job 7623193 folder omits the raw request logs and executable. See the root README for what can be checked from the saved files.

## Earlier plans and validation

The links below include historical plans and local validation, not additional final native performance runs. The [signal-based plan](NATIVE_SIGNAL_REPLICATION_PLAN.md), `final/STATE.json`, and `final/steps/` retain their recorded progress status.

- [Implementation roadmap](IMPLEMENTATION_PLAN.md)
- [Progress tracker](IMPLEMENTATION_STATUS.md)
- [Original milestone plan](research-and-milestone-plan.md)
- [Source and evidence provenance](docs/provenance.md)
- [I02 source map and Q2 audit](docs/source-map.md)
- [Shared experiment and implementation contract](docs/experiment-contract.md)
- [I02 audit evidence](results/i02-source-audit/README.md)
- [I05 experiment runner and analysis](experiments/README.md)
- [I05 regenerated tables and plots](results/i05-experiments/README.md)
- [I06 queued driver usage and functional validation](results/i06-request-driver/README.md)
- [I07 voluntary context switching and ABI validation](results/i07-worker-context/README.md)
- [I08 Silo context ownership, protection and engine validation](results/i08-silo-context/README.md)
- [I09 mixed workload, Q2 variant and validation](results/i09-mixed-workload/README.md)
- [I10 Wait scheduler and mixed-workload baseline](results/i10-wait/README.md)
- [I11 Cooperative scheduler and matched Wait comparison](results/i11-cooperative/README.md)
- [Run the stock Silo baseline on PACE](pace-baseline/README.md)
- [PACE TPC-C results and summary](results/i04-pace-baseline/SUMMARY.md)
- [PACE benchmark logs](results/pace-runs/6791465/) and [test rerun logs](results/pace-runs/6791730/)
- [Local smoke validation](results/i04-local-validation/README.md)

The older stock-Silo PACE benchmark completed ten runs, and a separate test job passed after adapting CPU selection to the Slurm allocation. These precede the final scheduling experiment. No successful UINTR delivery is recorded; the final report evaluates Linux signals instead.
