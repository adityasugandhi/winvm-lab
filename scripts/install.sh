#!/usr/bin/env bash
# Install QEMU/KVM virtualization stack on Debian/Ubuntu-family distros.
# Adds the current user to libvirt and kvm groups.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    exec sudo --preserve-env=USER bash "$0" "$@"
fi

USER_NAME="${SUDO_USER:-$USER}"

echo "==> Installing packages..."
apt-get update
apt-get install -y \
    qemu-kvm \
    libvirt-daemon-system \
    libvirt-clients \
    bridge-utils \
    virt-manager \
    virtinst \
    ovmf \
    swtpm \
    genisoimage

echo "==> Adding $USER_NAME to libvirt/kvm groups..."
usermod -aG libvirt,kvm "$USER_NAME"

echo "==> Enabling libvirt services..."
systemctl enable --now libvirtd

echo "==> Verifying KVM..."
if [[ -e /dev/kvm ]]; then
    echo "    /dev/kvm present: OK"
else
    echo "    ERROR: /dev/kvm missing. Enable VT-x/AMD-V in BIOS." >&2
    exit 1
fi

if lsmod | grep -q kvm_intel || lsmod | grep -q kvm_amd; then
    echo "    KVM module loaded: OK"
else
    echo "    WARNING: KVM module not loaded"
fi

echo
echo "Done. Log out and back in (or run 'newgrp libvirt') for group membership to take effect."
