# Signal-assisted transaction scheduling in Silo

This CS 6400 project implements Wait, Cooperative, and Linux-signal scheduling in Silo. The final report uses the native PACE experiment in [silo-slurm/pilot-7623193.czeymK](silo-slurm/pilot-7623193.czeymK/). The tables below link report sections to the code and results.

## Sources and contributions

- [Silo](https://github.com/stephentu/silo), base `cc11ca1ea949ef266ee12a9b1c310392519d9e3b`: reused storage engine, transaction processing, TPC-C tables/loaders, and New-Order/Payment logic.
- [Masstree](https://github.com/kohler/masstree-beta), revision `1150824e6a10a0384ba4bfed6b916ce62f96315f`: reused index, included as the [masstree/](masstree/) Git submodule.
- [PreemptDB](https://github.com/sfu-dis/preemptdb), inspected revision `55823979233ecd833f1f4e10848de5e9bc0af667`: reference for scheduling and the Q2 workload. We ported the design into Silo; these experiments do not run the original ERMIA-based engine. 

**NEW** means added by this project relative to the Silo base; **MODIFIED** means an existing Silo file was extended. The original [LICENSE](LICENSE) and source notices remain in place.

## Sections 2.2–2.3: implementation

| Component | Files and entry points | Contribution |
| --- | --- | --- |
| Request generation, queues, retries, and outcomes | [request_driver.h](benchmarks/request_driver.h): `queued::Request`, `queued::Driver`; [request_driver.cc](benchmarks/request_driver.cc): `produce()`, `run_prepared_worker()`, `write_results()` | **NEW.** Independent scheduled arrivals, bounded queues, stable inputs/timestamps across retries, and commit/rejection/cancellation records. |
| Wait and Cooperative | [request_driver.cc](benchmarks/request_driver.cc): `Driver::run_prepared_worker()`, `Driver::on_record_read()`; [dbtest.cc](benchmarks/dbtest.cc) | Driver **NEW**, CLI **MODIFIED**. Wait serves short work at transaction boundaries. Cooperative can pause Q2 at the configured read interval. |
| Context state and protected operations | [worker_context.cc](benchmarks/worker_context.cc): `WorkerContext::resume()`, `yield()`; [bench_txn_context.h](benchmarks/bench_txn_context.h); [preemption.h](preemption.h): `ScopedNonPreemptible`, `SiloOperationRegion` | **NEW.** Alternate stack, POSIX context switching, per-context transaction buffers/arenas, and nested regions that prevent unsafe switches. |
| Silo integration | [bench.cc](benchmarks/bench.cc): `bench_worker::run()`; [bench.h](benchmarks/bench.h); [ndb_wrapper.h](benchmarks/ndb_wrapper.h), [ndb_wrapper_impl.h](benchmarks/ndb_wrapper_impl.h) | **MODIFIED.** Connects the driver to workers and protects engine operations while Q2 is paused. The underlying storage engine is reused. |
| Mixed workload and Q2 | [tpcc.cc](benchmarks/tpcc.cc): `tpcc_worker::prepare_queued_request()`; [tpcc_q2.h](benchmarks/tpcc_q2.h): `tpcc_q2::Tables::load()`, `run()` | TPC-C adapter **MODIFIED**, Q2 file **NEW**. Reuses New-Order/Payment and adds read-only `q2_min_stock_v1`, minimum-stock selection, empty-list handling, and result checksums. |
| Signal capture and resumption | [signal_backend.cc](benchmarks/signal_backend.cc): `SignalBackend::send()`, `window()`, `handler()`, `landing()`; `Driver::on_record_read()` above | **NEW.** SIGUSR2 capture in assembly windows after Q2 reads, frame restoration, and a separately counted voluntary fallback. See the [signal contract](replication/docs/linux-signal-backend.md). |
| Batching and starvation budget | [request_driver.cc](benchmarks/request_driver.cc): `produce()`, `deliver_notification()`, high-priority service loop; [starvation_budget.h](benchmarks/starvation_budget.h): `StarvationBudget` | **NEW.** Batch publication and elapsed-time budget checks at admission, checkpoints, and between high-priority requests. |
| CPU placement and build | [bench.cc](benchmarks/bench.cc): `place_queued_thread()`; [dbtest.cc](benchmarks/dbtest.cc); [Makefile](Makefile) | **MODIFIED.** Worker/producer affinity, scheduling options, and context-enabled build targets. |

Signal captures are restricted to the documented windows. The implementation also checks queues in software and can switch voluntarily; it does not reproduce arbitrary-instruction UINTR preemption. The final experiment uses the 100% budget threshold and does not test restrictive-budget fairness.

## Sections 3–4: experiment and results

The report uses **Slurm job 7623193**, collected on December 7, 2026. [config.json](silo-slurm/pilot-7623193.czeymK/config.json) records eight workers/warehouses, six repetitions per policy, four short requests per worker every millisecond, five seconds of warmup, 30 seconds of measurement, and a 30-second drain limit. Cooperative uses **10,000 reads**, overriding the runner script's default of 64.

[environment.txt](silo-slurm/pilot-7623193.czeymK/environment.txt) records the Xeon Gold 6226 host, RHEL 9.8, GCC 12.3.0, and glibc 2.34. [placement.json](silo-slurm/pilot-7623193.czeymK/placement.json) selects CPUs 1–8 for workers and CPU 0 for the producer, with requested memory binding to NUMA node 0. Physical page residency was not measured.

The measured build used `-O1 -funroll-loops -fno-omit-frame-pointer`, `MODE=perf`, `MYSQL=0`, `BDB=0`, and `WORKER_CONTEXTS=1`. [batch.json](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/batch.json) records source base `18a02da`, patches, commands, run order, and binary SHA-256 `d3b5b2a95aeeb5a648ee7c93203a98081d161cb9b641274ea984c238c3ef58c6`. Later branch commits were not part of that measured executable.

### Report figures and tables

All result paths below are under [the native pilot folder](silo-slurm/pilot-7623193.czeymK/). Variant IDs are `v1=Wait`, `v2=Cooperative`, and `v3=Linux-signal`. `r1` through `r6` identify repetitions.

| Report item | Implementation or script | Evidence and calculation |
| --- | --- | --- |
| Figure 1: comparison with the paper's Figure 10 | [run.py](replication/experiments/run.py), [analyze.py](replication/experiments/analyze.py) (**NEW**) | [analysis/queued-summary.csv](silo-slurm/pilot-7623193.czeymK/analysis/queued-summary.csv): select `phase=measurement` and `type=NewOrder` or `Q2`. Use the median of six run-level `end_to_end_p50_us`, `end_to_end_p90_us`, `end_to_end_p99_us`, and `end_to_end_p99_9_us`; divide by 1,000 for milliseconds. Min/max across runs give the plotted ranges. Original values are the rounded labels in [PreemptDB Figure 10](https://www.cs.sfu.ca/~tzwang/preemptdb.pdf). Plotting is in the separately submitted report's LaTeX. |
| Table 1: New-Order, Payment, and Q2 latency | `analyze.py::distribution()`, `queued_group()` | Same CSV, measurement rows for each transaction type; median of the six run-level percentiles in microseconds. [analysis.json](silo-slurm/pilot-7623193.czeymK/analysis/analysis.json) retains the parsed results. |
| Table 2: throughput, rejections, and aborts | `analyze.py::queued_group()`; [compare_local_pilot.py](scrpt/compare_local_pilot.py) (**NEW**) | Same CSV: median `window_throughput_txn_s` for `type=All` or `Q2`, divided by 1,000 for ktxn/s. Sum short-request `rejected` / sum short-request `generated` gives rejection rate. Sum `type=All` aborted attempts across repetitions. |
| Admission, draining, and matched inputs | [verify_study.py](scrpt/verify_study.py): `verify_batch()`; `compare_local_pilot.py` (**NEW**) | [accounting.json](silo-slurm/pilot-7623193.czeymK/accounting.json) records accounting checks for 18 runs; [comparison.json](silo-slurm/pilot-7623193.czeymK/comparison.json) records six matching-input/settings checks. These are saved checker outputs. |
| Signal captures, fallbacks, and Q2 resumptions | `SignalBackend` and `Driver` above | Per-run `stderr.log` under [the batch directory](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/). Sum `notifications phase=measurement` counters across workers and runs. Signal totals: 1,407,922 captures, 13,516 voluntary fallbacks, and 1,421,438 handoffs/resumptions. Cooperative records zero within-Q2 handoffs. |

The report uses **medians of six run-level values**, not pooled request percentiles:

| Policy | New-Order p99 (µs) | New-Order p99.9 (µs) | All ktxn/s | Q2 ktxn/s | Short requests rejected (%) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Wait | 956.7 | 1,724.9 | 45.42 | 13.50 | 0.260 |
| Cooperative | 1,689.6 | 2,379.2 | 43.22 | 11.58 | 1.077 |
| Linux-signal | 122.0 | 1,199.8 | 44.33 | 12.40 | 0.215 |

Latency includes retries and drain completions for committed requests. Throughput counts only commits before the measurement cutoff. Rejected requests are excluded from latency, so rejection rates are reported separately. [queued-summary.md](silo-slurm/pilot-7623193.czeymK/analysis/queued-summary.md) lists each run.

The uploaded pilot contains summaries, manifests, source patches, and worker logs. 

## Tests and earlier results

- [tpcc_mixed_test.cc](replication/tests/tpcc_mixed_test.cc): Q2 fixtures, real transaction adapters, paused-query checks, and rollback cases.
- [worker_context_test.cc](replication/tests/worker_context_test.cc), [silo_context_test.cc](replication/tests/silo_context_test.cc), [signal_backend_test.cc](replication/tests/signal_backend_test.cc): context isolation and continuation checks.
- [validate_batched_notifications.sh](replication/tests/validate_batched_notifications.sh), [validate_starvation.sh](replication/tests/validate_starvation.sh), [validate_signal_backend.sh](replication/tests/validate_signal_backend.sh): build/run recipes for component checks.
- [scrpt/validate_native.sh](scrpt/validate_native.sh): runs signal-backend validation in a separate Linux checkout.

These test files are project additions. Earlier local validation is indexed in [replication/README.md](replication/README.md). The final PACE job built test programs but does not record running the full correctness suite. Earlier plans and report drafts under `replication/` are not the final submitted paper or new native performance results.

## Run a new experiment

Use an x86-64 Linux/glibc PACE allocation with at least nine physical cores on one socket. Initialize Masstree from the repository root:

```sh
git config submodule.masstree.url https://github.com/kohler/masstree-beta.git
git submodule update --init masstree
```

The project-added [slurm_three_policy.sbatch](scrpt/slurm_three_policy.sbatch) runs the collection, and [slurm_make_config.py](scrpt/slurm_make_config.py) selects cores and writes its configuration. Load the compiler and libraries required by [build_native.sh](scrpt/build_native.sh). The job also requires `numactl`, `taskset`, and `autoreconf`. Submit with your PACE account settings; this example matches the report's repetition count and Cooperative interval:

```sh
SILO_REPEATS=6 SILO_YIELD_INTERVAL=10000 \
  sbatch --export=ALL -A coc -p coc-cpu --qos=coc-ice \
  scrpt/slurm_three_policy.sbatch "$PWD" 8
```

The script builds a separate checkout and writes new results to `silo-slurm-results/` (or `SILO_RESULTS_ROOT`). It records the new source, binary, placement, and configuration; a new collection is not a replay of the original batch.

For a complete batch that includes raw stdout/stderr, regenerate the analysis with:

```sh
python3 -B replication/experiments/analyze.py --output /tmp/silo-analysis \
  batch /path/to/complete/batch
python3 -B scrpt/verify_study.py /path/to/complete/batch \
  --output /tmp/silo-accounting.json
python3 -B scrpt/compare_local_pilot.py /path/to/complete/batch \
  /tmp/silo-analysis/queued-summary.csv --output /tmp/silo-comparison.json
```

## AI assistance

ChatGPT provided  assistance with the project-added request driver, context/signal support, Q2 adaptation, tests, experiment and analysis scripts, and documentation. These additions and modifications are identified above; the original Silo engine and Masstree are external code. The final report describes the verification performed and its limits.

---

## Original Silo README

Silo
=====

This project contains the prototype of the database system described in 

    Speedy Transactions in Multicore In-Memory Databases 
    Stephen Tu, Wenting Zheng, Eddie Kohler, Barbara Liskov, Samuel Madden 
    SOSP 2013. 
    http://people.csail.mit.edu/stephentu/papers/silo.pdf

This code is an ongoing work in progress.

Build
-----

There are several options to build. `MODE` is an important variable
governing the type of build. The default is `MODE=perf`, see the
Makefile for more options. `DEBUG=1` triggers a debug build (off by
default). `CHECK_INVARIANTS=1` enables invariant checking. There are
two targets: the default target which builds the test suite, and
`dbtest` which builds the benchmark suite. Examples:

    MODE=perf DEBUG=1 CHECK_INVARIANTS=1 make -j
    MODE=perf make -j dbtest

Each different combination of `MODE`, `DEBUG`, and `CHECK_INVARIANTS` triggers
a unique output directory; for example, the first command above builds to
`out-perf.debug.check.masstree`.

Silo now uses [Masstree](https://github.com/kohler/masstree-beta) by default as
the default index tree. To use the old tree, set `MASSTREE=0`.

Running
-------

To run the tests, simply invoke `<outdir>/test` with no arguments. To run the
benchmark suite, invoke `<outdir>/benchmarks/dbtest`. For now, look in
`benchmarks/dbtest.cc` for documentation on the command line arguments. An
example invocation for TPC-C is:

    <outdir>/benchmarks/dbtest \
        --verbose \
        --bench tpcc \
        --num-threads 28 \
        --scale-factor 28 \
        --runtime 30 \
        --numa-memory 112G 

Benchmarks
----------

To reproduce the graphs from the paper:

    $ cd benchmarks
    $ python runner.py /unused-dir <results-file-prefix>

If you set `DRYRUN=True` in `runner.py`, then you get to see all the
commands that would be issued by the benchmark script.
