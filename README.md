# Signal-assisted transaction scheduling in Silo

This CS 6400 project adapts PreemptDB's scheduling design to Silo and compares **Wait**, **Cooperative**, and **Linux-signal** scheduling. This README maps the report's implementation and evaluation topics to code and to the retained PACE Slurm results in [silo-slurm/pilot-7623193.czeymK](silo-slurm/pilot-7623193.czeymK/).

## Original code and project contributions

- **Reused engine:** [Silo](https://github.com/stephentu/silo), baseline `cc11ca1ea949ef266ee12a9b1c310392519d9e3b`. Transaction execution, concurrency control, TPC-C tables/loaders, and New-Order/Payment logic build on this engine.
- **Reused index:** [Masstree](https://github.com/kohler/masstree-beta), pinned revision `1150824e6a10a0384ba4bfed6b916ce62f96315f`, under [masstree/](masstree/).
- **Research reference:** [PreemptDB](https://github.com/sfu-dis/preemptdb), inspected revision `55823979233ecd833f1f4e10848de5e9bc0af667`. Its scheduling mechanisms and Q2 workload informed this port. The [source audit](replication/docs/source-map.md) records the correspondence and deviations; this project uses Silo rather than the reference engine.

**NEW** below means a project addition relative to the Silo baseline. **MODIFIED** means an existing Silo file extended by this project. These labels describe the team's code contributions; they do not assign individual authorship. Upstream attribution and licensing are retained in [LICENSE](LICENSE) and dependency files.

## Report implementation → code

| Report component | Relevant code and symbols | Contribution and role |
| --- | --- | --- |
| Independent arrivals, queues, and request accounting | [request_driver.h](benchmarks/request_driver.h), [request_driver.cc](benchmarks/request_driver.cc): `queued::Request`, `queued::Driver`, `produce()`, `run_prepared_worker()`, `write_results()` | **NEW.** Generates scheduled short requests independently of workers; implements bounded queues, stable request/input identity across retries, rejection/cancellation outcomes, and per-request timing. |
| Wait and Cooperative schedulers | [request_driver.cc](benchmarks/request_driver.cc): `Driver::run_prepared_worker()`, `Driver::on_record_read()`; [dbtest.cc](benchmarks/dbtest.cc) | Driver **NEW**, CLI **MODIFIED**. Wait prioritizes short work at transaction boundaries. Cooperative checks completed Q2 reads at the configured interval and can serve short work before resuming Q2. |
| Context switching and protected execution | [worker_context.h](benchmarks/worker_context.h), [worker_context.cc](benchmarks/worker_context.cc): `WorkerContext::resume()`, `yield()`, `checkpoint()`; [bench_txn_context.h](benchmarks/bench_txn_context.h): `bench_txn_context`; [preemption.h](preemption.h): `ScopedNonPreemptible`, `SiloOperationRegion` | **NEW.** Guarded alternate stack and glibc context switching; separate transaction storage/arenas; nested protection against switching through unsafe engine operations. |
| Integration with Silo transactions | [bench.cc](benchmarks/bench.cc): `bench_worker::run()`; [bench.h](benchmarks/bench.h); [ndb_wrapper.h](benchmarks/ndb_wrapper.h), [ndb_wrapper_impl.h](benchmarks/ndb_wrapper_impl.h) | **MODIFIED.** Connects the queued driver to real workers, preserves low-priority state across high-priority service, protects index/transaction operations, and retains cleanup on failed attempts. The underlying transaction/index engine is reused. |
| Mixed New-Order/Payment/Q2 workload | [tpcc.cc](benchmarks/tpcc.cc): `tpcc_worker::prepare_queued_request()`; [tpcc_q2.h](benchmarks/tpcc_q2.h): `tpcc_q2::Tables::load()`, `run()` | TPC-C adapter **MODIFIED**, Q2 file **NEW**. Reuses Silo short-transaction logic and stock/item indexes. Adds read-only snapshot Q2 and deterministic checksums. `q2_min_stock_v1` corrects the inspected reference's minimum-selection behavior, retains the first tie, and skips empty supplier mappings; it is a documented workload adaptation. |
| Linux-signal capture and resumption | [signal_backend.h](benchmarks/signal_backend.h), [signal_backend.cc](benchmarks/signal_backend.cc): `SignalBackend::send()`, `window()`, `handler()`, `landing()`; [request_driver.cc](benchmarks/request_driver.cc): `Driver::on_record_read()` | **NEW.** Sends worker signals and captures/restores kernel signal-frame state inside audited assembly windows after completed Q2 reads. Counts actual captures separately from voluntary fallback service. See the [signal contract](replication/docs/linux-signal-backend.md). |
| Batched notifications and starvation budget | [request_driver.cc](benchmarks/request_driver.cc): producer publication, `deliver_notification()`, high-service loop; [starvation_budget.h](benchmarks/starvation_budget.h): `StarvationBudget::begin_low()`, `charge_high()`, `starved()` | **NEW.** Publishes batches, treats notifications as hints to inspect queues, and checks the high-service budget at admission/checkpoints and between short requests. This batch uses the default 100% threshold; it does not establish effects of other thresholds. |
| Placement and build integration | [bench.cc](benchmarks/bench.cc): `place_queued_thread()`; [dbtest.cc](benchmarks/dbtest.cc); [Makefile](Makefile) | **MODIFIED.** Adds explicit worker/producer CPU placement, scheduling flags, and `WORKER_CONTEXTS=1` build targets. |

Linux-signal is the implementation evaluated here. It captures only within restricted windows and can fall back to voluntary switching. These measurements do not measure Intel UINTR delivery or arbitrary-instruction preemption.

## Report evaluation → Slurm experiment

The retained experiment is **Slurm job 7623193**, batch `slurm-three-policy-pilot-n4smf1uz`, collected December 7, 2026. All evidence links below refer to this batch, rather than the older emulated-Linux milestone experiments.

| Experimental setting | Saved value / source |
| --- | --- |
| Host | Intel Xeon Gold 6226 at 2.70 GHz; RHEL 9.8, x86-64 Linux; Spack GCC 12.3.0, glibc 2.34. [environment.txt](silo-slurm/pilot-7623193.czeymK/environment.txt) |
| Placement | Eight workers on CPUs 1–8, producer on CPU 0, requested NUMA node 0. [placement.json](silo-slurm/pilot-7623193.czeymK/placement.json). Requested memory binding does not independently verify page placement. |
| Workload | Eight warehouses; mixed New-Order, Payment, and `q2_min_stock_v1`; four high-priority arrivals per worker every 1,000 µs; global capacity four per worker and worker capacity four. [config.json](silo-slurm/pilot-7623193.czeymK/config.json) |
| Policies and repetitions | Six repetitions per policy, 18 runs total; seeds shared within repetitions. Actual invocation order is in `batch.json` under `run_ids`; variant IDs are v1 = Wait, v2 = Cooperative, v3 = Linux-signal. |
| Timing and interval | Five-second warmup, 30-second measurement, 30-second drain limit; Cooperative interval **10,000** completed reads. Saved configuration overrides the script's default interval of 64. |
| Tested binary | `MODE=perf MYSQL=0 BDB=0 WORKER_CONTEXTS=1`, `-O1 -funroll-loops -fno-omit-frame-pointer`. Binary SHA-256 `d3b5b2a95aeeb5a648ee7c93203a98081d161cb9b641274ea984c238c3ef58c6`. |
| Tested source | Silo base `18a02daa4e0c102a0682e662db0a2354ab2ef5e5` plus saved patches; dependency revision and build metadata in [batch.json](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/batch.json). The current checkout can differ from this tested source. |

### Key results

The following cells are **minimum–maximum across the six per-run measurement values**, not averaged or pooled percentiles. Values come from [comparison.json](silo-slurm/pilot-7623193.czeymK/comparison.json); the [analysis CSV](silo-slurm/pilot-7623193.czeymK/analysis/queued-summary.csv) retains every run and transaction type.

| Policy | New-Order p99 (µs) | Payment p99 (µs) | Total commits/s | Q2 commits/s | Rejected requests/run |
| --- | ---: | ---: | ---: | ---: | ---: |
| Wait | 952.813–958.280 | 936.821–944.027 | 45,395.7–45,487.7 | 13,477.0–13,565.2 | 2,292–2,646 |
| Cooperative | 1,644.923–1,704.496 | 1,632.606–1,683.473 | 43,196.9–43,327.1 | 11,555.8–11,645.7 | 9,517–11,063 |
| Linux-signal | 121.792–125.358 | 106.725–110.584 | 44,310.8–44,358.8 | 12,391.7–12,421.4 | 1,750–3,124 |

Linux-signal has lower committed-request short-transaction p99 in these runs, while Wait has higher total and Q2 throughput. Rejections must be considered alongside latency; they are excluded from committed-request percentile samples. These are observations from this host and workload, with no statistical-significance claim.

### Evidence for each report figure or table

Use the following sources for the corresponding evaluation topic, regardless of the final report's figure numbering.

| Figure/table topic | Scripts and configuration | Retained result files and interpretation |
| --- | --- | --- |
| Experimental setup and policy comparison | **NEW:** [slurm_three_policy.sbatch](scrpt/slurm_three_policy.sbatch), [slurm_make_config.py](scrpt/slurm_make_config.py): `select_cpus()`, `make_config()`; [build_native.sh](scrpt/build_native.sh) | [config.json](silo-slurm/pilot-7623193.czeymK/config.json), [environment.txt](silo-slurm/pilot-7623193.czeymK/environment.txt), [placement.json](silo-slurm/pilot-7623193.czeymK/placement.json), [res.txt](silo-slurm/pilot-7623193.czeymK/res.txt). These record settings, topology, and build/job execution. |
| New-Order/Payment latency, including p99 and p99.9 | **NEW:** [run.py](replication/experiments/run.py), [analyze.py](replication/experiments/analyze.py), [compare_local_pilot.py](scrpt/compare_local_pilot.py) | [queued-summary.csv](silo-slurm/pilot-7623193.czeymK/analysis/queued-summary.csv): select `phase=measurement`, `type=NewOrder` or `Payment`, then `end_to_end_p99_us` or `end_to_end_p99_9_us`. [comparison.json](silo-slurm/pilot-7623193.czeymK/comparison.json) groups metrics by policy/repetition and retains scheduled-arrival latency separately. |
| Overall throughput and Q2 progress | Same runner/analyzer, and the Q2 implementation above | Same CSV: select measurement rows with `type=All` or `Q2`, then `window_throughput_txn_s`. [queued-summary.md](silo-slurm/pilot-7623193.czeymK/analysis/queued-summary.md) is the readable per-run table. |
| Rejections, drain, and complete accounting | **NEW:** [verify_study.py](scrpt/verify_study.py): `verify_batch()`; `analyze.py` | [accounting.json](silo-slurm/pilot-7623193.czeymK/accounting.json) records successful accounting checks for all 18 runs, while explicitly leaving native acceptance pending. CSV columns include `rejected`, `cancelled`, `drain_commits`, and `reconciled`. |
| Matched workload/settings across policies | **NEW:** [compare_local_pilot.py](scrpt/compare_local_pilot.py) | [comparison.json](silo-slurm/pilot-7623193.czeymK/comparison.json): all six `checks` record `matched_inputs_and_settings=true`. This is a saved checker result; its scope string retains the generic exploratory-pilot qualification wording. |
| Actual signal captures, fallback service, and return counts | `SignalBackend` and `Driver` above; the runner captures worker diagnostics | Per-run `stderr.log` files under [the batch directory](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/). Filter `notifications phase=measurement`; sum worker counters such as `async_captures`, `voluntary_fallbacks`, `switches`, and `low_resumes`. Signal sends/handlers alone are not capture counts. |

Latency uses nearest-rank quantiles over committed requests, including drain completions. End-to-end latency is finish minus generation; scheduled latency is finish minus scheduled arrival. Throughput counts only commits before the measurement cutoff and divides by 30 seconds. Keep warmup rows separate and compare matching repetitions; do not average per-run percentiles.

### Locating exact runs and source changes

The [batch directory](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/) contains `batch.json`, [silo.diff](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/silo.diff), [masstree.diff](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/masstree.diff), and one directory per run. For example, repetition 1 Linux-signal is [r1-v3/manifest.json](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/slurm-three-policy-pilot-n4smf1uz-r1-v3/manifest.json), with its [worker diagnostics](silo-slurm/pilot-7623193.czeymK/experiments/slurm-three-policy-pilot-n4smf1uz/slurm-three-policy-pilot-n4smf1uz-r1-v3/stderr.log). Each manifest records the exact command, policy, seeds, workload, phase lengths, CPU placement, and exit status.

The retained upload includes analysis outputs and run metadata. Per-request `stdout.log` files and generated binaries/build directories are absent. The saved CSV/JSON supports inspecting the reported results; replaying analysis or the input-matching checks from individual requests requires recovering raw logs from the original run archive or collecting a new batch.

## Reproduce the experiment

On a suitably provisioned x86-64 Linux/glibc PACE allocation, initialize the pinned Masstree submodule and load the compiler/library modules required by [build_native.sh](scrpt/build_native.sh). From the repository root, the following requests the saved repetition count and Cooperative interval:

```sh
SILO_REPEATS=6 SILO_YIELD_INTERVAL=10000 \
  sbatch --export=ALL -A coc -p coc-cpu --qos=coc-ice \
  scrpt/slurm_three_policy.sbatch "$PWD" 8
```

Use the account, partition, and QoS assigned to your allocation. The script selects eight worker cores and a separate producer core on one socket/NUMA node, builds a separate checkout, collects runs, analyzes them, and writes accounting/comparison files. Default phase lengths match the saved 5/30/30-second settings. Outputs go under `silo-slurm-results/` unless `SILO_RESULTS_ROOT` is set. A new run records its own source revision, binary identity, and CPU selection.

For a **complete** batch containing raw stdout and stderr logs, regenerate analysis with:

```sh
python3 -B replication/experiments/analyze.py --output /tmp/silo-analysis \
  batch /path/to/complete/batch
python3 -B scrpt/verify_study.py /path/to/complete/batch \
  --output /tmp/silo-accounting.json
python3 -B scrpt/compare_local_pilot.py /path/to/complete/batch \
  /tmp/silo-analysis/queued-summary.csv --output /tmp/silo-comparison.json
```

Further runner details are in [replication/experiments/README.md](replication/experiments/README.md). The upstream build and benchmark instructions are retained below.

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
