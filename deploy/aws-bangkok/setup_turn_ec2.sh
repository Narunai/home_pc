#!/usr/bin/env bash
set -euo pipefail

# One-command coturn (STUN + TURN) installer for AWS EC2 Ubuntu 24.04 in Bangkok (ap-southeast-7)
# Usage: sudo bash setup_turn_ec2.sh <TURN_USER> <TURN_PASS>

TURN_USER="${1:-homepc}"
TURN_PASS="${2:-$(openssl rand -hex 12)}"
PUBLIC_IP="$(curl -sS https://checkip.amazonaws.com | tr -d '[:space:]')"
PRIVATE_IP="$(hostname -I | awk '{print $1}')"

echo "Installing coturn on AWS EC2 (Public IP: $PUBLIC_IP, Private IP: $PRIVATE_IP)..."
apt-get update -qq
apt-get install -y -qq coturn

sed -i 's/^#TURNSERVER_ENABLED=1/TURNSERVER_ENABLED=1/' /etc/default/coturn || true
grep -q '^TURNSERVER_ENABLED=1' /etc/default/coturn || echo 'TURNSERVER_ENABLED=1' >> /etc/default/coturn

cat >/etc/turnserver.conf <<EOF
listening-port=3478
listening-ip=${PRIVATE_IP}
external-ip=${PUBLIC_IP}/${PRIVATE_IP}
min-port=49152
max-port=65535
fingerprint
lt-cred-mech
realm=homepc.local
user=${TURN_USER}:${TURN_PASS}
no-multicast-peers
no-cli
simple-log
EOF

systemctl enable coturn
systemctl restart coturn
systemctl --no-pager status coturn | head -n 12

echo ""
echo "=========================================================="
echo "AWS EC2 Bangkok TURN Server is READY!"
echo "Paste these 4 lines into your Windows PC's server/.env:"
echo "----------------------------------------------------------"
echo "STUN_URL=stun:${PUBLIC_IP}:3478"
echo "TURN_URL=turn:${PUBLIC_IP}:3478"
echo "TURN_USERNAME=${TURN_USER}"
echo "TURN_PASSWORD=${TURN_PASS}"
echo "=========================================================="
