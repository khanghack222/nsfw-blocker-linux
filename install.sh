#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với sudo: sudo ./install.sh"
  exit 1
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "[1/5] Cài đặt NetworkManager + dnsmasq + Cloudflare Family DNS..."
install -d -m 755 /etc/NetworkManager/conf.d /etc/NetworkManager/dnsmasq.d
install -m 644 "${REPO_DIR}/configs/networkmanager/00-use-dnsmasq.conf" /etc/NetworkManager/conf.d/00-use-dnsmasq.conf
install -m 644 "${REPO_DIR}/configs/networkmanager/15-family-dns.conf" /etc/NetworkManager/conf.d/15-family-dns.conf
echo "cache-size=4096" >/etc/NetworkManager/dnsmasq.d/00-cache.conf
chmod 644 /etc/NetworkManager/dnsmasq.d/00-cache.conf

echo "[2/5] Cài đặt bộ cập nhật danh sách chặn DNS & systemd timer..."
install -m 755 "${REPO_DIR}/configs/update-adblock-dns" /usr/local/sbin/update-adblock-dns
install -m 644 "${REPO_DIR}/configs/systemd/adblock-dns-update.service" /etc/systemd/system/adblock-dns-update.service
install -m 644 "${REPO_DIR}/configs/systemd/adblock-dns-update.timer" /etc/systemd/system/adblock-dns-update.timer
systemctl daemon-reload
systemctl enable --now adblock-dns-update.timer
/usr/local/sbin/update-adblock-dns

echo "[3/5] Cài đặt tường lửa nftables chống vượt rào DNS/DoT..."
if [ -f /etc/nftables.conf ] && [ ! -f /etc/nftables.conf.bak ]; then
  cp /etc/nftables.conf /etc/nftables.conf.bak
fi
install -m 644 "${REPO_DIR}/configs/nftables.conf" /etc/nftables.conf
/usr/sbin/nft -c -f /etc/nftables.conf
systemctl enable --now nftables

echo "[4/5] Cài đặt policy Chromium & extension NSFW Search Guard..."
install -d -m 755 /etc/chromium/policies/managed /etc/chromium.d /usr/share/chromium/extensions/nsfw-search-guard
install -m 644 "${REPO_DIR}/configs/chromium/privacy-nsfw.json" /etc/chromium/policies/managed/privacy-nsfw.json
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/manifest.json" /usr/share/chromium/extensions/nsfw-search-guard/manifest.json
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/bg.js" /usr/share/chromium/extensions/nsfw-search-guard/bg.js
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/rules.json" /usr/share/chromium/extensions/nsfw-search-guard/rules.json

echo "[5/5] Cài đặt policy Firefox ESR (nếu có)..."
if [ -d /etc/firefox ] || command -v firefox-esr >/dev/null 2>&1 || command -v firefox >/dev/null 2>&1; then
  install -d -m 755 /etc/firefox/policies
  install -m 644 "${REPO_DIR}/configs/firefox/policies.json" /etc/firefox/policies/policies.json
fi

echo "Hoàn tất! Chạy ./status.sh để kiểm tra."
