#!/usr/bin/env bash
set -euo pipefail

DOMAIN="api.passtival.co.kr"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "[1/5] Ensure nginx site directories exist"
sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/conf.d

echo "[2/5] Install nginx.conf"
sudo cp "${REPO_ROOT}/nginx/nginx.conf" /etc/nginx/nginx.conf

echo "[3/5] Install site config"
sudo cp "${REPO_ROOT}/nginx/sites-available/${DOMAIN}.conf" "/etc/nginx/sites-available/${DOMAIN}.conf"

echo "[4/5] Install upstream server list"
if [[ ! -f "${REPO_ROOT}/nginx/upstreams.conf" ]]; then
  echo "Missing ${REPO_ROOT}/nginx/upstreams.conf"
  exit 1
fi
sudo cp "${REPO_ROOT}/nginx/upstreams.conf" /etc/nginx/conf.d/passtival-upstreams.conf

echo "[5/5] Enable site symlink"
sudo ln -sfn "/etc/nginx/sites-available/${DOMAIN}.conf" "/etc/nginx/sites-enabled/${DOMAIN}.conf"

echo "Installed nginx configuration for ${DOMAIN}"
