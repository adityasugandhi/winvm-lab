# 02 — Unattended Windows install

## Why bother

The Windows installer is interactive by default. Driving it from a headless host via `virsh send-key` is miserable — every keystroke is a separate IPC call, timing is fragile, and the installer has multiple prompts (language, keyboard, setup type, a checkbox consent, disk selection, …) before it even starts copying files.

An **autounattend.xml** file solves this. You drop it into the root of a CD-ROM attached to the VM, and Windows Setup finds it automatically (the file name is what triggers discovery), reads the XML, and feeds the answers to every prompt in the right order. No input, ever.

## The flow

1. Write an `autounattend.xml` with your chosen username, password, computer name, timezone, disk layout, and a generic KMS key (for install — real activation comes later).
2. Build it into a tiny ISO: `genisoimage -o autounattend.iso -J -r autounattend-dir/`
3. Attach that ISO as a second CD-ROM on the VM (alongside the Windows ISO).
4. Boot the VM. Windows Setup auto-discovers `autounattend.xml` at the root of any attached CD and runs with it.

That's it. 15 minutes later, Windows is at the desktop, user logged in, RDP enabled.

## Key XML sections

**`<settings pass="windowsPE">`** — runs in the install preboot environment. Puts:
- language settings
- `<DriverPaths>` pointing to VirtIO drivers on the VirtIO ISO (see below)
- disk partitioning scheme (EFI + MSR + Windows partition)
- image selection (`Windows 11 Pro`)
- product key (use the generic KMS: `VK7JG-NPHTM-C97JM-9MPGT-3V66T`)

**`<settings pass="specialize">`** — runs once on first boot after install.
- `<ComputerName>`
- RDP enable + firewall rule

**`<settings pass="oobeSystem">`** — runs the out-of-box experience.
- skip all OOBE screens (`SkipMachineOOBE`, `SkipUserOOBE`, `HideEULAPage`, etc.)
- create the local user account in `<UserAccounts><LocalAccounts>`
- `<AutoLogon>` so the first boot lands on the desktop, not at the login screen
- `<FirstLogonCommands>` — arbitrary commands to run after first login (enable RDP registry keys, install tools, etc.)

Full template with all sections filled in: [`vm/autounattend.xml.example`](../vm/autounattend.xml.example).

## Gotcha: VirtIO driver paths

If you attach the disk to the VM with `bus=virtio`, Windows Setup won't see any disk during the install because it has no VirtIO driver yet. The autounattend's `<DriverPaths>` should point to the right subfolder on the VirtIO ISO, e.g.:

```xml
<DriverPaths>
  <PathAndCredentials wcm:action="add" wcm:keyValue="1">
    <Path>E:\vioscsi\w11\amd64</Path>
  </PathAndCredentials>
</DriverPaths>
```

**But** the drive letter (`E:` here) depends on CD-ROM enumeration order. With three CDs attached (Windows ISO + VirtIO ISO + unattend ISO), letters shift around.

**Pragmatic workaround:** use `bus=sata` for the disk. Windows ships with SATA drivers natively, so no VirtIO drivers are needed during install. Post-install, you run `virtio-win-guest-tools.exe` which installs ALL VirtIO drivers (balloon, NIC, storage, video), and you can optionally convert the disk to VirtIO afterwards.

SATA is ~10% slower for heavy I/O but for a personal VM, the difference is invisible. This repo's `scripts/create-vm.sh` uses SATA by default for this reason.

## Building the ISO

```bash
# Directory containing autounattend.xml at root
mkdir -p unattend-iso/
cp autounattend.xml unattend-iso/

genisoimage -o autounattend.iso -J -r unattend-iso/
```

That produces a ~400KB ISO. Attach it with `virt-install --disk path=/path/to/autounattend.iso,device=cdrom`.

## Skipping OOBE reliably on Windows 11

Newer Windows 11 builds have added OOBE prompts that require `OOBE/PrivacyConsent` answers or TPM attestation. The minimal set that works on 23H2/24H2/25H2:

```xml
<OOBE>
  <HideEULAPage>true</HideEULAPage>
  <HideLocalAccountScreen>true</HideLocalAccountScreen>
  <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
  <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
  <ProtectYourPC>3</ProtectYourPC>
  <SkipMachineOOBE>true</SkipMachineOOBE>
  <SkipUserOOBE>true</SkipUserOOBE>
</OOBE>
```

If Microsoft tightens OOBE further, the fallback is to include `<FirstLogonCommands>` that uses `reg add` to delete any residual OOBE startup tasks.
