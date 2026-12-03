#!/usr/bin/env bash
# Cai dat lop bao ve (nsfw-guard): chong xoa, chong sua cau hinh chan 18+.
# Chay sau install.sh, truoc hoac sau lock.sh deu duoc.
#   sudo ./harden.sh
#   sudo ./harden.sh --status
set -euo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
GUARD_STATE="/var/lib/.nsfw-guard"
SEAL_TAR="${GUARD_STATE}/sealed.tar.gz"
SEAL_SUM="${GUARD_STATE}/sealed.sha256"
PINNED_LIST="${GUARD_STATE}/pinned.list"
MANAGED_LIST="${GUARD_STATE}/managed.list"
DIR_LIST="${GUARD_STATE}/immutable.dirs"
STAMP_DIR="${GUARD_STATE}/stamps"
KEY_FILE="${GUARD_STATE}/.key"
KEY_MIRROR="${GUARD_HOME}/.key"
UNIT_DIR="/etc/systemd/system"
CRON_FILE="/etc/cron.d/nsfw-guard"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
SRC_GUARD="${SCRIPT_DIR}/configs/guard"

C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_END=$'\033[0m'
ok()   { printf '  %sOK%s   %s\n' "${C_OK}" "${C_END}" "$*"; }
warn() { printf '  %s!!%s   %s\n' "${C_WARN}" "${C_END}" "$*"; }
err()  { printf '  %sXX%s   %s\n' "${C_ERR}" "${C_END}" "$*"; }

if [ "${EUID}" -ne 0 ]; then
  echo "Vui long chay voi quyen root: sudo ./harden.sh"
  exit 1
fi

if [ "${1:-}" = "--status" ]; then
  echo "=== Trang thai nsfw-guard ==="
  printf '  %-28s %s\n' "service:" "$(systemctl is-active nsfw-guard.service 2>/dev/null || true)"
  printf '  %-28s %s\n' "timer:" "$(systemctl is-active nsfw-guard.timer 2>/dev/null || true)"
  printf '  %-28s %s\n' "cron anchor:" "$([ -f "${CRON_FILE}" ] && echo co || echo thieu)"
  printf '  %-28s %s\n' "ban niem phong:" "$([ -r "${SEAL_TAR}" ] && echo co || echo thieu)"
  printf '  %-28s %s\n' "so file niem phong:" "$( [ -r "${PINNED_LIST}" ] && grep -c . "${PINNED_LIST}" || echo 0)"
  printf '  %-28s %s\n' "bat bien (chattr):" "$([ -f "${GUARD_STATE}/immutable.on" ] && echo co || echo khong)"
  exit 0
fi

echo "[1/8] Kiem tra cong cu..."
for bin in tar sha256sum chattr lsattr flock systemctl; do
  if ! command -v "${bin}" >/dev/null 2>&1; then
    err "thieu ${bin} — cai them: sudo apt install e2fsprogs util-linux coreutils tar"
    exit 1
  fi
done
ok "du cong cu"

echo "[2/8] Tao thu muc an va cai engine..."
install -d -m 700 "${GUARD_HOME}"
install -d -m 700 "${GUARD_STATE}"
install -d -m 700 "${STAMP_DIR}"
install -d -m 755 "${GUARD_HOME}/units"

for f in heal.sh guard-daemon.sh attrs; do
  install -m 755 "${SRC_GUARD}/${f}" "${GUARD_HOME}/${f}"
done
install -m 755 "${SRC_GUARD}/nsfw-recovery" /usr/local/sbin/nsfw-recovery

for u in nsfw-guard.service nsfw-guard.timer nsfw-guard-heal.service; do
  install -m 644 "${SRC_GUARD}/units/${u}" "${GUARD_HOME}/units/${u}"
  install -m 644 "${SRC_GUARD}/units/${u}" "${UNIT_DIR}/${u}"
done
ok "engine + 3 unit"

echo "[3/8] Tao khoa ky trang thai..."
if [ ! -s "${KEY_FILE}" ]; then
  umask_old="$(umask)"
  umask 077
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
ok "khoa HMAC 256-bit (2 ban)"

echo "[4/8] Dong dau file cau hinh can bao ve..."
PINNED=()
add_pin() {
  [ -e "$1" ] && PINNED+=("$1")
  return 0
}

add_pin "/etc/nftables.conf"
add_pin "/etc/NetworkManager/conf.d/00-use-dnsmasq.conf"
add_pin "/etc/NetworkManager/conf.d/15-family-dns.conf"
# 98-nsfw-strict.conf va cac danh sach DNS sinh tu dong KHONG bam hash
# (vi timer cap nhat hang tuan ghi lai), chi kiem tra so dong toi thieu.
add_pin "/etc/chromium/policies/managed/privacy-nsfw.json"
add_pin "/etc/opt/chrome/policies/managed/privacy-nsfw.json"
add_pin "/etc/brave/policies/managed/privacy-nsfw.json"
add_pin "/etc/firefox/policies/policies.json"
add_pin "/etc/firefox-esr/policies/policies.json"
add_pin "/usr/share/chromium/extensions/nsfw-search-guard/manifest.json"
add_pin "/usr/share/chromium/extensions/nsfw-search-guard/bg.js"
add_pin "/usr/share/chromium/extensions/nsfw-search-guard/rules.json"
add_pin "/usr/local/sbin/update-adblock-dns"
add_pin "/usr/local/sbin/nsfw-recovery"
add_pin "${GUARD_HOME}/heal.sh"
add_pin "${GUARD_HOME}/guard-daemon.sh"
add_pin "${GUARD_HOME}/attrs"
add_pin "${UNIT_DIR}/nsfw-guard.service"
add_pin "${UNIT_DIR}/nsfw-guard.timer"
add_pin "${UNIT_DIR}/nsfw-guard-heal.service"

if [ "${#PINNED[@]}" -eq 0 ]; then
  err "khong tim thay file nao de bao ve — chay ./install.sh truoc"
  exit 1
fi

# bo bat bien truoc khi niêm phong
for p in "${PINNED[@]}"; do
  chattr -i "${p}" 2>/dev/null || true
done

printf '%s\n' "${PINNED[@]}" >"${PINNED_LIST}"
chmod 600 "${PINNED_LIST}"
ok "$(printf '%s\n' "${PINNED[@]}" | grep -c .) file duoc niem phong"

echo "[5/8] Tao ban sao niem phong + bang bam sha256..."
REL=()
for p in "${PINNED[@]}"; do REL+=("${p#/}"); done

tmp_tar="$(mktemp "${GUARD_STATE}/.seal.XXXXXX")"
tar -czpf "${tmp_tar}" -C / "${REL[@]}"
chattr -i "${SEAL_TAR}" 2>/dev/null || true
mv -f "${tmp_tar}" "${SEAL_TAR}"
chmod 600 "${SEAL_TAR}"

: >"${SEAL_SUM}"
rm -f "${STAMP_DIR}"/*.stamp 2>/dev/null || true
for p in "${PINNED[@]}"; do
  h="$(sha256sum "${p}" | awk '{print $1}')"
  printf '%s\n' "${p}" >>"${SEAL_SUM}"
  printf '%s  %s\n' "${h}" "${p}" >>"${SEAL_SUM}"
  printf '%s' "${h}" >"${STAMP_DIR}/$(printf '%s' "${p}" | tr '/' '_')"
done
chmod 600 "${SEAL_SUM}"
chmod 600 "${STAMP_DIR}"/* 2>/dev/null || true
ok "ban niem phong $(du -h "${SEAL_TAR}" | awk '{print $1}')"

echo "[6/8] Danh sach DNS sinh tu dong + thu muc bat bien..."
{
  printf '%s|%s\n' "/etc/NetworkManager/dnsmasq.d/98-nsfw-strict.conf" 100
  printf '%s|%s\n' "/etc/NetworkManager/dnsmasq.d/99-nsfw-multi.conf" 5000
  printf '%s|%s\n' "/etc/NetworkManager/dnsmasq.d/99-hagezi-adblock.conf" 1000
} >"${MANAGED_LIST}"
chmod 600 "${MANAGED_LIST}"

{
  printf '%s\n' "/usr/share/chromium/extensions/nsfw-search-guard"
} >"${DIR_LIST}"
chmod 600 "${DIR_LIST}"
ok "3 danh sach DNS + 1 thu muc khoa cung"

echo "[7/8] Bat bat bien (neu he thong tep ho tro)..."
immtest="${GUARD_STATE}/.immtest.$$"
: >"${immtest}"
if chattr +i "${immtest}" 2>/dev/null; then
  if lsattr "${immtest}" 2>/dev/null | grep -q 'i'; then
    : >"${GUARD_STATE}/immutable.on"
    ok "chattr +i hoat dong — file se khong the sua/xoa khi dang chay"
  else
    rm -f "${GUARD_STATE}/immutable.on"
    warn "chattr +i khong hieu luc tren he thong tep nay — van con lop phuc hoi"
  fi
  chattr -i "${immtest}" 2>/dev/null || true
else
  rm -f "${GUARD_STATE}/immutable.on"
  warn "khong dat duoc chattr +i — van con lop phuc hoi 5 giay"
fi
rm -f "${immtest}"

echo "[8/8] Bat service, timer, cron va chay tu kiem tra..."
# Moc APT: mo khoa bat bien truoc khi dpkg ghi file, khoa lai sau khi xong.
# Khong co moc nay, nang cap goi se that bai va co the lam vo dpkg.
if [ -d /etc/apt/apt.conf.d ]; then
  cat >/etc/apt/apt.conf.d/99-nsfw-guard-immutable <<'APTCONF'
// Mo chattr +i quanh thao tac goi de dpkg/apt khong bi vo.
DPkg::Pre-Invoke { "/usr/lib/.nsfw-guard/attrs unlock || true"; };
DPkg::Post-Invoke { "/usr/lib/.nsfw-guard/attrs lock || true"; };
APTCONF
  chmod 644 /etc/apt/apt.conf.d/99-nsfw-guard-immutable
  ok "moc APT: tu mo khoa bat bien khi nang cap goi"
fi

{
  printf '# neo du phong cho nsfw-guard\n'
  printf 'SHELL=/bin/bash\n'
  printf 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n'
  printf '*/2 * * * * root /usr/bin/systemctl is-active --quiet nsfw-guard.service || /usr/bin/systemctl restart nsfw-guard.service\n'
} >"${CRON_FILE}.tmp"
chattr -i "${CRON_FILE}" 2>/dev/null || true
mv -f "${CRON_FILE}.tmp" "${CRON_FILE}"
chmod 644 "${CRON_FILE}"

systemctl daemon-reload
systemctl enable --now nsfw-guard.service >/dev/null 2>&1 || true
systemctl enable --now nsfw-guard.timer >/dev/null 2>&1 || true

# chay heal mot lan, khong de no lam hong buoc cai dat
"${GUARD_HOME}/heal.sh" --quiet || true

if [ -f "${GUARD_STATE}/immutable.on" ]; then
  for p in "${PINNED[@]}"; do chattr +i "${p}" 2>/dev/null || true; done
  chattr +i "${SEAL_TAR}" "${SEAL_SUM}" "${KEY_FILE}" "${CRON_FILE}" 2>/dev/null || true
  for d in $(cat "${DIR_LIST}"); do chattr +i "${d}" 2>/dev/null || true; done
fi

echo
echo "=== Tu kiem tra ==="
printf '  %-24s %s\n' "nsfw-guard.service" "$(systemctl is-active nsfw-guard.service 2>/dev/null || echo unknown)"
printf '  %-24s %s\n' "nsfw-guard.timer" "$(systemctl is-active nsfw-guard.timer 2>/dev/null || echo unknown)"
printf '  %-24s %s\n' "file niem phong" "$(grep -c . "${PINNED_LIST}")"
printf '  %-24s %s\n' "bat bien" "$([ -f "${GUARD_STATE}/immutable.on" ] && echo bat || echo tat)"
echo
echo "Xong. Tu gio cau hinh bi xoa hay sua se tu phuc hoi trong toi da 5 giay."
echo "Xem trang thai: sudo ./harden.sh --status"
echo "Mo khoa som:   Sử dụng mã khoi phuc in ra khi chay ./lock.sh"
