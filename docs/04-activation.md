# 04 — Windows activation via ACPI table injection

## The concept

Most off-the-shelf PCs ship with a Windows OEM license baked into the UEFI firmware. That key lives in an ACPI table called **MSDM** (Microsoft Data Management). Windows Setup reads it at install time and auto-activates — which is why Dell/HP/Lenovo machines "just work" without you ever typing a key.

You can pass that same firmware table through to a QEMU VM. When Windows runs inside the VM and reads what it thinks is the host firmware, it finds the OEM key and activates. Legally this is fine if the VM runs on the same physical hardware that shipped with that license; Microsoft's OEM agreement ties the license to the hardware, not to the OS install.

## Extract the tables from the host

Linux exposes all ACPI tables under `/sys/firmware/acpi/tables/`.

```bash
# The key is stored as plaintext
sudo strings /sys/firmware/acpi/tables/MSDM | grep -E '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$'
# e.g. XXXXX-XXXXX-XXXXX-XXXXX-XXXXX

# Save both tables for injection
sudo cp /sys/firmware/acpi/tables/MSDM /var/lib/libvirt/images/MSDM.bin
sudo cp /sys/firmware/acpi/tables/SLIC /var/lib/libvirt/images/SLIC.bin    # older Windows
```

`scripts/extract-oem-key.sh` wraps this.

- **MSDM** — the OEM key (all machines with a preinstalled Windows since Windows 8 have this)
- **SLIC** — a signed certificate proving the OEM has a license agreement with Microsoft. Windows 7/8 era. Windows 10/11 uses MSDM only but passing SLIC doesn't hurt.

## Inject into the VM

QEMU accepts `-acpitable sig=<NAME>,file=<path>` to splice in ACPI tables. In libvirt, use the `qemu:commandline` extension:

```xml
<domain type='kvm' xmlns:qemu='http://libvirt.org/schemas/domain/qemu/1.0'>
  ...
  <qemu:commandline>
    <qemu:arg value='-acpitable'/>
    <qemu:arg value='sig=MSDM,file=/var/lib/libvirt/images/MSDM.bin'/>
    <qemu:arg value='-acpitable'/>
    <qemu:arg value='sig=SLIC,file=/var/lib/libvirt/images/SLIC.bin'/>
  </qemu:commandline>
</domain>
```

The `xmlns:qemu` declaration on the root `<domain>` element is required; without it `virsh define` strips the `qemu:commandline` section silently.

## The AppArmor gotcha

On Ubuntu/Debian-derived distros, libvirt's per-domain AppArmor profile only whitelists files referenced in the regular libvirt XML (disks, ISOs, etc). Files used in `qemu:commandline` are **not** auto-whitelisted, so QEMU fails at startup with `Permission denied`:

```
qemu-system-x86_64: -acpitable sig=MSDM,file=...: can't open file: Permission denied
```

Two fixes:

**Option 1 — Disable AppArmor for just this VM (recommended for a home lab).** Add to the domain XML:

```xml
<seclabel type='none' model='apparmor'/>
```

This leaves AppArmor confinement in place for every other libvirt domain, service, and app on the host. You're only loosening it for the Windows VM, which is running an OS that is itself sandboxed from the host by the hypervisor.

**Option 2 — Add an AppArmor local override.** Edit `/etc/apparmor.d/local/abstractions/libvirt-qemu`:

```
/var/lib/libvirt/images/MSDM.bin r,
/var/lib/libvirt/images/SLIC.bin r,
```

Then `sudo systemctl reload apparmor`. More surgical, more annoying to maintain.

## Verify activation inside Windows

```powershell
# Check the installed key (last 5 chars only)
slmgr /dli

# Force activation
slmgr /ato

# Full status
slmgr /dlv
```

If MSDM injection worked, Windows Setup already called `slmgr /ipk` with the OEM key during install. A manual `slmgr /ato` is all you need to activate.

If the MSDM table was present but activation still fails, the OEM key may have been bound to a different Windows edition than what you installed. For example, an MSDM key for Windows 10 Home won't activate Windows 11 Pro. In that case:

```powershell
slmgr /ipk <your-key-here>
slmgr /ato
```

## Legal note

The OEM key is yours to use on the hardware it shipped with. This includes running Windows inside a VM on that same machine. It is NOT legal to resell the key, use it on different hardware, or pull keys off scrap machines and list them on eBay. That's how the $5 key market works, and it's Microsoft ToS violation.
