#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với quyền root: sudo ./lock.sh <số_ngày> [--strict]"
  exit 1
fi

DAYS="${1:-}"
STRICT="${2:-}"
if ! [[ "${DAYS}" =~ ^[0-9]+$ ]] || [ "${DAYS}" -lt 1 ] || [ "${DAYS}" -gt 365 ]; then
  echo "Cách dùng: sudo ./lock.sh <số_ngày> [--strict] (từ 1 đến 365)"
  exit 1
fi

get_net_epoch() {
  local hdr
  hdr=$(curl -fsSI -m 5 https://cloudflare.com 2>/dev/null | awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)
  if [ -n "${hdr}" ]; then
    date -d "${hdr}" +%s 2>/dev/null && return 0
  fi
  date +%s
}

NOW_EPOCH="$(get_net_epoch)"
UNLOCK_EPOCH=$((NOW_EPOCH + DAYS * 86400))
LOCK_FILE="/etc/nsfw-blocker.lock"

if [ -f "${LOCK_FILE}" ]; then
  chattr -i "${LOCK_FILE}" 2>/dev/null || true
fi

cat >"${LOCK_FILE}" <<EOF
LOCKED_AT=${NOW_EPOCH}
UNLOCK_EPOCH=${UNLOCK_EPOCH}
DAYS=${DAYS}
EOF
chmod 644 "${LOCK_FILE}"

TARGETS=(
  "${LOCK_FILE}"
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
  [ -f "${f}" ] && chattr +i "${f}" 2>/dev/null || true
done

if [ "${STRICT}" = "--strict" ]; then
  TARGET_USER="${SUDO_USER:-}"
  if [ -n "${TARGET_USER}" ] && [ "${TARGET_USER}" != "root" ] && command -v visudo >/dev/null 2>&1; then
    TMP_SUDO="$(mktemp /tmp/nsfw-sudo.XXXXXX)"
    cat >"${TMP_SUDO}" <<SUDO
# Chặn ${TARGET_USER} dùng sudo mở shell hoặc phá khóa trong thời gian cai nghiện
${TARGET_USER} ALL=(ALL) ALL, !/usr/bin/chattr, !/bin/chattr, !/usr/sbin/nft, !/sbin/nft, !/bin/bash, !/usr/bin/bash, !/bin/sh, !/usr/bin/sh, !/bin/su, !/usr/bin/su, !/usr/sbin/visudo
SUDO
    if visudo -c -f "${TMP_SUDO}" >/dev/null 2>&1; then
      mv "${TMP_SUDO}" /etc/sudoers.d/99-nsfw-lock
      chmod 440 /etc/sudoers.d/99-nsfw-lock
      chattr +i /etc/sudoers.d/99-nsfw-lock 2>/dev/null || true
      echo "Đã bật chế độ --strict (chặn sudo chattr/nft/shell cho ${TARGET_USER})."
    else
      rm -f "${TMP_SUDO}"
      echo "Cảnh báo: không tạo được rule sudoers --strict."
    fi
  fi
fi

echo "Đã khóa cứng chặn 18+ trong ${DAYS} ngày (mở khóa lúc: $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S'))."
