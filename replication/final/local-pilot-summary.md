# Exploratory local three-policy pilot

This pilot used one worker, one warehouse, CPU 2 for the worker, CPU 0 for
the producer, and a requested NUMA node 0 memory binding. Each run used a
two-second warm-up, ten-second measurement, four high-priority arrivals per
millisecond, and the corrected Q2 workload. Cooperative checked every 64
eligible reads. Three seeds were run under each policy using the same
context-enabled GCC 13.3 `-O1` binary. This is an exploratory local pilot.
The host has not completed the project's native qualification, page placement
was not independently measured, and the current source still needs the full
final validation matrix.

The accounting checker passed all nine runs. The comparison script matched
high-priority input sequences and relative deadlines, shared Q2 input
prefixes, workload settings, and recorded CPU placement within each seed.
The analysis uses completed requests, including drain completions, for
latencies. Throughput counts commits before the measurement cutoff.

| Seed | Policy | New-Order p99 µs | Payment p99 µs | All commits/s | Q2 commits/s | Rejected |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 1 | Wait | 558.578 | 510.447 | 8204.9 | 4227.0 | 217 |
| 1 | Cooperative | 218.089 | 187.401 | 8361.2 | 4375.5 | 139 |
| 1 | Linux-signal | 175.278 | 155.602 | 8664.0 | 4678.2 | 138 |
| 2 | Wait | 596.979 | 575.089 | 8419.4 | 4436.5 | 167 |
| 2 | Cooperative | 197.080 | 162.084 | 8615.6 | 4633.9 | 179 |
| 2 | Linux-signal | 211.106 | 180.088 | 8480.2 | 4509.8 | 292 |
| 3 | Wait | 425.909 | 403.787 | 8659.2 | 4670.2 | 106 |
| 3 | Cooperative | 178.715 | 156.343 | 8497.3 | 4516.1 | 184 |
| 3 | Linux-signal | 177.303 | 156.954 | 8641.7 | 4661.2 | 191 |

These p99 values measure generation to completion. Each short-transaction
type has roughly 19,700–20,100 committed samples per run. Linux-signal p99
was lower than Wait for both types in each seed, but it did not consistently
beat Cooperative. Its total throughput relative to Wait changed by +5.6%,
+0.72%, and -0.20% across the three seeds. Linux-signal rejected more requests
than Wait in seeds 2 and 3.

For scheduled-arrival-to-completion latency, Linux-signal Payment p99 was
717.282 versus 695.178 µs for Wait in seed 2 and 510.570 versus 490.597 µs
in seed 3. Generation-to-completion p99.9 for both short types was higher
under Linux-signal than Wait in seeds 2 and 3. These differences illustrate
the sensitivity of the conclusion to the latency endpoint and percentile.
Three repetitions do not establish statistical significance.

The three signal runs recorded 5,939, 5,725, and 5,682 asynchronous captures
and 2,449, 2,050, and 2,063 voluntary fallbacks, respectively. The signal
implementation captures only in audited safe windows. The pilot does not
measure Intel UINTR overhead.

The [configuration](configs/local-three-policy-pilot.json), [batch and raw
records](local-pilot/local-three-policy-pilot-yp067to6/batch.json),
[accounting findings](local-pilot-accounting.json), [per-run comparison](local-pilot-comparison.json),
and [analysis CSV](local-pilot-analysis/queued-summary.csv) retain the inputs
and results. The exact binary and LZ4 library are in
`local-pilot-build/`. The binary SHA-256 is
`528dbd3c28773b53178880dcab7073bb2e1f403742541abf7fcea30904bff0e4`;
the library SHA-256 is
`bcc6932f1107ddb7ad61292b9e2eca1d1d8504bd4f21b22e521b31e4168764ef`.
