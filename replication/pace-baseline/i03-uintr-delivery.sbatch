#!/usr/bin/env bash
#SBATCH --job-name=silo-i03-delivery
#SBATCH --account=coc
#SBATCH --partition=ice-gpu
#SBATCH --qos=coc-ice
#SBATCH --constraint=platinum8462y+
#SBATCH --gres=gpu:1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --mem=1G
#SBATCH --time=00:05:00
#SBATCH --output=silo-i03-delivery-%j.log

set -euo pipefail
echo "Job: ${SLURM_JOB_ID:-unknown}"
hostname
uname -a
lscpu | grep -E '^(Vendor ID|Model name):' || true
echo 'UINTR module and device hints:'
grep -i uintr /proc/modules || true
find /dev -maxdepth 1 -iname '*uintr*' -ls
echo 'Kernel UINTR symbol hints:'
grep -i uintr /proc/kallsyms || true
echo 'UINTR header definitions:'
printf '#include <sys/syscall.h>\n' | gcc -dM -E - | grep -i uintr || true

# Headers alone may describe a different kernel. Require a matching exported
# symbol name before invoking any experimental syscall on this running kernel.
if ! grep -Eq '[[:space:]](__x64_sys_uintr_register_handler|sys_uintr_register_handler)$' /proc/kallsyms; then
  echo 'INCONCLUSIVE: running kernel UINTR registration symbol not found; no syscall attempted.'
  exit 2
fi
source_file=${SLURM_SUBMIT_DIR:-$PWD}/replication/pace-baseline/i03-uintr-delivery.c
if [[ ! -r $source_file ]]; then
  echo "Submit from the repository root; source not found: $source_file" >&2
  exit 2
fi
probe_dir=$(mktemp -d "${SLURM_TMPDIR:-${TMPDIR:-/tmp}}/silo-uintr-delivery.XXXXXX")
trap 'rm -rf -- "$probe_dir"' EXIT
gcc -O2 -Wall -Wextra -pthread -muintr -mgeneral-regs-only "$source_file" -o "$probe_dir/delivery"
timeout 10s "$probe_dir/delivery"
