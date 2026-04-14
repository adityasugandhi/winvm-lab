# 03 — Networking: macvtap, virbr0, and the dual-NIC pattern

Three sane ways to give a KVM guest network access. Which one you pick depends on whether other machines on your LAN should be able to reach the VM, and whether the host needs to talk to the VM.

## Option A: NAT (libvirt default, `virbr0`)

```
[VM] → virbr0 (NAT) → eno1 → LAN → internet
```

- VM gets an IP like `192.168.122.x`, NATted behind the host's LAN address
- **Pros:** works out of the box. Host ↔ VM talks freely.
- **Cons:** Other LAN devices can't initiate connections to the VM (needs port forwarding).

Good for: servers you'll only reach through a reverse proxy / Cloudflare Tunnel running on the host.

```xml
<interface type='network'>
  <source network='default'/>
  <model type='virtio'/>
</interface>
```

## Option B: Bridge (`br0`)

```
[VM] ──▶ br0 ──▶ eno1 ──▶ LAN router
          ▲
          │
        [host]
```

- Create a full Linux bridge (`br0`), enslave the host's NIC to it, move the host IP onto the bridge.
- **Pros:** VM is a first-class citizen on the LAN. Host ↔ VM works. Router sees the VM.
- **Cons:** Requires reconfiguring the host's networking. One typo = lose network access. Conflicts with NetworkManager / Docker bridge defaults in some setups.

## Option C: macvtap in bridge mode

```
[VM] ──┐
       ├──▶ eno1 ──▶ LAN router
[host] ─┘
```

- VM shares the physical NIC directly at the MAC layer. Router sees a separate device with its own MAC, gives it a DHCP lease.
- **Pros:** Simpler than setting up br0 — no host network changes. Non-disruptive.
- **Cons:** **Host and VM cannot communicate with each other over the shared NIC.** This is a Linux kernel restriction, not a bug. From the host, the VM's IP is simply unreachable.

```xml
<interface type='direct'>
  <source dev='eno1' mode='bridge'/>
  <model type='e1000e'/>
</interface>
```

## The dual-NIC pattern

What we use in this repo: **macvtap + NAT on the same VM.**

- macvtap NIC → LAN peer behavior (phones, laptops can RDP to it directly when at home)
- NAT NIC → host-reachable (cloudflared, autoscaler, scripts on the host talk here)

Inside Windows you get two Ethernet adapters. DHCP runs on both, no config needed. Windows routes traffic out whichever NIC has the right destination (the NAT IP is only used for host-local traffic).

```xml
<interface type='direct'>
  <source dev='eno1' mode='bridge'/>
  <model type='e1000e'/>
</interface>
<interface type='network'>
  <source network='default'/>
  <model type='e1000e'/>
</interface>
```

## e1000e vs virtio-net

- `e1000e`: slow but works without drivers. Use this at install time.
- `virtio`: ~10x throughput, but Windows needs the VirtIO NIC driver (from the VirtIO ISO) to recognize it.

Switch to `virtio` after installing `virtio-win-guest-tools.exe` in Windows.

## Finding the VM's IPs

**NAT (virbr0) side:**
```bash
sudo virsh net-dhcp-leases default
```

**LAN (macvtap) side:** the host can't see the VM over this NIC. Three ways to find it:

1. From another machine on the LAN:
   ```bash
   ping -c 1 10.0.0.255        # broadcast (some networks block this)
   arp -a | grep '52:54:00'    # QEMU MAC prefix
   ```
2. Router admin panel → connected devices → look for the computer name you set in autounattend (`WINVM` by default).
3. Inside the VM itself via VNC/RDP: `ipconfig`.

## Link-local / APIPA fallback (169.254.x.x)

If Windows shows a `169.254.x.x` address on the macvtap NIC, DHCP failed. Usually because:
- The router was slow to respond on first boot
- macvtap came up after Windows had already tried DHCP

**Fix:** reboot the VM (`virsh destroy windows-vm && virsh start windows-vm`). Or, inside Windows: `ipconfig /release && ipconfig /renew`.
