# PreemptDB replication on Silo

This directory contains the CS 6400 project roadmap, PACE workflow, and evidence collected so far.

The [final-project plan](NATIVE_SIGNAL_REPLICATION_PLAN.md) uses
`final/STATE.json` and `final/steps/` to track work. The AI runs the
implementation checks and records results for each numbered step.

For a Georgia Tech PACE pilot, stage this checkout, including the new
`scrpt/` files, and its initialized pinned Masstree submodule on PACE.
From the staged repository root, the following uses the account settings
recorded for the earlier course job:

```sh
sbatch -A coc -p coc-cpu --qos=coc-ice scrpt/slurm_three_policy.sbatch "$PWD" 8
```

Use the account, partition, and QoS assigned to your PACE allocation if they
differ. Load the necessary compiler and library modules on PACE before
submission. The
second argument is the worker count. Request at least one additional physical
core for the producer with `--cpus-per-task` when changing it. The defaults
request nine CPUs, 32 GiB, and two hours for eight workers. The job selects
distinct allocated cores on one socket and NUMA node, builds a separate
checkout, and runs three matched repetitions of Wait, Cooperative, and
Linux-signal. The default Cooperative interval is 64 reads, matching the
local pilot. Set `SILO_YIELD_INTERVAL=10000` in the submission environment
for the paper's interval.

Results are saved under `silo-slurm-results/` in the submission directory,
or under `SILO_RESULTS_ROOT` if set. Each job directory contains `res.txt`,
the captured source diff, topology and build records, raw runs, accounting,
and `comparison.json`. These are pilot results. Host qualification, actual
NUMA page placement, and the full correctness matrix require separate
verification before final claims.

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

The PACE benchmark completed all ten runs, and the separate test job passed after adapting CPU selection to the Slurm allocation. UINTR qualification is in progress. The experiment job applies its compatibility changes to a temporary build copy and writes a diff into the run directory.
