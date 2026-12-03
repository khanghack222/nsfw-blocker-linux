#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với sudo: sudo ./uninstall.sh"
  exit 1
fi

echo "[1/4] Gỡ cấu hình chặn DNS 18+..."
rm -f /etc/NetworkManager/conf.d/15-family-dns.conf \
      /etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf \
      /etc/NetworkManager/dnsmasq.d/99-hagezi-nsfw.conf
systemctl reload-or-restart NetworkManager || true

echo "[2/4] Khôi phục nftables..."
if [ -f /etc/nftables.conf.bak ]; then
  mv /etc/nftables.conf.bak /etc/nftables.conf
  /usr/sbin/nft -f /etc/nftables.conf || true
else
  /usr/sbin/nft flush ruleset || true
  systemctl disable --now nftables || true
fi

echo "[3/4] Gỡ policy & extension Chromium..."
rm -f /etc/chromium/policies/managed/privacy-nsfw.json
rm -rf /usr/share/chromium/extensions/nsfw-search-guard

echo "[4/4] Gỡ hoàn tất. Khởi động lại trình duyệt để áp dụng."
