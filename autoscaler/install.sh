#!/usr/bin/env bash
# Install the autoscaler to /opt/vm-autoscaler and enable the systemd service.
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    exec sudo bash "$0" "$@"
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "==> Installing autoscaler.py to /opt/vm-autoscaler/"
install -d -m 755 /opt/vm-autoscaler
install -m 755 "$SCRIPT_DIR/autoscaler.py" /opt/vm-autoscaler/autoscaler.py

echo "==> Installing systemd unit"
install -m 644 "$SCRIPT_DIR/vm-autoscaler.service" /etc/systemd/system/vm-autoscaler.service

echo "==> Reloading systemd"
systemctl daemon-reload

echo "==> Enabling + starting vm-autoscaler"
systemctl enable --now vm-autoscaler.service

echo
systemctl --no-pager status vm-autoscaler.service || true

echo
echo "Follow logs with:  journalctl -u vm-autoscaler -f"
echo "Stop with:         sudo systemctl stop vm-autoscaler"
echo "Edit config at:    /etc/systemd/system/vm-autoscaler.service"
