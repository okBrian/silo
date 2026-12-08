#!/usr/bin/env bash
#SBATCH --job-name=silo-i03-interface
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
#SBATCH --output=silo-i03-interface-%j.log

set -u
hostname
uname -a
echo "Job: ${SLURM_JOB_ID:-unknown}"

# Preserve read errors: an inaccessible source is not evidence of absence.
for file in /proc/modules /proc/devices /proc/kallsyms \
    "/boot/config-$(uname -r)" "/boot/System.map-$(uname -r)"; do
  echo "Checking $file"
  if [[ -r $file ]]; then
    grep -iE 'uintr|user.?interrupt' "$file"
    status=$?
    echo "Search status: $status (0=matches, 1=no matches, 2=read error)"
  else
    echo 'Not readable or absent; no conclusion from this source.'
  fi
done
echo 'Registered module names in sysfs:'
find /sys/module -maxdepth 1 -iname '*uintr*' -print
echo 'Installed module metadata:'
if command -v modinfo >/dev/null; then modinfo uintr; fi
echo 'Direct driver access check (no ioctl or interrupt instruction):'
python3 - <<'PY'
import os
try:
    fd = os.open('/dev/uintr', os.O_RDWR | os.O_CLOEXEC)
except OSError as error:
    print(f'open(/dev/uintr): errno={error.errno} {error.strerror}')
    print('ENOENT: path absent; EACCES/EPERM: access denied; ENODEV: device unavailable.')
else:
    print('open(/dev/uintr): SUCCESS; driver endpoint accessible, delivery still untested.')
    os.close(fd)
PY
echo 'Kernel build-header syscall definitions, if installed:'
for file in "/lib/modules/$(uname -r)/build/arch/x86/include/generated/uapi/asm/unistd_64.h" \
    /usr/include/asm/unistd_64.h; do
  if [[ -r $file ]]; then
    echo "$file"
    grep -i uintr "$file" || true
  fi
done
echo 'Audit complete. No syscall numbers were guessed and no modules were loaded.'
