#!/usr/bin/env bash
# Bat che do cai nghien: khoa cung cau hinh chan 18+ trong N ngay.
#   sudo ./lock.sh <so_ngay> [--strict]
#
# Trang thai khoa duoc ky HMAC (khong sua tay duoc), moc thoi gian chi tien
# khong lui (lui dong ho de lach = bi phat), va luon co ma khoi phuc.
set -euo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
GUARD_STATE="/var/lib/.nsfw-guard"
LOCK_MIRROR="/etc/nsfw-blocker.lock"
LOCK_REPLICA="${GUARD_STATE}/lock.replica"
LOCK_SIG="${GUARD_STATE}/lock.sig"
LOCK_REPLICA_FALLBACK="${GUARD_HOME}/lock.replica"
SIG_FALLBACK="${GUARD_HOME}/lock.sig"
KEY_FILE="${GUARD_STATE}/.key"
KEY_MIRROR="${GUARD_HOME}/.key"

PENALTY_STEP=86400
PENALTY_MAX=604800
HARD_CAP=31536000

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

install -d -m 700 "${GUARD_HOME}" "${GUARD_STATE}"

# -- gio mang (khong tin dong ho cuc bo neu may bi chinh) -------------------
get_net_epoch() {
  local hdr up
  for url in "https://cloudflare.com" "https://www.google.com" "https://one.one.one.one"; do
    hdr="$(curl -fsSI -m 5 "${url}" 2>/dev/null |
      awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)"
    [ -n "${hdr}" ] || continue
    up="$(date -d "${hdr}" +%s 2>/dev/null || true)"
    if [ -n "${up}" ] && [ "${up}" -gt 1600000000 ]; then
      printf '%s' "${up}"
      return 0
    fi
  done
  date +%s
}

# -- khoa ky ----------------------------------------------------------------
if [ ! -s "${KEY_FILE}" ] && [ -s "${KEY_MIRROR}" ]; then
  cp -f "${KEY_MIRROR}" "${KEY_FILE}"
fi
if [ ! -s "${KEY_FILE}" ]; then
  umask_old="$(umask)"; umask 077
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32 >"${KEY_FILE}"
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' >"${KEY_FILE}"
  fi
  umask "${umask_old}"
fi
chmod 400 "${KEY_FILE}"
cp -f "${KEY_FILE}" "${KEY_MIRROR}"
chmod 400 "${KEY_MIRROR}"

sign_file() {
  local key
  key="$(cat "${KEY_FILE}")"
  if command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 -hmac "${key}" -binary "$1" 2>/dev/null | base64 | tr -d '\n'
  else
    { printf '%s' "${key}"; cat "$1"; } | sha256sum | awk '{print $1}'
  fi
}

# -- ma khoi phuc -----------------------------------------------------------
if command -v openssl >/dev/null 2>&1; then
  TOKEN="$(openssl rand -hex 8)"
else
  TOKEN="$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
fi
TOKEN_HASH="$(printf '%s' "${TOKEN}" | sha256sum | awk '{print $1}')"

NOW_EPOCH="$(get_net_epoch)"
UNLOCK_EPOCH=$((NOW_EPOCH + DAYS * 86400))
CAP_EPOCH=$((NOW_EPOCH + HARD_CAP))
[ "${UNLOCK_EPOCH}" -gt "${CAP_EPOCH}" ] && UNLOCK_EPOCH="${CAP_EPOCH}"

# -- ghi trang thai da ky ---------------------------------------------------
chattr -i "${LOCK_MIRROR}" "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true

cat >"${LOCK_REPLICA}" <<EOF
VERSION=2
LOCKED_AT=${NOW_EPOCH}
DAYS=${DAYS}
PENALTY_SECONDS=0
VIOLATIONS=0
MAX_SEEN_EPOCH=${NOW_EPOCH}
UNLOCK_EPOCH=${UNLOCK_EPOCH}
TOKEN_SHA256=${TOKEN_HASH}
EOF
chmod 600 "${LOCK_REPLICA}"

sign_file "${LOCK_REPLICA}" >"${LOCK_SIG}"
chmod 600 "${LOCK_SIG}"
cp -f "${LOCK_REPLICA}" "${LOCK_REPLICA_FALLBACK}"
cp -f "${LOCK_SIG}" "${SIG_FALLBACK}"
chmod 600 "${LOCK_REPLICA_FALLBACK}" "${SIG_FALLBACK}"

cp -f "${LOCK_REPLICA}" "${LOCK_MIRROR}"
chmod 644 "${LOCK_MIRROR}"

# -- --strict: chan sudo mo shell / pha khoa --------------------------------
if [ "${STRICT}" = "--strict" ]; then
  TARGET_USER="${SUDO_USER:-}"
  if [ -n "${TARGET_USER}" ] && [ "${TARGET_USER}" != "root" ] && command -v visudo >/dev/null 2>&1; then
    TMP_SUDO="$(mktemp /tmp/nsfw-sudo.XXXXXX)"
    cat >"${TMP_SUDO}" <<SUDO
# Chặn ${TARGET_USER} dùng sudo mở shell hoặc phá khóa trong thời gian cai nghiện
${TARGET_USER} ALL=(ALL) ALL, !/usr/bin/chattr, !/bin/chattr, !/usr/sbin/nft, !/sbin/nft, !/bin/bash, !/usr/bin/bash, !/bin/sh, !/usr/bin/sh, !/bin/su, !/usr/bin/su, !/usr/sbin/visudo, !/usr/bin/systemctl, !/bin/systemctl
SUDO
    if visudo -c -f "${TMP_SUDO}" >/dev/null 2>&1; then
      chattr -i /etc/sudoers.d/99-nsfw-lock 2>/dev/null || true
      mv "${TMP_SUDO}" /etc/sudoers.d/99-nsfw-lock
      chmod 440 /etc/sudoers.d/99-nsfw-lock
      chattr +i /etc/sudoers.d/99-nsfw-lock 2>/dev/null || true
      echo "Đã bật chế độ --strict (chặn sudo chattr/nft/systemctl/shell cho ${TARGET_USER})."
    else
      rm -f "${TMP_SUDO}"
      echo "Cảnh báo: không tạo được rule sudoers --strict, bỏ qua."
    fi
  fi
fi

# -- dong dau + khoi dong guard --------------------------------------------
if [ -f "${GUARD_STATE}/immutable.on" ]; then
  chattr +i "${LOCK_MIRROR}" "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
fi

if [ -x "${GUARD_HOME}/heal.sh" ]; then
  "${GUARD_HOME}/heal.sh" --quiet || true
fi
systemctl is-active --quiet nsfw-guard.service 2>/dev/null ||
  systemctl start nsfw-guard.service >/dev/null 2>&1 || true

echo
echo "Đã khóa cứng chặn 18+ trong ${DAYS} ngày."
echo "  Mở khóa lúc: $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S')"
echo "  Mã khôi phục: ${TOKEN}"
echo
echo "Lưu mã này ở chỗ khác (giấy, trình quản lý mật khẩu)."
echo "Không bao giờ khóa vĩnh viễn: phạt tối đa 7 ngày, trần cứng 365 ngày, và còn mã khôi phục ở trên."
echo "Xem thời gian còn lại: sudo nsfw-recovery --status"
