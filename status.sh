#!/usr/bin/env bash
set -euo pipefail

echo "=== 0. Trạng thái khóa cai nghiện ==="
if [ -f /etc/nsfw-blocker.lock ]; then
  # shellcheck disable=SC1091
  source /etc/nsfw-blocker.lock
  NOW_EPOCH=$(date +%s)
  if [ "${NOW_EPOCH}" -lt "${UNLOCK_EPOCH:-0}" ]; then
    REM=$((UNLOCK_EPOCH - NOW_EPOCH))
    echo "  Đang khóa: còn $((REM / 86400)) ngày $(((REM % 86400) / 3600)) giờ (hết hạn $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S'))"
  else
    echo "  Đã hết hạn khóa (có thể gỡ nếu muốn)."
  fi
else
  echo "  Chưa bật khóa hẹn giờ (chạy: sudo ./lock.sh 30)"
fi

echo "=== 1. Dịch vụ hệ thống ==="
for svc in NetworkManager nftables adblock-dns-update.timer; do
  printf "  %-28s %s\n" "${svc}:" "$(systemctl is-active "${svc}" 2>/dev/null || true)"
done

echo "=== 2. Kiểm tra DNS 18+ & SafeSearch (@127.0.0.1) ==="
for d in pornhub.com xvideos.com vlxx.dev test.porn dns.google www.google.com youtube.com; do
  st=$(dig +time=2 +tries=1 "${d}" @127.0.0.1 | awk '/status:/{print $6}' | tr -d ',' || true)
  ans=$(dig +short +time=2 +tries=1 "${d}" @127.0.0.1 | tr '\n' ' ' || true)
  printf "  %-20s -> %-10s %s\n" "${d}" "${st:-ERR}" "${ans}"
done

echo "=== 3. Kiểm tra chống vượt rào DNS trực tiếp (@8.8.8.8) ==="
dig +time=1 +tries=1 google.com @8.8.8.8 2>&1 | grep -E "communications error|connection refused|timed out|status:" || true

echo "=== 4. Kiểm tra policy JSON & extension ==="
python3 -c '
import json
for p in [
    "/etc/chromium/policies/managed/privacy-nsfw.json",
    "/etc/firefox/policies/policies.json",
    "/usr/share/chromium/extensions/nsfw-search-guard/manifest.json",
    "/usr/share/chromium/extensions/nsfw-search-guard/rules.json",
]:
    with open(p) as f:
        json.load(f)
    print("  OK:", p)
'
