# winvm-lab

A full Windows 11 VM on Linux via QEMU/KVM — unattended install, OEM activation from host BIOS, Cloudflare Tunnel for remote RDP, and a custom autoscaler that dynamically resizes VM memory based on guest pressure.

Built on Pop!_OS 24.04 / Ubuntu 24.04, but the pattern works on any modern Linux host with KVM.

---

## What this gives you

- **Windows 11 Pro VM** installed end-to-end without a single click (autounattend.xml does it all)
- **OEM license activation** — the Windows key baked into your laptop/desktop's UEFI firmware gets passed through to the VM via ACPI table injection
- **RDP over Cloudflare Tunnel** — no port forwarding, no exposed RDP on the internet, access from anywhere with a single domain
- **Dynamic memory autoscaler** — a Python daemon on the host watches guest memory pressure via the QEMU guest agent and resizes the VM's RAM in real time (4GB idle → 24GB under load → 4GB again)
- **Dual-NIC networking** that works around macvtap's host-isolation limitation

---

## Architecture

```
                        ┌────────────────────────────────────┐
                        │       Internet / Remote access     │
                        └──────────────────┬─────────────────┘
                                           │
                                ┌──────────▼──────────┐
                                │   Cloudflare edge   │
                                │  (rdp.example.org)  │
                                └──────────┬──────────┘
                                           │ (encrypted tunnel)
                    ┌──────────────────────▼──────────────────────┐
                    │          Linux host (Pop!_OS / KVM)         │
                    │                                             │
                    │  ┌─────────────┐   ┌──────────────────────┐ │
                    │  │ cloudflared │──▶│   virbr0 (NAT)       │ │
                    │  │   daemon    │   │   192.168.122.1/24   │ │
                    │  └─────────────┘   └──────────┬───────────┘ │
                    │  ┌─────────────┐              │             │
                    │  │ autoscaler  │──▶ qemu-ga   │             │
                    │  │  (systemd)  │   socket     │             │
                    │  └─────────────┘              │             │
                    │                               │             │
                    │  ┌─────────────────┐      ┌───▼────────┐    │
                    │  │ macvtap (LAN)   │◀────▶│ Windows 11 │    │
                    │  │ eno1 → direct   │      │    VM      │    │
                    │  └────┬────────────┘      └────────────┘    │
                    └───────┼─────────────────────────────────────┘
                            │
                 ┌──────────▼──────────┐
                 │   LAN (router DHCP) │
                 └─────────────────────┘
```

**Why two NICs on the VM?**
macvtap in `bridge` mode gives the VM its own LAN IP (same network as the host) but hides it from the host — host and VM cannot talk to each other over the same physical NIC. The virbr0 NAT NIC bridges the host-to-VM gap, which is what `cloudflared` and the autoscaler need to reach the guest.

---

## Quick start

```bash
# 1. Install virtualization stack
./scripts/install.sh

# 2. Extract your OEM key from the host BIOS (optional)
sudo ./scripts/extract-oem-key.sh

# 3. Edit autounattend placeholders
cp vm/autounattend.xml.example vm/autounattend.xml
$EDITOR vm/autounattend.xml     # replace {{USERNAME}}, {{PASSWORD}}, {{COMPUTER_NAME}}

# 4. Download Windows 11 ISO to /var/lib/libvirt/isos/
#    Get it from https://www.microsoft.com/software-download/windows11

# 5. Build the unattend ISO and create the VM
./scripts/build-autounattend.sh
./scripts/create-vm.sh

# 6. VM boots, installs Windows unattended (~15 min). No input needed.

# 7. Install the autoscaler (after VirtIO drivers are installed in Windows)
cd autoscaler && sudo ./install.sh
```

Full step-by-step walkthroughs are in [`docs/`](docs/).

---

## Gotchas we hit (and how we solved them)

Full postmortem: [`docs/`](docs/).

| Problem | Solution |
|---|---|
| `virt-install` default `<boot dev='hd'/>` ignores attached CD-ROM and UEFI can't find bootable media | Add `<boot dev='cdrom'/>` **before** `<boot dev='hd'/>` in the XML, or press a key at the UEFI prompt |
| VirtIO disk driver not loaded during install → "no disks found" | Use SATA disk for install, add VirtIO post-install. Or embed drivers in the autounattend DriverPaths with correct drive letter |
| macvtap prevents host↔VM communication on the same NIC | Add a second NIC on libvirt's `default` NAT network (virbr0) for services like cloudflared and the autoscaler |
| AppArmor blocks QEMU from reading MSDM/SLIC .bin files for ACPI injection | Disable AppArmor for the specific VM: `<seclabel type='none' model='apparmor'/>` |
| Windows DHCP falls back to APIPA (169.254.x.x) on first boot | Reboot the VM once the macvtap link is fully up — ugly but reliable |
| OEM key from BIOS MSDM table is hardware-bound | Works fine in a VM running on the same physical host (technically Microsoft's OEM license covers this) |
| No graceful shutdown via `virsh shutdown` | Requires QEMU guest agent inside Windows. Install via `virtio-win-guest-tools.exe` post-install |
| KVM has no built-in Hyper-V-style dynamic memory | Build one with virtio-balloon + qemu-ga + a userspace autoscaler (see `autoscaler/`) |

---

## Lessons

- **Unattended install pays off after the first failure.** Driving the Windows installer through `virsh send-key` is miserable. An autounattend.xml ISO takes 10 minutes to write and saves hours.
- **macvtap is the right choice for "VM as a LAN peer"** — simpler than a Linux bridge, no disruption to host networking — as long as you don't need the host to talk to the VM. If you do, add a second NIC.
- **Cloudflare Tunnel ≠ raw TCP proxy.** RDP/SSH over Cloudflare requires `cloudflared access` on the client side (it's authenticated access via CF Access, not a plain port forward). Good for security, annoying if you expected a URL to Just Work in mstsc.
- **ACPI table injection is a real option for activation,** not just a hack. `dmidecode` + `/sys/firmware/acpi/tables/MSDM` is a legitimate way for the VM to inherit the host's OEM license.
- **You don't need Hyper-V for dynamic memory.** Balloon driver + 100 lines of Python is enough.

---

## Repo layout

```
winvm-lab/
├── README.md                   # This file
├── vm/
│   ├── windows-vm.xml.example  # Full libvirt domain XML (placeholders for secrets)
│   ├── autounattend.xml.example
│   └── network.md              # Dual-NIC deep dive
├── scripts/
│   ├── install.sh              # Install QEMU/KVM/virt-manager/etc.
│   ├── extract-oem-key.sh      # Read the OEM key from host BIOS
│   ├── build-autounattend.sh   # genisoimage wrapper
│   ├── create-vm.sh            # virt-install one-shot
│   └── typekey.sh              # Helper for when send-key is unavoidable
├── autoscaler/
│   ├── autoscaler.py
│   ├── vm-autoscaler.service
│   ├── install.sh
│   └── README.md
├── cloudflared/
│   └── rdp-ingress.yml.example
└── docs/
    ├── 01-install-stack.md
    ├── 02-unattended-install.md
    ├── 03-networking.md
    ├── 04-activation.md
    ├── 05-cloudflare-rdp.md
    └── 06-dynamic-memory.md
```

---

## License

MIT.
