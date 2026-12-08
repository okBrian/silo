#!/usr/bin/env bash
#SBATCH --job-name=silo-i03-uintr
#SBATCH --account=coc
#SBATCH --partition=ice-gpu
#SBATCH --qos=coc-ice
#SBATCH --constraint=platinum8462y+
#SBATCH --gres=gpu:1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=1G
#SBATCH --time=00:05:00
#SBATCH --output=silo-i03-uintr-%j.log

set -euo pipefail

echo "Job: ${SLURM_JOB_ID:-unknown}"
date -u
hostname
uname -a
lscpu | grep -E '^(Architecture|Vendor ID|Model name|Flags):' || true
grep -E '^(Cpus_allowed_list|Mems_allowed_list):' /proc/self/status || true

echo 'UINTR module hints:'
grep -i uintr /proc/modules || true
echo 'UINTR device hints:'
find /dev -maxdepth 1 -iname '*uintr*' -ls

if [[ $(uname -s) != Linux || $(uname -m) != x86_64 ]]; then
  echo 'CPUID probe requires Linux x86-64.' >&2
  exit 2
fi
if ! command -v gcc >/dev/null; then
  echo 'gcc is unavailable; load a compiler module and resubmit.' >&2
  exit 2
fi
probe_dir=$(mktemp -d "${SLURM_TMPDIR:-${TMPDIR:-/tmp}}/silo-uintr.XXXXXX")
trap 'rm -rf -- "$probe_dir"' EXIT
cat > "$probe_dir/cpuid.c" <<'EOF'
#include <cpuid.h>
#include <stdio.h>

int main(void) {
    unsigned int eax, ebx, ecx, edx;
    if (!__get_cpuid_count(7, 0, &eax, &ebx, &ecx, &edx)) {
        puts("CPUID leaf 7 unavailable");
        return 1;
    }
    printf("CPUID.7.0.EDX=0x%08x UINTR=%u\n", edx, (edx >> 5) & 1u);
    return 0;
}
EOF
gcc -O2 -Wall -Wextra "$probe_dir/cpuid.c" -o "$probe_dir/cpuid"
"$probe_dir/cpuid"
echo 'CPUID reports hardware exposure only; kernel/driver access and delivery require separate verification.'
