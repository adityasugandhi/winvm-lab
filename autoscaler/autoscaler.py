#!/usr/bin/env python3
"""
VM memory autoscaler for QEMU/KVM.

Polls the QEMU guest agent for Windows memory stats, then calls
`virsh setmem --live` to grow or shrink the guest's RAM in real time.
Mimics Hyper-V Dynamic Memory using virtio-balloon.

Requirements inside the guest:
    - virtio-balloon driver installed (Device Manager -> "VirtIO Balloon Driver")
    - qemu-ga service running (from virtio-win-guest-tools.exe)

Requirements on the host:
    - Libvirt domain XML must include:
        <maxMemory slots='N' unit='KiB'>...</maxMemory>
        <memballoon model='virtio' autodeflate='on'><stats period='5'/></memballoon>
        <channel type='unix'><target type='virtio' name='org.qemu.guest_agent.0'/></channel>
    - Run as root (needs libvirt system URI).
"""
from __future__ import annotations

import argparse
import json
import logging
import os
import signal
import subprocess
import sys
import time
from dataclasses import dataclass

DEFAULT_DOMAIN = "windows-vm"
DEFAULT_POLL_SEC = 15
DEFAULT_MIN_MB = 2048         # floor: don't shrink below this
DEFAULT_MAX_MB = 24576        # ceiling: don't grow past this (must be <= maxMemory in XML)
DEFAULT_STEP_MB = 1024        # how much to grow/shrink per adjustment
DEFAULT_GROW_THRESHOLD = 0.20 # grow if guest available < 20% of current
DEFAULT_SHRINK_THRESHOLD = 0.60  # shrink if guest available > 60% for N consecutive polls
DEFAULT_SHRINK_PATIENCE = 2   # consecutive shrink-eligible polls before acting
DEFAULT_COOLDOWN_SEC = 30     # minimum gap between adjustments
HOST_RESERVE_MB = 2048        # refuse to grow if host MemAvailable drops below this

log = logging.getLogger("autoscaler")


@dataclass
class GuestMem:
    total_mb: int
    available_mb: int

    @property
    def available_pct(self) -> float:
        return self.available_mb / max(self.total_mb, 1)


def run_virsh(args: list[str], check: bool = True) -> str:
    """Run virsh with --connect qemu:///system and return stdout."""
    cmd = ["virsh", "--connect", "qemu:///system", *args]
    log.debug("exec: %s", " ".join(cmd))
    result = subprocess.run(cmd, capture_output=True, text=True, check=check)
    return result.stdout.strip()


def guest_agent_call(domain: str, execute: str, arguments: dict | None = None) -> dict:
    """Invoke a QGA command via virsh qemu-agent-command."""
    payload = {"execute": execute}
    if arguments:
        payload["arguments"] = arguments
    out = run_virsh(
        ["qemu-agent-command", domain, json.dumps(payload), "--timeout", "5"]
    )
    return json.loads(out) if out else {}


def get_guest_memory(domain: str) -> GuestMem | None:
    """Return guest memory stats (MB) via QGA, or None if unavailable."""
    try:
        # guest-get-memory-block-info is one option but guest-get-memory-block-info
        # is Linux-only. For Windows we use guest-exec-status + wmic, or simpler:
        # use `virsh domstats --balloon` which reads virtio-balloon stats.
        out = run_virsh(
            ["domstats", domain, "--balloon", "--raw", "--nowait"],
            check=False,
        )
        # IMPORTANT: the denominator is balloon.current (what the guest
        # actually sees right now), NOT balloon.maximum. Using maximum
        # makes the scaler think a 5GB-free / 9GB-current guest is "23%"
        # when it's actually 56% free.
        total_kib = None    # balloon.current (guest's present allocation)
        avail_kib = None
        for line in out.splitlines():
            line = line.strip()
            if line.startswith("balloon.current="):
                total_kib = int(line.split("=", 1)[1])
            elif line.startswith("balloon.unused="):
                avail_kib = int(line.split("=", 1)[1])
            elif line.startswith("balloon.usable=") and avail_kib is None:
                # fallback: usable is the guest's free+cache
                avail_kib = int(line.split("=", 1)[1])
        if total_kib and avail_kib is not None:
            return GuestMem(total_mb=total_kib // 1024, available_mb=avail_kib // 1024)
    except Exception as e:
        log.warning("domstats failed: %s", e)

    # Fallback: ask the guest agent directly
    try:
        resp = guest_agent_call(domain, "guest-get-osinfo")
        if resp:
            log.debug("guest agent alive: %s", resp)
    except Exception as e:
        log.warning("guest-agent ping failed: %s", e)

    return None


def get_current_memory_mb(domain: str) -> int:
    """Current live memory allocation in MB."""
    out = run_virsh(["dominfo", domain])
    for line in out.splitlines():
        if line.strip().startswith("Used memory:"):
            kib = int(line.split(":", 1)[1].strip().split()[0])
            return kib // 1024
    raise RuntimeError("could not parse dominfo memory")


def get_max_memory_mb(domain: str) -> int:
    """Max allocatable memory (from <maxMemory>) in MB."""
    out = run_virsh(["dominfo", domain])
    for line in out.splitlines():
        if line.strip().startswith("Max memory:"):
            kib = int(line.split(":", 1)[1].strip().split()[0])
            return kib // 1024
    raise RuntimeError("could not parse dominfo max memory")


def get_host_available_mb() -> int:
    """Parse /proc/meminfo MemAvailable in MB."""
    with open("/proc/meminfo") as f:
        for line in f:
            if line.startswith("MemAvailable:"):
                return int(line.split()[1]) // 1024
    return 0


def set_memory_mb(domain: str, mb: int) -> None:
    """virsh setmem --live (KiB)."""
    kib = mb * 1024
    run_virsh(["setmem", domain, f"{kib}", "--live"])


class Autoscaler:
    def __init__(self, args: argparse.Namespace) -> None:
        self.domain = args.domain
        self.min_mb = args.min_mb
        self.max_mb = args.max_mb
        self.step_mb = args.step_mb
        self.grow_at = args.grow_threshold
        self.shrink_at = args.shrink_threshold
        self.shrink_patience = args.shrink_patience
        self.cooldown = args.cooldown
        self.poll = args.poll
        self.shrink_counter = 0
        self.last_action_ts = 0.0
        self.stop = False

    def handle_signal(self, *_args) -> None:
        log.info("shutdown signal received")
        self.stop = True

    def eligible_for_action(self) -> bool:
        return (time.monotonic() - self.last_action_ts) >= self.cooldown

    def grow(self, current_mb: int) -> None:
        target = min(current_mb + self.step_mb, self.max_mb)
        if target <= current_mb:
            log.debug("at max (%d MB), skipping grow", self.max_mb)
            return
        host_avail = get_host_available_mb()
        if host_avail < HOST_RESERVE_MB:
            log.warning(
                "host only has %d MB available; refusing to grow VM",
                host_avail,
            )
            return
        log.info("grow %d MB -> %d MB (host_avail=%d MB)", current_mb, target, host_avail)
        set_memory_mb(self.domain, target)
        self.last_action_ts = time.monotonic()
        self.shrink_counter = 0

    def shrink(self, current_mb: int) -> None:
        target = max(current_mb - self.step_mb, self.min_mb)
        if target >= current_mb:
            log.debug("at min (%d MB), skipping shrink", self.min_mb)
            return
        log.info("shrink %d MB -> %d MB", current_mb, target)
        set_memory_mb(self.domain, target)
        self.last_action_ts = time.monotonic()
        self.shrink_counter = 0

    def tick(self) -> None:
        g = get_guest_memory(self.domain)
        current_mb = get_current_memory_mb(self.domain)
        max_mb = get_max_memory_mb(self.domain)
        host_avail = get_host_available_mb()

        log.info(
            "tick: current=%d MB max=%d MB host_avail=%d MB guest=%s",
            current_mb,
            max_mb,
            host_avail,
            f"{g.available_mb}/{g.total_mb} MB ({g.available_pct:.0%})" if g else "unavailable",
        )

        if g is None:
            return  # no stats, don't do anything

        if not self.eligible_for_action():
            log.debug("cooldown (%ds remaining)", self.cooldown - (time.monotonic() - self.last_action_ts))
            return

        if g.available_pct < self.grow_at:
            self.grow(current_mb)
        elif g.available_pct > self.shrink_at:
            self.shrink_counter += 1
            if self.shrink_counter >= self.shrink_patience:
                self.shrink(current_mb)
            else:
                log.debug(
                    "shrink-eligible (%d/%d polls)", self.shrink_counter, self.shrink_patience
                )
        else:
            self.shrink_counter = 0

    def run(self) -> None:
        signal.signal(signal.SIGTERM, self.handle_signal)
        signal.signal(signal.SIGINT, self.handle_signal)
        log.info(
            "autoscaler started: domain=%s min=%d max=%d step=%d grow<%.0f%% shrink>%.0f%% poll=%ds",
            self.domain,
            self.min_mb,
            self.max_mb,
            self.step_mb,
            self.grow_at * 100,
            self.shrink_at * 100,
            self.poll,
        )
        while not self.stop:
            try:
                self.tick()
            except subprocess.CalledProcessError as e:
                log.error("virsh failed: %s | stderr=%s", e, e.stderr)
            except Exception as e:
                log.exception("tick failed: %s", e)
            for _ in range(self.poll):
                if self.stop:
                    break
                time.sleep(1)
        log.info("autoscaler exited")


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--domain", default=os.getenv("AUTOSCALER_DOMAIN", DEFAULT_DOMAIN))
    p.add_argument("--min-mb", type=int, default=int(os.getenv("AUTOSCALER_MIN_MB", DEFAULT_MIN_MB)))
    p.add_argument("--max-mb", type=int, default=int(os.getenv("AUTOSCALER_MAX_MB", DEFAULT_MAX_MB)))
    p.add_argument("--step-mb", type=int, default=int(os.getenv("AUTOSCALER_STEP_MB", DEFAULT_STEP_MB)))
    p.add_argument("--grow-threshold", type=float, default=float(os.getenv("AUTOSCALER_GROW", DEFAULT_GROW_THRESHOLD)))
    p.add_argument("--shrink-threshold", type=float, default=float(os.getenv("AUTOSCALER_SHRINK", DEFAULT_SHRINK_THRESHOLD)))
    p.add_argument("--shrink-patience", type=int, default=int(os.getenv("AUTOSCALER_SHRINK_PATIENCE", DEFAULT_SHRINK_PATIENCE)))
    p.add_argument("--cooldown", type=int, default=int(os.getenv("AUTOSCALER_COOLDOWN", DEFAULT_COOLDOWN_SEC)))
    p.add_argument("--poll", type=int, default=int(os.getenv("AUTOSCALER_POLL", DEFAULT_POLL_SEC)))
    p.add_argument("--verbose", "-v", action="store_true")
    return p.parse_args()


def main() -> int:
    args = parse_args()
    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
    )
    try:
        Autoscaler(args).run()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == "__main__":
    sys.exit(main())
