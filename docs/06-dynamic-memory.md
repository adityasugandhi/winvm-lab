# 06 — Dynamic memory for KVM guests

Hyper-V has "Dynamic Memory" — a feature where the VM starts with some RAM, grows as the guest needs more, and shrinks when idle. KVM doesn't have this out of the box, but we can build it from three pieces.

## The building blocks

### 1. virtio-balloon

A paravirtualized device in the guest. The hypervisor can tell it to **inflate** (claim memory inside the guest and return the physical pages to the host) or **deflate** (release memory back to the guest). Windows sees less/more RAM in Task Manager as the balloon size changes.

Installed in Windows via `virtio-win-guest-tools.exe` from the VirtIO ISO. Driver name: "VirtIO Balloon Driver".

Libvirt XML:
```xml
<memballoon model='virtio' autodeflate='on'>
  <stats period='5'/>
</memballoon>
```

- `autodeflate='on'` tells the balloon to auto-deflate if the guest is under memory pressure (prevents OOM inside the guest).
- `<stats period='5'/>` enables the balloon to report memory stats every 5 seconds.

### 2. QEMU Guest Agent (qemu-ga)

A service running inside the VM that listens on a virtio-serial channel. The host can send it commands (`guest-get-osinfo`, `guest-shutdown`, `guest-fstrim`, etc.) and read back structured results. We use it mainly for its liveness check — the autoscaler verifies the guest is actually up before making memory decisions.

Installed alongside the balloon driver by `virtio-win-guest-tools.exe`. Service name: `QEMU-GA`.

Libvirt XML:
```xml
<channel type='unix'>
  <target type='virtio' name='org.qemu.guest_agent.0'/>
</channel>
```

### 3. Memory hotplug via maxMemory

To let the VM grow beyond its boot allocation, reserve hotplug "DIMM slots" up-front:

```xml
<maxMemory slots='16' unit='KiB'>25165824</maxMemory>  <!-- 24 GB ceiling -->
<memory unit='KiB'>4194304</memory>                    <!-- 4 GB boot -->
<currentMemory unit='KiB'>4194304</currentMemory>      <!-- 4 GB initial -->
```

Also requires a NUMA cell:
```xml
<cpu mode='host-passthrough' ...>
  <numa>
    <cell id='0' cpus='0-3' memory='4194304' unit='KiB'/>
  </numa>
</cpu>
```

With these in place, `virsh setmem <domain> <size> --live` works while the VM is running. Windows sees the extra RAM appear (or the balloon inflate) in real time.

## The autoscaler

[`autoscaler/autoscaler.py`](../autoscaler/autoscaler.py) is a ~200-line Python script that:

1. Polls `virsh domstats --balloon` every 15s to read guest memory usage
2. Reads `/proc/meminfo` to check host memory pressure
3. If guest has less than 20% free → grow by 1 GB (up to the ceiling)
4. If guest has more than 60% free for 2 consecutive polls → shrink by 1 GB (down to the floor)
5. Cooldown of 30s between adjustments to avoid thrashing
6. Refuses to grow if host has < 2 GB available (keeps the hypervisor safe)

Full logic: see the script. systemd unit in the same folder.

## Why pollng via `virsh domstats` not `virsh qemu-agent-command`

The guest agent's `guest-get-memory-block-info` command is Linux-only. Windows doesn't respond to it. But `domstats --balloon` reads the **balloon driver's** stats directly, which work on both Linux and Windows guests. That's why the autoscaler uses domstats rather than the guest agent for memory reads. The guest agent is still useful for liveness and shutdown.

## Observing it in action

Open Chrome with 30 tabs + a Docker Desktop Windows build inside the VM. Watch:

```bash
watch -n1 'sudo virsh dominfo windows-vm | grep memory'
journalctl -u vm-autoscaler -f
```

Within ~30 seconds you'll see the `Used memory` climb from 4GB → 6GB → 8GB as the autoscaler reacts. Close everything and wait two minutes, it shrinks back to 4GB.

## What this is NOT

- **Not RAM ballooning across multiple VMs.** This manages one VM against the host. For multi-VM setups, see `libvirt's memory policy` and `hugepages`.
- **Not a replacement for giving the VM enough RAM to start with.** If Windows spends all day swapping to disk because the floor is too low, raise the floor.
- **Not magic.** When the balloon inflates, Windows *actually has less RAM*. It will page out cached data. Apps don't crash (unlike if you yanked real DIMMs out), but I/O latency spikes temporarily.

## Further reading

- Virtio-balloon spec: https://docs.oasis-open.org/virtio/virtio/v1.2/csd01/virtio-v1.2-csd01.html
- libvirt memory tuning: https://libvirt.org/formatdomain.html#memory-tuning
- QEMU guest agent: https://wiki.qemu.org/Features/GuestAgent
