#!/usr/bin/env bash
# Go cai dat hoan toan. Trong thoi gian khoa cai nghien, phai co ma khoi phuc.
#   sudo ./uninstall.sh
#   sudo ./uninstall.sh --token <ma_khoi_phuc>
set -euo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
GUARD_STATE="/var/lib/.nsfw-guard"
SEAL_TAR="${GUARD_STATE}/sealed.tar.gz"
PINNED_LIST="${GUARD_STATE}/pinned.list"
DIR_LIST="${GUARD_STATE}/immutable.dirs"
LOCK_MIRROR="/etc/nsfw-blocker.lock"
LOCK_REPLICA="${GUARD_STATE}/lock.replica"
LOCK_SIG="${GUARD_STATE}/lock.sig"
UNIT_DIR="/etc/systemd/system"
CRON_FILE="/etc/cron.d/nsfw-guard"

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với sudo: sudo ./uninstall.sh"
  exit 1
fi

TOKEN=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --token) shift; TOKEN="${1:-}" ;;
    --force) FORCE=1 ;;
    *) echo "Tham so khong hop le: $1"; exit 1 ;;
  esac
  shift
done
FORCE="${FORCE:-0}"

meta_get() {
  local f="$1" k="$2"
  [ -r "${f}" ] || return 1
  awk -F= -v key="$k" '$1==key { sub(/^[^=]*=/, ""); print; exit }' "${f}" 2>/dev/null
}

now_net() {
  local hdr up
  hdr="$(curl -fsSI -m 5 https://cloudflare.com 2>/dev/null |
    awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)"
  if [ -n "${hdr}" ]; then
    up="$(date -d "${hdr}" +%s 2>/dev/null || true)"
    [ -n "${up}" ] && [ "${up}" -gt 1600000000 ] && { printf '%s' "${up}"; return 0; }
  fi
  date +%s
}

# -- cong khoa cai nghien ---------------------------------------------------
LOCK_SRC=""
[ -r "${LOCK_REPLICA}" ] && LOCK_SRC="${LOCK_REPLICA}"
[ -z "${LOCK_SRC}" ] && [ -r "${LOCK_MIRROR}" ] && LOCK_SRC="${LOCK_MIRROR}"

if [ -n "${LOCK_SRC}" ] && [ "${FORCE}" -ne 1 ]; then
  NOW_EPOCH="$(now_net)"
  UNLOCK_EPOCH="$(meta_get "${LOCK_SRC}" UNLOCK_EPOCH || echo 0)"
  [ -n "${UNLOCK_EPOCH}" ] || UNLOCK_EPOCH=0
  SEEN="$(meta_get "${LOCK_SRC}" MAX_SEEN_EPOCH || echo 0)"; [ -n "${SEEN}" ] || SEEN=0
  [ "${NOW_EPOCH}" -lt "${SEEN}" ] && NOW_EPOCH="${SEEN}"

  if [ "${NOW_EPOCH}" -lt "${UNLOCK_EPOCH}" ]; then
    STORED="$(meta_get "${LOCK_SRC}" TOKEN_SHA256 || true)"
    ALLOW=0
    if [ -n "${TOKEN}" ] && [ -n "${STORED}" ]; then
      GOT="$(printf '%s' "${TOKEN}" | sha256sum | awk '{print $1}')"
      [ "${GOT}" = "${STORED}" ] && ALLOW=1
    fi
    if [ "${ALLOW}" -ne 1 ]; then
      REM=$((UNLOCK_EPOCH - NOW_EPOCH))
      echo "Đang trong chế độ khóa cai nghiện — chưa gỡ được."
      echo "Thời gian còn lại: $((REM / 86400)) ngày $(((REM % 86400) / 3600)) giờ $(((REM % 3600) / 60)) phút."
      echo "Hết hạn lúc: $(date -d "@${UNLOCK_EPOCH}" '+%Y-%m-%d %H:%M:%S')"
      echo
      echo "Nếu có mã khôi phục: sudo ./uninstall.sh --token <ma>"
      exit 1
    fi
    echo "Mã khôi phục hợp lệ — tiếp tục gỡ."
  fi
fi

# -- 0. go lop bao ve -------------------------------------------------------
echo "[0/5] Gỡ lớp bảo vệ (nsfw-guard)..."
systemctl disable --now nsfw-guard.timer nsfw-guard.service >/dev/null 2>&1 || true
systemctl stop nsfw-guard-heal.service >/dev/null 2>&1 || true

# mo khoa bat bien truoc khi go, va go moc APT
[ -x "${GUARD_HOME}/attrs" ] && "${GUARD_HOME}/attrs" unlock >/dev/null 2>&1 || true
rm -f /etc/apt/apt.conf.d/99-nsfw-guard-immutable
rm -f /run/nsfw-guard.attrs.hold

if [ -r "${PINNED_LIST}" ]; then
  while IFS= read -r p; do
    [ -n "${p}" ] && chattr -i "${p}" 2>/dev/null || true
  done <"${PINNED_LIST}"
fi
if [ -r "${DIR_LIST}" ]; then
  while IFS= read -r p; do
    [ -n "${p}" ] && chattr -i "${p}" 2>/dev/null || true
  done <"${DIR_LIST}"
fi
for p in "${SEAL_TAR}" "${CRON_FILE}" "${LOCK_MIRROR}" "${LOCK_REPLICA}" "${LOCK_SIG}" \
  "${GUARD_STATE}/.key" "${GUARD_HOME}/.key" "${GUARD_STATE}/sealed.sha256" \
  /usr/share/chromium/extensions/nsfw-search-guard; do
  [ -e "${p}" ] && chattr -i "${p}" 2>/dev/null || true
done

rm -f "${UNIT_DIR}/nsfw-guard.service" "${UNIT_DIR}/nsfw-guard.timer" "${UNIT_DIR}/nsfw-guard-heal.service"
rm -f "${CRON_FILE}"
systemctl daemon-reload >/dev/null 2>&1 || true

# -- cac tep cau hinh da niem phong: bo bat bien truoc khi xoa --------------
TARGETS=(
  "${LOCK_MIRROR}"
  "/etc/sudoers.d/99-nsfw-lock"
  "/etc/nftables.conf"
  "/etc/NetworkManager/conf.d/00-use-dnsmasq.conf"
  "/etc/NetworkManager/conf.d/15-family-dns.conf"
  "/etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf"
  "/etc/NetworkManager/dnsmasq.d/99-nsfw-multi.conf"
  "/etc/NetworkManager/dnsmasq.d/99-hagezi-adblock.conf"
  "/etc/chromium/policies/managed/privacy-nsfw.json"
  "/etc/opt/chrome/policies/managed/privacy-nsfw.json"
  "/etc/brave/policies/managed/privacy-nsfw.json"
  "/etc/firefox/policies/policies.json"
  "/etc/firefox-esr/policies/policies.json"
  "/usr/share/chromium/extensions/nsfw-search-guard/manifest.json"
  "/usr/share/chromium/extensions/nsfw-search-guard/bg.js"
  "/usr/share/chromium/extensions/nsfw-search-guard/rules.json"
  "/usr/local/sbin/nsfw-recovery"
  "/usr/local/sbin/update-adblock-dns"
)
for f in "${TARGETS[@]}"; do
  [ -e "${f}" ] && chattr -i "${f}" 2>/dev/null || true
done

rm -rf "${GUARD_HOME}" "${GUARD_STATE}"
rm -f "${LOCK_MIRROR}" /etc/sudoers.d/99-nsfw-lock
echo "  Đã gỡ lớp bảo vệ."

echo "[1/5] Gỡ cấu hình chặn DNS 18+..."
rm -f /etc/NetworkManager/conf.d/15-family-dns.conf \
      /etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf \
      /etc/NetworkManager/dnsmasq.d/99-hagezi-nsfw.conf \
      /etc/NetworkManager/dnsmasq.d/99-nsfw-multi.conf \
      /etc/NetworkManager/dnsmasq.d/99-hagezi-adblock.conf
systemctl reload-or-restart NetworkManager || true

echo "[2/5] Khôi phục nftables..."
if [ -f /etc/nftables.conf.bak ]; then
  mv /etc/nftables.conf.bak /etc/nftables.conf
  /usr/sbin/nft -f /etc/nftables.conf || true
else
  /usr/sbin/nft flush ruleset || true
  systemctl disable --now nftables || true
fi

echo "[3/5] Gỡ policy & extension Chromium..."
rm -f /etc/chromium/policies/managed/privacy-nsfw.json \
      /etc/opt/chrome/policies/managed/privacy-nsfw.json \
      /etc/brave/policies/managed/privacy-nsfw.json
rm -rf /usr/share/chromium/extensions/nsfw-search-guard

echo "[4/5] Gỡ policy Firefox & khôi phục systemd-resolved..."
rm -f /etc/firefox/policies/policies.json /etc/firefox-esr/policies/policies.json

# Nếu lúc cài đã tắt DNSStubListener thì phải bật lại, không thì máy có thể
# mất DNS sau khi gỡ (resolv.conf vẫn trỏ 127.0.0.53 mà stub đã tắt).
if [ -f /etc/systemd/resolved.conf.d/99-nsfw-dnsmasq.conf ]; then
  rm -f /etc/systemd/resolved.conf.d/99-nsfw-dnsmasq.conf
  if systemctl is-enabled --quiet systemd-resolved 2>/dev/null; then
    systemctl restart systemd-resolved || true
    echo "  Đã bật lại DNSStubListener của systemd-resolved."
  fi
fi

echo "[5/5] Gỡ hoàn tất. Khởi động lại trình duyệt để áp dụng."
