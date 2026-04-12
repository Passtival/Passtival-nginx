#!/usr/bin/env bash
set -euo pipefail

DOMAIN="api.passtival.co.kr"
EMAIL="${1:-}"

if [[ -z "${EMAIL}" ]]; then
  echo "Usage: $0 <email>"
  exit 1
fi

sudo apt-get update
sudo apt-get install -y certbot python3-certbot-nginx

sudo certbot certonly --nginx \
  --non-interactive \
  --agree-tos \
  --email "${EMAIL}" \
  -d "${DOMAIN}"

echo "Certificate issued for ${DOMAIN}"
