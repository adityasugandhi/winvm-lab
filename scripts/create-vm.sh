#!/usr/bin/env bash
# Create a fresh Windows 11 VM with unattended install.
# Expects Windows ISO and autounattend.iso at the paths below.
# Edit the top variables for your environment.
set -euo pipefail

# ---------- config ----------
VM_NAME="${VM_NAME:-windows-vm}"
VM_RAM_MB="${VM_RAM_MB:-4096}"           # boot RAM
VM_MAX_RAM_MB="${VM_MAX_RAM_MB:-24576}"  # max via hotplug (for autoscaler)
VM_VCPUS="${VM_VCPUS:-4}"
VM_DISK_GB="${VM_DISK_GB:-80}"
VM_DISK_PATH="${VM_DISK_PATH:-/var/lib/libvirt/images/${VM_NAME}.qcow2}"
WIN_ISO="${WIN_ISO:-/var/lib/libvirt/isos/Windows11.iso}"
UNATTEND_ISO="${UNATTEND_ISO:-/var/lib/libvirt/isos/autounattend.iso}"
VIRTIO_ISO="${VIRTIO_ISO:-/var/lib/libvirt/isos/virtio-win.iso}"
LAN_IFACE="${LAN_IFACE:-eno1}"
# ---------- end config ------

for iso in "$WIN_ISO" "$UNATTEND_ISO"; do
    [[ -f "$iso" ]] || { echo "ERROR: $iso not found" >&2; exit 1; }
done

if sudo virsh dominfo "$VM_NAME" &>/dev/null; then
    echo "VM '$VM_NAME' already exists. Undefine first:"
    echo "  sudo virsh destroy $VM_NAME 2>/dev/null"
    echo "  sudo virsh undefine $VM_NAME --nvram"
    exit 1
fi

echo "==> Creating $VM_DISK_GB GB disk at $VM_DISK_PATH"
sudo qemu-img create -f qcow2 "$VM_DISK_PATH" "${VM_DISK_GB}G" >/dev/null

# Build the VirtIO CD arg only if the ISO exists
VIRTIO_ARG=()
if [[ -f "$VIRTIO_ISO" ]]; then
    VIRTIO_ARG=(--disk "path=$VIRTIO_ISO,device=cdrom")
fi

echo "==> Running virt-install"
sudo virt-install \
    --name "$VM_NAME" \
    --memory "memory=$VM_RAM_MB,maxmemory=$VM_MAX_RAM_MB" \
    --vcpus "$VM_VCPUS,maxvcpus=$VM_VCPUS" \
    --cpu host-passthrough \
    --os-variant win11 \
    --disk "path=$VM_DISK_PATH,format=qcow2,bus=sata" \
    --cdrom "$WIN_ISO" \
    --disk "path=$UNATTEND_ISO,device=cdrom" \
    "${VIRTIO_ARG[@]}" \
    --network "type=direct,source=$LAN_IFACE,source_mode=bridge,model=e1000e" \
    --network "network=default,model=e1000e" \
    --graphics "vnc,listen=0.0.0.0,port=5900" \
    --video qxl \
    --boot uefi \
    --tpm "backend.type=emulator,backend.version=2.0,model=tpm-crb" \
    --channel unix,target_type=virtio,name=org.qemu.guest_agent.0 \
    --noautoconsole

echo
echo "VM is installing. Watch progress with:"
echo "  sudo virsh screenshot $VM_NAME /tmp/${VM_NAME}.png && xdg-open /tmp/${VM_NAME}.png"
echo
echo "Or VNC to <host-ip>:5900 (no password by default)"
