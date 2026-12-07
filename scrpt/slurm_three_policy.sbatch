#!/usr/bin/env bash
#SBATCH --job-name=silo-three-policy
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=9
#SBATCH --hint=nomultithread
#SBATCH --mem=32G
#SBATCH --time=02:00:00
#SBATCH --output=silo-three-policy-%j.log

set -euo pipefail

if [[ $# -lt 1 || $# -gt 2 || ! -d $1 ]]; then
  echo "Usage: sbatch -A ACCOUNT -p PARTITION --qos=QOS scrpt/slurm_three_policy.sbatch SOURCE_DIR [WORKERS]" >&2
  exit 2
fi
if [[ -z ${SLURM_JOB_ID:-} || $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
  echo "Submit this job to a PACE Slurm allocation on Linux x86-64." >&2
  exit 2
fi

source_dir=$(cd "$1" && pwd -P)
workers=${2:-8}
if [[ ! $workers =~ ^[1-9][0-9]*$ ]]; then
  echo "WORKERS must be a positive integer." >&2
  exit 2
fi
if [[ -z ${SLURM_CPUS_PER_TASK:-} || ! $SLURM_CPUS_PER_TASK =~ ^[1-9][0-9]*$ ]] ||
   (( SLURM_CPUS_PER_TASK < workers + 1 )); then
  echo "Request at least WORKERS + 1 CPUs per task for the workers and producer." >&2
  exit 2
fi
if [[ ${SILO_PILOT_BOUND_STEP:-0} != 1 ]]; then
  command -v srun >/dev/null
  exec srun --nodes=1 --ntasks=1 --cpus-per-task="$SLURM_CPUS_PER_TASK" \
    --cpu-bind=cores --export=ALL,SILO_PILOT_BOUND_STEP=1 bash "$0" "$@"
fi

results_root=${SILO_RESULTS_ROOT:-${SLURM_SUBMIT_DIR:-$PWD}/silo-slurm-results}
mkdir -p "$results_root"
run_dir=$(mktemp -d "$results_root/pilot-${SLURM_JOB_ID}.XXXXXX")
run_dir=$(cd "$run_dir" && pwd -P)
echo "Results directory: $run_dir"
exec > >(tee -a "$run_dir/res.txt") 2>&1
trap 'status=$?; echo "job exit status: $status"; printf "%s\n" "$status" > "$run_dir/exit-status"' EXIT
set -x

for tool in git make gcc g++ autoreconf python3 timeout lscpu numactl sha256sum; do
  command -v "$tool" >/dev/null
done
if [[ $(git -C "$source_dir/masstree" rev-parse --show-toplevel) != "$source_dir/masstree" ||
      $(git -C "$source_dir/masstree" rev-parse HEAD) != 1150824e6a10a0384ba4bfed6b916ce62f96315f ||
      -n $(git -C "$source_dir/masstree" status --porcelain) ]]; then
  echo "Initialize the pinned Masstree submodule and resolve its local changes." >&2
  exit 2
fi
untracked=$(git -C "$source_dir" ls-files --others --exclude-standard -- \
  '*.cc' '*.h' Makefile replication/tests replication/experiments \
  ':(exclude)replication/final/**' ':(exclude)**/__pycache__/**')
if [[ -n $untracked ]]; then
  printf 'Untracked source files would be omitted:\n%s\n' "$untracked" >&2
  exit 2
fi

mkdir "$run_dir/helpers" "$run_dir/bin"
for helper in build_native.sh slurm_make_config.py compare_local_pilot.py verify_study.py; do
  cp "$source_dir/scrpt/$helper" "$run_dir/helpers/$helper"
done
sha256sum "$run_dir"/helpers/* > "$run_dir/helper-sha256.txt"
git -C "$source_dir" rev-parse HEAD > "$run_dir/source-head.txt"
git -C "$source_dir" status --short > "$run_dir/source-status.txt"
git -C "$source_dir" diff --binary HEAD > "$run_dir/source.diff"
{
  date -u
  hostname
  uname -a
  cat /etc/os-release
  lscpu
  lscpu -e=CPU,CORE,SOCKET,NODE,ONLINE
  numactl --hardware
  awk '/^(Cpus_allowed_list|Mems_allowed_list):/' /proc/self/status
  awk '/^(MemTotal|MemAvailable|SwapTotal|SwapFree):/' /proc/meminfo
  g++ --version
  getconf GNU_LIBC_VERSION
  systemd-detect-virt || true
  printf 'SLURM_JOB_ID=%s SLURM_CPUS_PER_TASK=%s\n' "$SLURM_JOB_ID" "${SLURM_CPUS_PER_TASK:-unknown}"
} > "$run_dir/environment.txt" 2>&1

work_parent=$(mktemp -d "${SLURM_TMPDIR:-${TMPDIR:-/tmp}}/silo-pilot.XXXXXX")
work_dir="$work_parent/silo"
if [[ $work_dir =~ [[:space:]] ]]; then
  echo "The Silo build requires a work path without whitespace." >&2
  exit 2
fi
git clone --no-hardlinks "$source_dir" "$work_dir"
if [[ -s $run_dir/source.diff ]]; then
  git -C "$work_dir" apply "$run_dir/source.diff"
fi
git -C "$work_dir" -c protocol.file.allow=always \
  -c "submodule.masstree.url=$source_dir/masstree" submodule update --init masstree
git -C "$work_dir/masstree" rev-parse --verify '1150824e6a10a0384ba4bfed6b916ce62f96315f^'
mkdir -p "$work_dir/scrpt"
cp "$run_dir"/helpers/* "$work_dir/scrpt/"

python3 -B "$work_dir/scrpt/slurm_make_config.py" --workers "$workers" \
  --repeats "${SILO_REPEATS:-3}" --duration "${SILO_DURATION:-30}" \
  --warmup "${SILO_WARMUP:-5}" --drain "${SILO_DRAIN:-30}" \
  --yield-interval "${SILO_YIELD_INTERVAL:-64}" --output "$run_dir/config.json" \
  > "$run_dir/placement.json"

export SILO_OPTFLAGS="${SILO_OPTFLAGS:--O1 -funroll-loops -fno-omit-frame-pointer}"
export SILO_MODE=perf SILO_DEBUG=0 SILO_INVARIANTS=0
bash "$work_dir/scrpt/build_native.sh" "$work_dir" "$run_dir/build"
cp "$work_dir/out-perf.masstree.contexts/benchmarks/dbtest" "$run_dir/bin/dbtest"
cp "$work_dir/third-party/lz4/liblz4.so" "$run_dir/bin/liblz4.so"
sha256sum "$run_dir/bin/dbtest" "$run_dir/bin/liblz4.so" > "$run_dir/bin/sha256.txt"
export LD_LIBRARY_PATH="$run_dir/bin${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

python3 -B "$work_dir/replication/experiments/run.py" "$run_dir/config.json" \
  --source "$work_dir" --dbtest "$run_dir/bin/dbtest" --output "$run_dir/experiments" \
  --build-info "Slurm job $SLURM_JOB_ID; MODE=perf MYSQL=0 BDB=0 WORKER_CONTEXTS=1; OPTFLAGS=$SILO_OPTFLAGS; see build log"
batches=("$run_dir"/experiments/*/batch.json)
if [[ ${#batches[@]} != 1 || ! -f ${batches[0]} ]]; then
  echo "Expected one completed batch." >&2
  exit 1
fi
batch=${batches[0]%/batch.json}
python3 -B "$work_dir/replication/experiments/analyze.py" \
  --output "$run_dir/analysis" batch "$batch"
python3 -B "$work_dir/scrpt/verify_study.py" "$batch" --output "$run_dir/accounting.json"
python3 -B "$work_dir/scrpt/compare_local_pilot.py" "$batch" \
  "$run_dir/analysis/queued-summary.csv" --output "$run_dir/comparison.json"
echo "Pilot finished. Review the saved comparison, rejections, and host qualification."
