#!/usr/bin/env bash
set -euo pipefail
if (( EUID != 0 )); then
    echo "Run as root: sudo bash $0 [path-to-wifi-recovery.sh]" >&2
    exit 1
fi
src=${1:-"$(dirname "$(readlink -f "$0")")/wifi-recovery.sh"}
for cmd in nmcli curl flock timeout systemctl install bash; do
    command -v "$cmd" >/dev/null || { echo "Missing dependency: $cmd" >&2; exit 1; }
done
bash -n "$src"
systemctl is-active --quiet NetworkManager.service || { echo "NetworkManager must be running" >&2; exit 1; }
install -o root -g root -m 0755 "$src" /usr/local/sbin/wifi-recovery
cat > /etc/systemd/system/wifi-recovery.service <<'UNIT'
[Unit]
Description=Continuous Wi-Fi recovery
After=NetworkManager.service
Wants=NetworkManager.service

[Service]
Type=simple
ExecStart=/usr/local/sbin/wifi-recovery
Environment=WIFI_LOCK_DIR=/run/wifi-recovery
RuntimeDirectory=wifi-recovery
Restart=always
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable wifi-recovery.service
systemctl restart wifi-recovery.service
systemctl --no-pager status wifi-recovery.service
