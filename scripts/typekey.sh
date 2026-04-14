#!/usr/bin/env bash
# Type a string into a running VM via `virsh send-key`, one character at a time.
# Use this ONLY when unattended install isn't an option and you need to drive
# the Windows installer with keystrokes.
#
# Usage: ./typekey.sh <vm-name> "<text to type>"
set -euo pipefail

VM="${1:-windows-vm}"
TEXT="${2:-}"
DELAY_SEC="${DELAY_SEC:-0.05}"

if [[ -z "$TEXT" ]]; then
    echo "Usage: $0 <vm-name> <text>" >&2
    exit 1
fi

type_char() {
    local c="$1"
    local key=""
    case "$c" in
        a) key="KEY_A" ;; b) key="KEY_B" ;; c) key="KEY_C" ;; d) key="KEY_D" ;;
        e) key="KEY_E" ;; f) key="KEY_F" ;; g) key="KEY_G" ;; h) key="KEY_H" ;;
        i) key="KEY_I" ;; j) key="KEY_J" ;; k) key="KEY_K" ;; l) key="KEY_L" ;;
        m) key="KEY_M" ;; n) key="KEY_N" ;; o) key="KEY_O" ;; p) key="KEY_P" ;;
        q) key="KEY_Q" ;; r) key="KEY_R" ;; s) key="KEY_S" ;; t) key="KEY_T" ;;
        u) key="KEY_U" ;; v) key="KEY_V" ;; w) key="KEY_W" ;; x) key="KEY_X" ;;
        y) key="KEY_Y" ;; z) key="KEY_Z" ;;
        A) key="KEY_LEFTSHIFT KEY_A" ;; B) key="KEY_LEFTSHIFT KEY_B" ;;
        C) key="KEY_LEFTSHIFT KEY_C" ;; D) key="KEY_LEFTSHIFT KEY_D" ;;
        E) key="KEY_LEFTSHIFT KEY_E" ;; F) key="KEY_LEFTSHIFT KEY_F" ;;
        G) key="KEY_LEFTSHIFT KEY_G" ;; H) key="KEY_LEFTSHIFT KEY_H" ;;
        I) key="KEY_LEFTSHIFT KEY_I" ;; J) key="KEY_LEFTSHIFT KEY_J" ;;
        K) key="KEY_LEFTSHIFT KEY_K" ;; L) key="KEY_LEFTSHIFT KEY_L" ;;
        M) key="KEY_LEFTSHIFT KEY_M" ;; N) key="KEY_LEFTSHIFT KEY_N" ;;
        O) key="KEY_LEFTSHIFT KEY_O" ;; P) key="KEY_LEFTSHIFT KEY_P" ;;
        Q) key="KEY_LEFTSHIFT KEY_Q" ;; R) key="KEY_LEFTSHIFT KEY_R" ;;
        S) key="KEY_LEFTSHIFT KEY_S" ;; T) key="KEY_LEFTSHIFT KEY_T" ;;
        U) key="KEY_LEFTSHIFT KEY_U" ;; V) key="KEY_LEFTSHIFT KEY_V" ;;
        W) key="KEY_LEFTSHIFT KEY_W" ;; X) key="KEY_LEFTSHIFT KEY_X" ;;
        Y) key="KEY_LEFTSHIFT KEY_Y" ;; Z) key="KEY_LEFTSHIFT KEY_Z" ;;
        0) key="KEY_0" ;; 1) key="KEY_1" ;; 2) key="KEY_2" ;; 3) key="KEY_3" ;;
        4) key="KEY_4" ;; 5) key="KEY_5" ;; 6) key="KEY_6" ;; 7) key="KEY_7" ;;
        8) key="KEY_8" ;; 9) key="KEY_9" ;;
        " ") key="KEY_SPACE" ;;
        ".") key="KEY_DOT" ;;
        ",") key="KEY_COMMA" ;;
        "-") key="KEY_MINUS" ;;
        "_") key="KEY_LEFTSHIFT KEY_MINUS" ;;
        "=") key="KEY_EQUAL" ;;
        "+") key="KEY_LEFTSHIFT KEY_EQUAL" ;;
        "/") key="KEY_SLASH" ;;
        "\\") key="KEY_BACKSLASH" ;;
        ":") key="KEY_LEFTSHIFT KEY_SEMICOLON" ;;
        ";") key="KEY_SEMICOLON" ;;
        "'") key="KEY_APOSTROPHE" ;;
        '"') key="KEY_LEFTSHIFT KEY_APOSTROPHE" ;;
        "@") key="KEY_LEFTSHIFT KEY_2" ;;
        "#") key="KEY_LEFTSHIFT KEY_3" ;;
        "\$") key="KEY_LEFTSHIFT KEY_4" ;;
        "%") key="KEY_LEFTSHIFT KEY_5" ;;
        "&") key="KEY_LEFTSHIFT KEY_7" ;;
        "*") key="KEY_LEFTSHIFT KEY_8" ;;
        "(") key="KEY_LEFTSHIFT KEY_9" ;;
        ")") key="KEY_LEFTSHIFT KEY_0" ;;
        "!") key="KEY_LEFTSHIFT KEY_1" ;;
        "?") key="KEY_LEFTSHIFT KEY_SLASH" ;;
        "|") key="KEY_LEFTSHIFT KEY_BACKSLASH" ;;
        *) echo "Unknown character: '$c'" >&2; return ;;
    esac
    sudo virsh send-key "$VM" $key > /dev/null 2>&1
}

for (( i=0; i<${#TEXT}; i++ )); do
    type_char "${TEXT:$i:1}"
    sleep "$DELAY_SEC"
done
