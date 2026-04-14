# VM memory autoscaler

Hyper-V-style dynamic memory for KVM guests. Watches guest memory pressure via the QEMU guest agent and calls `virsh setmem --live` to grow or shrink the guest's RAM.

## How it works

```
         ┌──────────────────────────┐
         │       Windows VM         │
         │                          │
         │  virtio-balloon driver   │◀──┐
         │         +                │   │ inflate/deflate
         │  qemu-ga service         │   │
         └──────────┬───────────────┘   │
                    │ memory stats      │
                    │ via virtio-serial │
                    ▼                   │
         ┌──────────────────────────────┴────┐
         │  QEMU monitor socket               │
         └──────────────┬─────────────────────┘
                        │
              ┌─────────▼──────────┐
              │   autoscaler.py    │
              │                    │    polls every 15s
              │  if free < 20%:    │    adjusts memory
              │     grow +1GB      │    respects host
              │  if free > 60%:    │    ceiling
              │     shrink -1GB    │
              └────────────────────┘
```

## Prerequisites

**In the VM (Windows):**
- `virtio-balloon` driver installed (Device Manager → System devices → "VirtIO Balloon Driver")
- `qemu-ga` service running (install via `virtio-win-guest-tools.exe` from the VirtIO ISO)

**On the host (libvirt XML):**
```xml
<maxMemory slots='16' unit='KiB'>25165824</maxMemory>  <!-- 24GB max -->
<memory unit='KiB'>4194304</memory>                    <!-- 4GB boot -->

<memballoon model='virtio' autodeflate='on'>
  <stats period='5'/>
</memballoon>

<channel type='unix'>
  <target type='virtio' name='org.qemu.guest_agent.0'/>
</channel>
```

## Install

```bash
sudo ./install.sh
```

Drops `autoscaler.py` into `/opt/vm-autoscaler/`, installs the systemd unit, starts it.

## Configuration

Edit `/etc/systemd/system/vm-autoscaler.service` to tune:

| Env var | Default | Meaning |
|---|---|---|
| `AUTOSCALER_DOMAIN` | `windows-vm` | libvirt domain name |
| `AUTOSCALER_MIN_MB` | `2048` | Never shrink below this |
| `AUTOSCALER_MAX_MB` | `24576` | Never grow past this (must be ≤ `<maxMemory>` in XML) |
| `AUTOSCALER_STEP_MB` | `1024` | How much to grow/shrink per adjustment |
| `AUTOSCALER_GROW` | `0.20` | Grow when guest available < 20% of current |
| `AUTOSCALER_SHRINK` | `0.60` | Shrink when guest available > 60% of current |
| `AUTOSCALER_POLL` | `15` | Seconds between polls |
| `AUTOSCALER_COOLDOWN` | `30` | Min seconds between adjustments (hysteresis) |

After editing: `sudo systemctl daemon-reload && sudo systemctl restart vm-autoscaler`.

## Observability

```bash
# Tail logs
journalctl -u vm-autoscaler -f

# Live guest memory from the host
watch -n1 'sudo virsh dominfo windows-vm | grep memory; sudo virsh domstats windows-vm --balloon'

# Manual test: shrink, then grow
sudo virsh setmem windows-vm 4G --live
sudo virsh setmem windows-vm 8G --live
```

## Safety guards

- **Host reserve**: if host `MemAvailable` < 2GB, the autoscaler refuses to grow the VM even under pressure. Prevents OOM on the hypervisor.
- **Floor and ceiling**: `MIN_MB` and `MAX_MB` are hard limits regardless of pressure.
- **Cooldown**: 30s between adjustments prevents thrashing.
- **Shrink patience**: requires 2 consecutive shrink-eligible polls before acting, so brief memory dips don't cause immediate downsizing.

## Troubleshooting

**"guest-agent ping failed" in logs**
Guest agent isn't running. In the VM: `Get-Service QEMU-GA | Start-Service`. If the service doesn't exist, reinstall `virtio-win-guest-tools.exe`.

**Memory doesn't actually shrink in Windows Task Manager**
The balloon has inflated inside the guest — Windows *sees* less memory because the balloon driver has claimed it for the host. Check `virsh dominfo windows-vm | grep Used` — that's the real live allocation.

**Balloon stats always show 0**
Either the balloon driver isn't loaded, or `<stats period='5'/>` is missing from `<memballoon>`.
