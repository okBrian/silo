#!/usr/bin/env bash
#SBATCH --job-name=silo-i03-vm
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
#SBATCH --output=silo-i03-vm-%j.log

set -u
echo "Job: ${SLURM_JOB_ID:-unknown}"
hostname
uname -a
lscpu | grep -E '^(Architecture|Vendor ID|Model name|Virtualization):' || true
echo 'KVM device:'
if [[ -e /dev/kvm ]]; then
  ls -l /dev/kvm
  if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    echo 'KVM device is readable and writable by this job.'
  else
    echo 'KVM device is not both readable and writable by this job.'
  fi
else
  echo '/dev/kvm is absent.'
fi
echo 'KVM modules:'
grep -E '^kvm(_intel)? ' /proc/modules || true
echo 'QEMU:'
if command -v qemu-system-x86_64 >/dev/null 2>&1; then
  command -v qemu-system-x86_64
  qemu-system-x86_64 --version
  echo 'QEMU accelerator support:'
  qemu-system-x86_64 -accel help
  echo 'QEMU UINTR CPU feature hints:'
  qemu-system-x86_64 -cpu help | grep -i uintr || true
else
  echo 'qemu-system-x86_64 is not on PATH.'
fi
echo 'These checks do not establish guest UINTR support; a guest test is required.'
