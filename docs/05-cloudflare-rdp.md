# 05 — RDP over Cloudflare Tunnel

## What we're setting up

Reach your Windows VM via `rdp.yourdomain.tld` from anywhere on the internet, without:
- Opening port 3389 on your router
- Exposing raw RDP to the world (a well-known brute-force target)
- Running a VPN

Traffic goes: `Mac → Cloudflare edge → encrypted tunnel → cloudflared on host → VM:3389`. Authentication is enforced by Cloudflare Access before the tunnel even reaches your host.

## Prerequisites

- Domain managed by Cloudflare
- `cloudflared` installed on the VM host
- An existing Cloudflare Tunnel (create with `cloudflared tunnel create <name>` if you don't have one)
- VM reachable from the host — this is where the second (virbr0) NIC matters; the host can't reach the VM over macvtap

## Ingress config

Add to your `cloudflared` config (commonly `/etc/cloudflared/config.yml`):

```yaml
tunnel: your-tunnel-uuid
credentials-file: /etc/cloudflared/your-tunnel-uuid.json

ingress:
  - hostname: rdp.yourdomain.tld
    service: rdp://192.168.122.84:3389   # VM's virbr0 IP, NOT the LAN IP
  - service: http_status:404             # catch-all, keep last
```

Reload: `sudo systemctl restart cloudflared`.

## DNS

Create a CNAME for `rdp.yourdomain.tld` pointing to your tunnel. Easiest: let cloudflared do it:

```bash
cloudflared tunnel route dns <tunnel-name> rdp.yourdomain.tld
```

## Cloudflare Access application

Raw RDP over the tunnel will be rejected until you create an Access Application for the hostname. This is the security layer that gatekeeps who can connect.

Cloudflare dashboard → **Zero Trust → Access → Applications → Add an application → Self-hosted**:
- Name: `Windows VM RDP`
- Session duration: 24h (or whatever)
- Application domain: `rdp.yourdomain.tld`
- Identity providers: your email/Google/GitHub/etc.

Then add a policy:
- Name: `Only me`
- Action: Allow
- Rule: Email = `you@example.com` (or a group)

## Connecting from a client

Cloudflare Tunnel RDP is **not a raw port forward.** Microsoft Remote Desktop / Windows App cannot connect to the hostname directly. You need `cloudflared` on the client to bridge.

### macOS / Linux

```bash
brew install cloudflare/cloudflare/cloudflared
# or: sudo apt install cloudflared

# First time: authenticate with Cloudflare Access
cloudflared access login rdp.yourdomain.tld

# Open the proxy (leave this running)
cloudflared access rdp --hostname=rdp.yourdomain.tld --url=localhost:3389
```

Then in your RDP client, connect to `localhost:3389` with your Windows VM credentials.

### Windows

```powershell
# Install via MSI from https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/
cloudflared.exe access rdp --hostname=rdp.yourdomain.tld --url=localhost:3389
```

Then mstsc to `localhost:3389`.

## Why the local proxy

Cloudflare Tunnel is HTTP/2-native. Non-HTTP protocols (RDP, SSH, TCP) are encapsulated inside WebSocket streams. The `cloudflared access rdp` command terminates that WebSocket locally and re-emits raw RDP on `localhost:3389` for your client to consume.

The benefit is that your RDP traffic is always encrypted (TLS at CF edge → QUIC/HTTP2 tunnel to host) and always authenticated (Cloudflare Access before tunnel establishment). The cost is one extra command on the client.

## Just want LAN RDP?

Skip all of this. From any machine on your home network:
```
mstsc.exe   (or Windows App on Mac)
PC: <VM's LAN IP>
```

The VM's LAN IP is whatever it got from your router's DHCP on the macvtap NIC. Find it from the router admin panel or by arp-scanning from another LAN host.

No tunnel, no Access, no client-side `cloudflared`. Just raw LAN RDP with the VM's NLA handling auth.
