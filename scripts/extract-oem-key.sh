#!/usr/bin/env bash
# Extract the Windows OEM product key embedded in the host's UEFI firmware
# (ACPI MSDM table) and copy the MSDM + SLIC tables for later ACPI injection
# into a KVM guest.
#
# The OEM key is legal to use on the hardware it shipped with, including in a
# VM on that same hardware. It is NOT legal to resell or reuse on other boxes.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    exec sudo bash "$0" "$@"
fi

OUT_DIR="${1:-/var/lib/libvirt/images}"

if [[ ! -f /sys/firmware/acpi/tables/MSDM ]]; then
    echo "ERROR: This system has no MSDM table (no OEM Windows license in BIOS)." >&2
    exit 1
fi

echo "==> Host info:"
dmidecode -s system-manufacturer 2>/dev/null || true
dmidecode -s system-product-name 2>/dev/null || true

echo
echo "==> OEM product key from MSDM table:"
# The key is stored as plaintext at a fixed offset. `strings` finds it.
strings /sys/firmware/acpi/tables/MSDM | grep -E '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$' || echo "    (no key found — MSDM may be non-standard)"

echo
echo "==> Copying ACPI tables to $OUT_DIR/"
mkdir -p "$OUT_DIR"
cp /sys/firmware/acpi/tables/MSDM "$OUT_DIR/MSDM.bin"
if [[ -f /sys/firmware/acpi/tables/SLIC ]]; then
    cp /sys/firmware/acpi/tables/SLIC "$OUT_DIR/SLIC.bin"
    echo "    MSDM.bin + SLIC.bin copied"
else
    echo "    MSDM.bin copied (no SLIC found, which is fine for Windows 10/11)"
fi

chmod 644 "$OUT_DIR"/MSDM.bin "$OUT_DIR"/SLIC.bin 2>/dev/null || true

echo
echo "Next: add to your libvirt domain XML under <domain> (with qemu namespace):"
cat <<'EOF'
  <qemu:commandline>
    <qemu:arg value='-acpitable'/>
    <qemu:arg value='sig=MSDM,file=/var/lib/libvirt/images/MSDM.bin'/>
    <qemu:arg value='-acpitable'/>
    <qemu:arg value='sig=SLIC,file=/var/lib/libvirt/images/SLIC.bin'/>
  </qemu:commandline>
EOF
echo
echo "AppArmor note: you may need to disable confinement for this domain:"
echo "  <seclabel type='none' model='apparmor'/>"
