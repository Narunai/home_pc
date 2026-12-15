#!/usr/bin/env bash
set -euo pipefail

# Installs frps (Fast Reverse Proxy Server) on AWS EC2 Ubuntu 24.04
# Exposes port 8787 on EC2 Public IP and forwards traffic to the Home PC via port 7000.
# Usage: sudo bash setup_aws_gateway.sh [FRP_TOKEN] [FRP_PORT]

FRP_TOKEN="${1:-homepc-frp-2026}"
FRP_PORT="${2:-7000}"
FRP_VERSION="0.72.1"

ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64) FRP_ARCH="amd64" ;;
  aarch64|arm64) FRP_ARCH="arm64" ;;
  *) echo "Unsupported arch: $ARCH_RAW"; exit 1 ;;
esac

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TAR_NAME="frp_${FRP_VERSION}_linux_${FRP_ARCH}.tar.gz"
URL="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}/${TAR_NAME}"

echo "Downloading ${URL}..."
curl -sSL "$URL" -o "$TMP_DIR/$TAR_NAME"
tar -xzf "$TMP_DIR/$TAR_NAME" -C "$TMP_DIR"

install -m 0755 "$TMP_DIR/frp_${FRP_VERSION}_linux_${FRP_ARCH}/frps" /usr/local/bin/frps
mkdir -p /etc/frp

cat >/etc/frp/frps.toml <<EOF
bindPort = ${FRP_PORT}
auth.method = "token"
auth.token = "${FRP_TOKEN}"
EOF

cat >/etc/systemd/system/frps.service <<EOF
[Unit]
Description=FRP Reverse Tunnel Server (Home PC Gateway)
After=network.target

[Service]
Type=simple
ExecStart=/usr/local/bin/frps -c /etc/frp/frps.toml
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable frps
systemctl restart frps
systemctl --no-pager status frps | head -n 12

PUBLIC_IP="$(curl -sS https://checkip.amazonaws.com | tr -d '[:space:]')"
echo ""
echo "=========================================================="
echo "AWS EC2 Gateway (frps) is READY on ${PUBLIC_IP}!"
echo "Make sure AWS Security Group opens:"
echo "  - TCP ${FRP_PORT} (frp control tunnel)"
echo "  - TCP 8787 (Home PC Bridge API & WebSocket)"
echo "----------------------------------------------------------"
echo "server/.env on Windows PC:"
echo "AWS_HOST=${PUBLIC_IP}"
echo "FRP_PORT=${FRP_PORT}"
echo "FRP_TOKEN=${FRP_TOKEN}"
echo "=========================================================="
