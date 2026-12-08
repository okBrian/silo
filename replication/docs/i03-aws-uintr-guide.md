# I03: Qualify an AWS bare-metal machine for UINTR

This guide prepares an AWS EC2 machine for a hardware UINTR experiment. It is a **candidate procedure, not a validated AWS configuration**: neither UINTR on this instance nor the driver build and interrupt delivery have been tested by this project. The existing PACE results showed `UINTR=1` on an Intel Xeon Platinum 8462Y+, but no usable kernel interface was identified there.

## Start with a smaller VM

Before considering bare metal, try `m7i-flex.large`: AWS lists 2 vCPUs, 8 GiB RAM and a 4th-generation Xeon processor, and includes it among Free plan eligible instances for qualifying accounts. Eligibility and available credits depend on the account; check the EC2 launch screen and billing dashboard, including storage and public IP charges. [M7i-flex specifications](https://aws.amazon.com/ec2/instance-types/m7i/) · [AWS Free Tier compute](https://aws.amazon.com/free/compute/)

The VM uses a hypervisor, so Sapphire Rapids hardware does not guarantee that the guest sees UINTR or that delivery is supported. Launch it using the Ubuntu and SSH steps below, substituting `m7i-flex.large` for `m7i.metal-24xl`, and run the CPUID check in section 3 **before** attempting any kernel or driver work. If `UINTR=0`, the VM does not expose the hardware feature and this route cannot run the native UINTR test. If `UINTR=1`, try the driver and an actual delivery test; CPUID alone does not establish that the hypervisor supports delivery. Two vCPUs can support an initial sender/receiver test, but the small instance and its CPU allocation are not necessarily suitable for the full performance study.

The bare-metal option below is a paid fallback, not a free-tier requirement. As an additional research option, [CloudLab](https://docs.cloudlab.us/) offers bare-metal access; eligibility, available CPU models and the ability to obtain a suitable allocation need investigation.

AWS lists `m7i.metal-24xl` as a Sapphire Rapids bare-metal instance with 96 vCPUs and 384 GiB RAM. Intel lists UINTR as a Sapphire Rapids feature. These facts make the instance a strong candidate; they do not establish the actual CPUID result or driver compatibility. [AWS instance specifications](https://docs.aws.amazon.com/ec2/latest/instancetypes/gp.html) · [Intel instruction-set reference](https://cdrdv2-public.intel.com/843860/architecture-instruction-set-extensions-programming-reference-dec-24.pdf)

## 1. Check the cost and quota first

1. Select an AWS region in the EC2 console and verify that `m7i.metal-24xl` is offered there. Check the current **On-Demand hourly price** in the [AWS pricing calculator](https://calculator.aws/) or EC2 pricing pages, and estimate the total for setup, testing and debugging. Compute is billed while the instance runs, including while idle; storage and public IPv4 may also incur charges. This is a large instance, not a free-tier assumption.
2. In **Service Quotas → Amazon Elastic Compute Cloud**, check the regional **Running On-Demand Standard (A, C, D, H, I, M, R, T, Z) instances** vCPU quota. A single instance needs 96 vCPUs plus any existing usage. Request an increase if required; AWS documents a much smaller default quota for many accounts. [EC2 quotas](https://docs.aws.amazon.com/ec2/latest/instancetypes/ec2-instance-quotas.html)
3. Confirm that the project has permission and funds to use the account. Decide how long to spend on the experiment and how to save results before terminating the instance.

## 2. Launch and connect

1. In **EC2 → Instances → Launch instances**, choose `m7i.metal-24xl` and an **x86_64 Ubuntu Server** AMI. Record the exact AMI and kernel: driver compatibility is not established for every Ubuntu kernel. The AMI must support the instance's Nitro networking and storage. Start with a small EBS root volume large enough for source, compiler, headers and results; a full kernel build needs substantially more space.
2. Choose or create an SSH key pair. Configure a public IP and a network route that lets you connect. Restrict the security group's inbound SSH port 22 to your current public IP (`My IP` in the console). [AWS launch guide](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/LaunchingAndUsingInstances.html) · [Security group examples](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/security-group-rules-reference.html)
3. Launch one instance and wait for both EC2 status checks to pass. Bare-metal launch can take longer than an ordinary VM. Note the instance ID, region, AMI, public address, launch time and chosen instance type.
4. From your Mac, substitute your actual key path and public address:

   ```bash
   chmod 400 /path/to/key.pem
   ssh -i /path/to/key.pem ubuntu@INSTANCE_PUBLIC_ADDRESS
   ```

   `ubuntu` is the usual login for Ubuntu AMIs; confirm the AMI's instructions. All commands in sections 3–5 run **on the EC2 instance**. [AWS connection troubleshooting](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/TroubleshootingInstancesConnecting.html)

## 3. Check the real CPU feature

Create an evidence directory and install the build tools. Installing headers for the *running* kernel is important; if unavailable, stop and investigate before trying to build a driver.

```bash
mkdir -p ~/silo-i03
sudo apt-get update
sudo apt-get install -y build-essential git linux-headers-$(uname -r)
{
  date -u
  hostname
  uname -a
  lscpu
  cat /etc/os-release
} > ~/silo-i03/environment.txt
```

Run CPUID directly; `/proc/cpuinfo` flags alone are not conclusive:

```bash
cat > ~/silo-i03/cpuid.c <<'EOF'
#include <cpuid.h>
#include <stdio.h>
int main(void) {
    unsigned int a, b, c, d;
    if (!__get_cpuid_count(7, 0, &a, &b, &c, &d)) {
        puts("CPUID leaf 7 unavailable");
        return 1;
    }
    printf("CPUID.7.0.EDX=0x%08x UINTR=%u\n", d, (d >> 5) & 1u);
    return 0;
}
EOF
gcc -O2 -Wall -Wextra ~/silo-i03/cpuid.c -o ~/silo-i03/cpuid
~/silo-i03/cpuid | tee ~/silo-i03/cpuid.txt
```

`UINTR=1` confirms hardware exposure, not interrupt delivery. If `UINTR=0`, do not proceed assuming this instance supports the experiment; save the log and terminate or investigate the instance configuration.

## 4. Build and load the alternative driver

PreemptDB documents two routes: a patched kernel or an alternative character-device driver. Try the [UINTR driver](https://github.com/UB-ADBLAB/uintr-driver) first on this dedicated instance. **Do not load it if the running kernel already has UINTR support**; the [PreemptDB instructions](https://github.com/sfu-dis/preemptdb#step-2-enable-kernel-support-for-user-interrupt) say to choose one interface. The following follows the driver's documented build and installation flow; success on an AWS Ubuntu kernel is unverified.

```bash
git clone --branch stable https://github.com/UB-ADBLAB/uintr-driver.git ~/uintr-driver
cd ~/uintr-driver
git rev-parse HEAD | tee ~/silo-i03/driver-revision.txt
make 2>&1 | tee ~/silo-i03/driver-build.log
```

Check the `make` exit status and log before continuing. When using a pipeline, use `set -o pipefail` first, or inspect `${PIPESTATUS[0]}` immediately afterwards. If it fails due to kernel API or header incompatibility, save the log; do not assume that changing package versions is sufficient.

If the build succeeded, the upstream driver documents:

```bash
sudo make install
sudo ldconfig
sudo make load
lsmod | grep -i uintr
find /dev -maxdepth 1 -iname '*uintr*' -ls
```

Record output, device ownership and permissions. Module loading is an administrative operation on **your own EC2 instance**; a build or load failure means this route remains unqualified. Kernel version, Secure Boot/module-signing policy and device permissions may affect the outcome. The driver repository also documents `sudo make unload` for when the test is finished.

## 5. Verify actual interrupt delivery

A loaded module is **not** proof of delivery. The delivery test must use the driver's user-space API: register a receiver and handler, register a sender, send a UINTR, and verify the handler runs. Inspect the driver's `tests/` and its current README at the recorded revision for the matching build and run instructions. Record the exact commands, return codes and output. This project has **not yet validated a driver-based smoke test**, so an expected passing command is not asserted here.

The existing `replication/pace-baseline/i03-uintr-delivery.c` targets the experimental **patched-kernel syscall API**, not the character-device driver's API. Do not use it as proof that the driver works, and do not guess experimental syscall numbers on a different kernel. If using the patched-kernel route instead, follow its [upstream build and installation instructions](https://github.com/UB-ADBLAB/ubuntu-linux-uintr), ensure the EC2 instance can boot it with required network/storage drivers, and verify that the headers and running kernel have the same UINTR ABI.

Record the outcome as one of: CPU unsupported; CPU supported but driver build/load failed; interface available but delivery unverified; or **delivery confirmed**. For the last result, keep a log showing the handler ran, the driver or kernel revision, CPU model and kernel version. The subsequent Silo performance runs need their own validation.

## 6. Save evidence and stop billing

From your Mac, copy the evidence before terminating the instance:

```bash
scp -i /path/to/key.pem -r ubuntu@INSTANCE_PUBLIC_ADDRESS:~/silo-i03 ./silo-i03-aws-results
```

In the EC2 console, select the correct instance and **terminate** it when finished. Verify its state is `terminated`; review whether EBS volumes, snapshots, public IPs or other resources remain and whether they incur charges. Termination can delete the root volume, so confirm evidence is copied first. A stopped instance may retain billable storage and other resources. [AWS instance termination](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/terminating-instances.html)
