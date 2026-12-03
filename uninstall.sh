#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với sudo: sudo ./uninstall.sh"
  exit 1
fi

LOCK_FILE="/etc/nsfw-blocker.lock"
if [ -f "${LOCK_FILE}" ]; then
  # shellcheck disable=SC1090
  source "${LOCK_FILE}"
  HDR=$(curl -fsSI -m 5 https://cloudflare.com 2>/dev/null | awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)
  if [ -n "${HDR}" ]; then
    NOW_EPOCH=$(date -d "${HDR}" +%s 2>/dev/null || date +%s)
  else
    NOW_EPOCH=$(date +%s)
  fi

  if [ "${NOW_EPOCH}" -lt "${UNLOCK_EPOCH:-0}" ]; then
    REM=$((UNLOCK_EPOCH - NOW_EPOCH))
    D=$((REM / 86400))
    H=$(((REM % 86400) / 3600))
    M=$(((REM % 3600) / 60))
    echo "Đang trong chế độ khóa cai nghiện! Không thể gỡ lúc này."
    echo "Thời gian còn lại: ${D} ngày ${H} giờ ${M} phút (hết hạn: $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S'))."
    exit 1
  fi
fi

TARGETS=(
  "${LOCK_FILE}"
  "/etc/sudoers.d/99-nsfw-lock"
  "/etc/nftables.conf"
  "/etc/NetworkManager/conf.d/00-use-dnsmasq.conf"
  "/etc/NetworkManager/conf.d/15-family-dns.conf"
  "/etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf"
  "/etc/chromium/policies/managed/performance.json"
  "/etc/chromium/policies/managed/privacy-nsfw.json"
  "/etc/firefox/policies/policies.json"
  "/usr/share/chromium/extensions/nsfw-search-guard/manifest.json"
  "/usr/share/chromium/extensions/nsfw-search-guard/bg.js"
  "/usr/share/chromium/extensions/nsfw-search-guard/rules.json"
)
for f in "${TARGETS[@]}"; do
  [ -f "${f}" ] && chattr -i "${f}" 2>/dev/null || true
done
rm -f "${LOCK_FILE}" /etc/sudoers.d/99-nsfw-lock

echo "[1/4] Gỡ cấu hình chặn DNS 18+..."
rm -f /etc/NetworkManager/conf.d/15-family-dns.conf \
      /etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf \
      /etc/NetworkManager/dnsmasq.d/99-hagezi-nsfw.conf \
      /etc/NetworkManager/dnsmasq.d/99-nsfw-multi.conf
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
rm -f /etc/chromium/policies/managed/privacy-nsfw.json \
      /etc/opt/chrome/policies/managed/privacy-nsfw.json \
      /etc/brave/policies/managed/privacy-nsfw.json
rm -rf /usr/share/chromium/extensions/nsfw-search-guard

echo "[4/4] Gỡ hoàn tất. Khởi động lại trình duyệt để áp dụng."
