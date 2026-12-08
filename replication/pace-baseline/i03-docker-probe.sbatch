#!/usr/bin/env bash
#SBATCH --job-name=silo-i03-docker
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
#SBATCH --output=silo-i03-docker-%j.log

set -euo pipefail
image=${1:-ubuntu:latest}
echo "Job: ${SLURM_JOB_ID:-unknown}"
echo "Host: $(hostname)"
echo "Host kernel: $(uname -r)"
lscpu | grep -E '^(Vendor ID|Model name):' || true

if ! command -v docker >/dev/null 2>&1; then
  echo 'Docker CLI is not available on this compute node.' >&2
  exit 2
fi
if ! docker info >/dev/null 2>&1; then
  echo 'Docker daemon is unavailable or this job cannot access it.' >&2
  exit 2
fi
if ! docker image inspect "$image" >/dev/null 2>&1; then
  echo "Image $image is not present on this node. Available images:" >&2
  docker image ls
  exit 2
fi
probe_dir=$(mktemp -d "${SLURM_TMPDIR:-${TMPDIR:-/tmp}}/silo-docker.XXXXXX")
trap 'rm -rf -- "$probe_dir"' EXIT
cat > "$probe_dir/cpuid.c" <<'EOF'
#include <cpuid.h>
#include <stdio.h>
int main(void) {
    unsigned int a, b, c, d;
    if (!__get_cpuid_count(7, 0, &a, &b, &c, &d)) return 1;
    printf("Container CPUID.7.0.EDX=0x%08x UINTR=%u\n", d, (d >> 5) & 1u);
    return 0;
}
EOF
if ! gcc -static -O2 "$probe_dir/cpuid.c" -o "$probe_dir/cpuid"; then
  echo 'Could not build the static CPU probe; static C libraries may be missing.' >&2
  exit 2
fi
chmod 755 "$probe_dir" "$probe_dir/cpuid"
echo "Running existing image: $image"
docker run --rm --pull=never --network=none --entrypoint /bin/sh \
  --mount "type=bind,src=$probe_dir/cpuid,dst=/tmp/cpuid,readonly" \
  "$image" -c 'printf "Container kernel: "; uname -r; /tmp/cpuid'
echo 'CPU support in a container does not establish kernel UINTR interface availability.'
