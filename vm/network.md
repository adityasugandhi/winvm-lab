# Dual-NIC networking: macvtap + virbr0

## The problem

We want the VM to behave like another machine on the home LAN — grab DHCP from the router, be reachable from phones/laptops by its LAN IP, show up in the router's device list.

The default libvirt NAT network (`virbr0`) doesn't do this. It puts the VM behind a NAT at `192.168.122.x`, unreachable from the rest of the LAN without port forwarding.

The natural fix is macvtap in bridge mode, which attaches the VM's virtual NIC directly to the host's physical NIC (e.g., `eno1`) at the MAC layer. The router sees a real device, gives it a real DHCP lease, and everyone on the LAN can reach it.

## The catch

macvtap has one famous limitation: **the host and the VM cannot talk to each other over that NIC.** This is a deliberate Linux kernel restriction to avoid loops. From the host, the VM's LAN IP appears unreachable.

Normally that's fine — you SSH/RDP from other machines. But in this project we have services *on the host* that need to reach the VM:

1. **cloudflared** — the Cloudflare Tunnel daemon runs on the host and needs to forward `rdp.yourdomain.tld` → `<VM>:3389`.
2. **The memory autoscaler** — it talks to the QEMU guest agent *and also* needs to confirm the guest is healthy, sometimes via direct connectivity.
3. **Any host-side scripting/ansible against the guest.**

## The fix

Give the VM two NICs:

```
          ┌─────────────────────────────┐
          │          VM                 │
          │                             │
          │  eth0              eth1     │
          │   │                  │      │
          └───┼──────────────────┼──────┘
              │                  │
              │ macvtap         │ bridge
              │ (bridge mode)    │ (NAT)
              │                  │
          ┌───▼──────┐       ┌───▼───┐
          │   eno1   │       │virbr0 │
          │ (LAN)    │       │(NAT)  │
          └──────────┘       └───────┘
```

- **eth0 via macvtap on eno1** — the VM gets a real LAN IP (`10.0.0.x` on our network). Phones/laptops RDP here directly when at home.
- **eth1 via virbr0** — the VM gets a private NAT IP (`192.168.122.x`). Host-side services use this address. Because virbr0 is an ordinary Linux bridge, the host and VM can talk freely over it.

Inside Windows, both NICs appear as ordinary Ethernet adapters. No special configuration needed — just let DHCP run on both.

## Libvirt XML

```xml
<!-- LAN-facing NIC: macvtap bridge on eno1 -->
<interface type='direct'>
  <source dev='eno1' mode='bridge'/>
  <model type='e1000e'/>
</interface>

<!-- Host-reachable NIC: libvirt's default NAT network -->
<interface type='network'>
  <source network='default'/>
  <model type='e1000e'/>
</interface>
```

Model `e1000e` is chosen over `virtio` so Windows has a working NIC before VirtIO drivers are installed. Swap to `virtio` after `virtio-win-guest-tools.exe` runs, if you want the perf boost (about 10x throughput).

## Finding the VM's IPs

- **virbr0 / NAT side:** `sudo virsh net-dhcp-leases default`
- **LAN side (macvtap):** arp-scan from another LAN host (NOT from the hypervisor host — it can't see the VM). Or check the router's DHCP leases page. Hostname is whatever you set in autounattend's `<ComputerName>`.

## When you don't need this

Skip the second NIC if:
- You never need the host to talk to the VM (SSH only from other machines).
- You're using a full Linux bridge (`br0`) instead of macvtap — with a real bridge, host-to-VM works fine.
- The VM is running on a dedicated virtualization host with nothing else on it.
