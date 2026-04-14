# 01 — Installing the virtualization stack

## Check the hardware first

```bash
lscpu | grep Virtualization        # VT-x or AMD-V must be present
egrep -c '(vmx|svm)' /proc/cpuinfo # nonzero = CPU supports hardware virt
```

If this returns 0, enable VT-x / AMD-V in your BIOS/UEFI firmware and reboot.

```bash
ls -l /dev/kvm                     # should exist and be readable by kvm group
lsmod | grep kvm                   # kvm_intel or kvm_amd should be loaded
```

If `/dev/kvm` is missing after enabling VT-x, check that no other hypervisor is holding it (VirtualBox older than 6.1 can conflict; Docker Desktop on Linux doesn't).

## Install packages

```bash
sudo apt update
sudo apt install -y \
    qemu-kvm libvirt-daemon-system libvirt-clients \
    bridge-utils virt-manager virtinst \
    ovmf swtpm genisoimage
```

What each does:
- `qemu-kvm` — the hypervisor
- `libvirt-daemon-system` + `libvirt-clients` — the management daemon and CLI (`virsh`)
- `bridge-utils` — `brctl`, useful for debugging networking
- `virt-manager` — optional GUI
- `virtinst` — provides `virt-install`, the command-line VM creator
- `ovmf` — UEFI firmware images (`OVMF_CODE_4M.ms.fd`) required for Windows 11 Secure Boot
- `swtpm` — software TPM 2.0, required for Windows 11
- `genisoimage` — build the autounattend ISO

## Post-install

```bash
sudo usermod -aG libvirt,kvm $USER
# log out and back in, or:
newgrp libvirt

sudo systemctl enable --now libvirtd
virsh list --all          # no sudo needed after group membership
```

## Verify KVM is working

```bash
virt-host-validate
```

Should return mostly `PASS`. Harmless warnings: IOMMU (only needed for PCI passthrough), cgroups v1 (we're on v2).

## Storage locations

Default paths libvirt uses:
- Disk images: `/var/lib/libvirt/images/`
- ISOs: no default — create `/var/lib/libvirt/isos/` and put them there
- Domain XML: `/etc/libvirt/qemu/<name>.xml` (don't edit directly; use `virsh edit`)
- Logs: `/var/log/libvirt/qemu/<name>.log`
