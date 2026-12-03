#!/usr/bin/env bash
set -uo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
GUARD_STATE="/var/lib/.nsfw-guard"
LOCK_REPLICA="${GUARD_STATE}/lock.replica"
LOCK_MIRROR="/etc/nsfw-blocker.lock"

meta_get() {
  local f="$1" k="$2"
  [ -r "${f}" ] || return 1
  awk -F= -v key="$k" '$1==key { sub(/^[^=]*=/, ""); print; exit }' "${f}" 2>/dev/null
}

now_net() {
  local hdr up
  hdr="$(curl -fsSI -m 4 https://cloudflare.com 2>/dev/null |
    awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)"
  if [ -n "${hdr}" ]; then
    up="$(date -d "${hdr}" +%s 2>/dev/null || true)"
    [ -n "${up}" ] && [ "${up}" -gt 1600000000 ] && { printf '%s' "${up}"; return 0; }
  fi
  date +%s
}

echo "=== 0. Trạng thái khóa cai nghiện ==="
LOCK_SRC=""
[ -r "${LOCK_REPLICA}" ] && LOCK_SRC="${LOCK_REPLICA}"
[ -z "${LOCK_SRC}" ] && [ -r "${LOCK_MIRROR}" ] && LOCK_SRC="${LOCK_MIRROR}"

if [ -n "${LOCK_SRC}" ]; then
  NOW_EPOCH="$(now_net)"
  UNLOCK_EPOCH="$(meta_get "${LOCK_SRC}" UNLOCK_EPOCH || echo 0)"; [ -n "${UNLOCK_EPOCH}" ] || UNLOCK_EPOCH=0
  SEEN="$(meta_get "${LOCK_SRC}" MAX_SEEN_EPOCH || echo 0)"; [ -n "${SEEN}" ] || SEEN=0
  [ "${NOW_EPOCH}" -lt "${SEEN}" ] && NOW_EPOCH="${SEEN}"
  PEN="$(meta_get "${LOCK_SRC}" PENALTY_SECONDS || echo 0)"; [ -n "${PEN}" ] || PEN=0
  VIOL="$(meta_get "${LOCK_SRC}" VIOLATIONS || echo 0)"; [ -n "${VIOL}" ] || VIOL=0

  if [ "${NOW_EPOCH}" -lt "${UNLOCK_EPOCH}" ]; then
    REM=$((UNLOCK_EPOCH - NOW_EPOCH))
    echo "  Đang khóa: còn $((REM / 86400)) ngày $(((REM % 86400) / 3600)) giờ (hết hạn $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S'))"
  else
    echo "  Đã hết hạn khóa (có thể gỡ nếu muốn)."
  fi
  echo "  Phạt thêm: $((PEN / 86400)) ngày — $((VIOL)) lần phá hoại bị phát hiện"
else
  echo "  Chưa bật khóa hẹn giờ (chạy: sudo ./lock.sh 30)"
fi

echo "=== 0b. Lớp bảo vệ (nsfw-guard) ==="
printf "  %-28s %s\n" "nsfw-guard.service:" "$(systemctl is-active nsfw-guard.service 2>/dev/null || true)"
printf "  %-28s %s\n" "nsfw-guard.timer:" "$(systemctl is-active nsfw-guard.timer 2>/dev/null || true)"
printf "  %-28s %s\n" "file niêm phong:" "$( [ -r "${GUARD_STATE}/pinned.list" ] && grep -c . "${GUARD_STATE}/pinned.list" 2>/dev/null || echo 0)"
printf "  %-28s %s\n" "chattr +i:" "$( [ -f "${GUARD_STATE}/immutable.on" ] && echo bật || echo tắt)"
printf "  %-28s %s\n" "cron dự phòng:" "$( [ -f /etc/cron.d/nsfw-guard ] && echo có || echo thiếu)"
if [ -r "${GUARD_STATE}/state.log" ]; then
  last="$(tail -n 1 "${GUARD_STATE}/state.log" 2>/dev/null || true)"
  [ -n "${last}" ] && printf "  %-28s %s\n" "sự kiện cuối:" "${last}"
fi

echo "=== 1. Dịch vụ hệ thống ==="
for svc in NetworkManager nftables adblock-dns-update.timer nsfw-guard.service nsfw-guard.timer; do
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
    try:
        with open(p) as f:
            json.load(f)
        print("  OK:", p)
    except FileNotFoundError:
        print("  --:", p, "(không tồn tại)")
    except Exception as e:
        print("  XX:", p, e)
'
