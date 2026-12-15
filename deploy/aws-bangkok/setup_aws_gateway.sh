#!/usr/bin/env bash
set -euo pipefail

# Installs the pure-Python Reverse TCP Tunnel Server (homepc-tunnel.service) on AWS EC2 Ubuntu 24.04.
# Exposes port 8787 on EC2 Public IP and forwards traffic to the Home PC via control port 7000.
# Usage: sudo bash setup_aws_gateway.sh [TUNNEL_TOKEN] [CONTROL_PORT]

TUNNEL_TOKEN="${1:-homepc-frp-2026}"
CONTROL_PORT="${2:-7000}"

# Stop legacy frps if present so ports 7000 and 8787 are free
if systemctl list-unit-files | grep -q '^frps\.service'; then
  systemctl stop frps || true
  systemctl disable frps || true
fi

RAW_URL="https://raw.githubusercontent.com/Narunai/home_pc/main/deploy/aws-bangkok/tunnel_server.py"
echo "Downloading ${RAW_URL}..."
curl -sSL "$RAW_URL" -o /usr/local/bin/tunnel_server.py
chmod 0755 /usr/local/bin/tunnel_server.py

cat >/etc/systemd/system/homepc-tunnel.service <<EOF
[Unit]
Description=Home PC Pure-Python Reverse TCP Tunnel Server
After=network.target

[Service]
Type=simple
ExecStart=/usr/bin/python3 /usr/local/bin/tunnel_server.py --control-port ${CONTROL_PORT} --public-port 8787 --token ${TUNNEL_TOKEN}
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable homepc-tunnel
systemctl restart homepc-tunnel
systemctl --no-pager status homepc-tunnel | head -n 12

PUBLIC_IP="$(curl -sS https://checkip.amazonaws.com | tr -d '[:space:]')"
echo ""
echo "=========================================================="
echo "AWS EC2 Gateway (homepc-tunnel) is READY on ${PUBLIC_IP}!"
echo "Make sure AWS Security Group opens:"
echo "  - TCP ${CONTROL_PORT} (tunnel control)"
echo "  - TCP 8787 (Home PC Bridge API & WebSocket)"
echo "----------------------------------------------------------"
echo "server/.env on Windows PC:"
echo "AWS_HOST=${PUBLIC_IP}"
echo "FRP_PORT=${CONTROL_PORT}"
echo "FRP_TOKEN=${TUNNEL_TOKEN}"
echo "=========================================================="
