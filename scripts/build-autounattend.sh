#!/usr/bin/env bash
# Package vm/autounattend.xml into a tiny ISO that Windows Setup will
# automatically consume when attached as a CD-ROM.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
SRC="$REPO_ROOT/vm/autounattend.xml"
OUT="${1:-/var/lib/libvirt/isos/autounattend.iso}"

if [[ ! -f "$SRC" ]]; then
    echo "ERROR: $SRC not found. Copy vm/autounattend.xml.example and fill it in." >&2
    exit 1
fi

if grep -q '{{.*}}' "$SRC"; then
    echo "ERROR: $SRC still contains {{placeholders}}. Fill them in first." >&2
    grep -n '{{.*}}' "$SRC" >&2
    exit 1
fi

TMPDIR=$(mktemp -d)
trap 'rm -rf "$TMPDIR"' EXIT

cp "$SRC" "$TMPDIR/autounattend.xml"

echo "==> Building ISO at $OUT"
if [[ "$OUT" == /var/lib/libvirt/* ]]; then
    sudo genisoimage -o "$OUT" -J -r "$TMPDIR/"
    sudo chmod 644 "$OUT"
else
    genisoimage -o "$OUT" -J -r "$TMPDIR/"
fi

echo "Done: $OUT"
