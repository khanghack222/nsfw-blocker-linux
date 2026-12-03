#!/usr/bin/env bash
set -euo pipefail

REPO_URL="https://github.com/khanghack222/nsfw-blocker-linux"

if [ "${EUID}" -ne 0 ]; then
  echo "Vui lòng chạy với quyền root: sudo bash install.sh"
  exit 1
fi

TMP_CLONE=""
cleanup() {
  if [ -n "${TMP_CLONE}" ] && [ -d "${TMP_CLONE}" ]; then
    rm -rf "${TMP_CLONE}"
  fi
}
trap cleanup EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"
if [ -d "${SCRIPT_DIR}/configs" ] && [ -d "${SCRIPT_DIR}/chromium-extension" ]; then
  REPO_DIR="${SCRIPT_DIR}"
else
  echo "[0/6] Đang tải bộ cài từ GitHub..."
  TMP_CLONE="$(mktemp -d /tmp/nsfw-blocker.XXXXXX)"
  curl -fsSL -m 30 "${REPO_URL}/archive/refs/heads/main.tar.gz" | tar -xz -C "${TMP_CLONE}" --strip-components=1
  REPO_DIR="${TMP_CLONE}"
fi

echo "[1/7] Kiểm tra và cài gói phụ thuộc (dnsmasq, nftables, curl, dig)..."
install_deps() {
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq dnsmasq-base nftables curl dnsutils ca-certificates >/dev/null
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q dnsmasq nftables curl bind-utils ca-certificates
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm --needed dnsmasq nftables curl bind ca-certificates
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install -y dnsmasq nftables curl bind-utils ca-certificates
  else
    echo "Cảnh báo: không nhận diện được trình quản lý gói. Hãy đảm bảo đã cài dnsmasq, nftables, curl, dig."
  fi
}
install_deps

echo "[2/7] Xử lý xung đột systemd-resolved (nếu có) & cấu hình NetworkManager + dnsmasq..."
RESOLVED_DROPIN="/etc/systemd/resolved.conf.d/99-nsfw-dnsmasq.conf"
RESOLVED_TOUCHED=0
if systemctl is-active --quiet systemd-resolved 2>/dev/null; then
  install -d -m 755 /etc/systemd/resolved.conf.d
  printf "[Resolve]\nDNSStubListener=no\n" >"${RESOLVED_DROPIN}"
  RESOLVED_TOUCHED=1
  systemctl restart systemd-resolved || true
fi

install -d -m 755 /etc/NetworkManager/conf.d /etc/NetworkManager/dnsmasq.d
install -m 644 "${REPO_DIR}/configs/networkmanager/00-use-dnsmasq.conf" /etc/NetworkManager/conf.d/00-use-dnsmasq.conf
install -m 644 "${REPO_DIR}/configs/networkmanager/15-family-dns.conf" /etc/NetworkManager/conf.d/15-family-dns.conf
echo "cache-size=4096" >/etc/NetworkManager/dnsmasq.d/00-cache.conf
chmod 644 /etc/NetworkManager/dnsmasq.d/00-cache.conf

echo "[3/7] Cài đặt danh sách chặn DNS (HaGeZi + tên miền Việt Nam) & timer tự cập nhật..."
install -m 755 "${REPO_DIR}/configs/update-adblock-dns" /usr/local/sbin/update-adblock-dns
install -m 644 "${REPO_DIR}/configs/systemd/adblock-dns-update.service" /etc/systemd/system/adblock-dns-update.service
install -m 644 "${REPO_DIR}/configs/systemd/adblock-dns-update.timer" /etc/systemd/system/adblock-dns-update.timer
systemctl daemon-reload
systemctl enable --now adblock-dns-update.timer
/usr/local/sbin/update-adblock-dns

echo "[4/7] Cài đặt tường lửa nftables chống vượt rào DNS/DoT..."
if [ -f /etc/nftables.conf ] && [ ! -f /etc/nftables.conf.bak ]; then
  cp /etc/nftables.conf /etc/nftables.conf.bak
fi
install -m 644 "${REPO_DIR}/configs/nftables.conf" /etc/nftables.conf
NFT_BIN="$(command -v nft || echo /usr/sbin/nft)"
"${NFT_BIN}" -c -f /etc/nftables.conf
systemctl enable --now nftables

echo "[5/7] Cài đặt policy Chromium / Chrome / Brave & extension NSFW Search Guard..."
for pol_dir in /etc/chromium/policies/managed /etc/opt/chrome/policies/managed /etc/brave/policies/managed; do
  install -d -m 755 "${pol_dir}"
  install -m 644 "${REPO_DIR}/configs/chromium/privacy-nsfw.json" "${pol_dir}/privacy-nsfw.json"
done

install -d -m 755 /usr/share/chromium/extensions/nsfw-search-guard
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/manifest.json" /usr/share/chromium/extensions/nsfw-search-guard/manifest.json
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/bg.js" /usr/share/chromium/extensions/nsfw-search-guard/bg.js
install -m 644 "${REPO_DIR}/chromium-extension/nsfw-search-guard/rules.json" /usr/share/chromium/extensions/nsfw-search-guard/rules.json

echo "[6/7] Cài đặt policy Firefox / Firefox ESR (nếu có)..."
for ff_dir in /etc/firefox/policies /etc/firefox-esr/policies; do
  if [ -d "$(dirname "${ff_dir}")" ] || command -v firefox >/dev/null 2>&1 || command -v firefox-esr >/dev/null 2>&1; then
    install -d -m 755 "${ff_dir}"
    install -m 644 "${REPO_DIR}/configs/firefox/policies.json" "${ff_dir}/policies.json"
  fi
done

echo "[7/7] Cài lớp bảo vệ chống xóa/sửa cấu hình (nsfw-guard)..."
if [ -x "${REPO_DIR}/harden.sh" ]; then
  bash "${REPO_DIR}/harden.sh" || echo "Cảnh báo: cài lớp bảo vệ thất bại, các lớp chặn vẫn hoạt động bình thường."
else
  echo "Cảnh báo: không tìm thấy harden.sh, bỏ qua lớp bảo vệ."
fi

# --- Kiểm tra resolver còn sống, nếu không thì trả systemd-resolved về như cũ ---
dns_alive() {
  local st
  st=$(dig +time=2 +tries=1 pornhub.com @127.0.0.1 2>/dev/null |
    awk '/status:/{print $6}' | tr -d ',' || true)
  [ -n "${st}" ] && [ "${st}" != "SERVFAIL" ] && [ "${st}" != "TIMEOUT" ]
}

if ! dns_alive; then
  echo
  echo "CẢNH BÁO: dnsmasq cục bộ không trả lời trên 127.0.0.1 — đang tự khôi phục DNS."
  if [ "${RESOLVED_TOUCHED:-0}" -eq 1 ]; then
    rm -f "${RESOLVED_DROPIN}"
    systemctl restart systemd-resolved || true
    echo "  -> đã bật lại DNSStubListener, máy không mất mạng."
  fi
  systemctl reload-or-restart NetworkManager || true
  sleep 2
  if dns_alive; then
    echo "  -> DNS đã hồi phục, nhưng lớp chặn cục bộ có thể chưa hoạt động. Chạy lại ./status.sh để kiểm tra."
  else
    echo "  -> vẫn chưa có DNS. Kiểm tra: systemctl status NetworkManager dnsmasq; journalctl -u NetworkManager -n 50"
  fi
fi

echo "Hoàn tất! Khởi động lại trình duyệt để áp dụng policy & extension mới."
