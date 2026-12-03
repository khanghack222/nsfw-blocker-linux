#!/usr/bin/env bash
# nsfw-guard — heal engine.
# Chay moi 5 giay tu nsfw-guard.service, moi 2 phut tu nsfw-guard.timer,
# moi 2 phut tu /etc/cron.d/nsfw-guard (ba neo doc lap, mot cai chet van con hai).
#
# Nguyen tac an toan:
#   - He thong chong xoa/chong sua  : fail-closed (sua la bi tra ve ngay).
#   - Phan KHOА CAI NGHIEN          : fail-open (khong bao gio tu khoa vinh vien).
#   - Moi loi noi bo deu bi nuot, khong bao gio lam mat mang hay lam hong boot.
set -uo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
GUARD_STATE="/var/lib/.nsfw-guard"

SEAL_TAR="${GUARD_STATE}/sealed.tar.gz"
SEAL_SUM="${GUARD_STATE}/sealed.sha256"
PINNED_LIST="${GUARD_STATE}/pinned.list"
MANAGED_LIST="${GUARD_STATE}/managed.list"
DIR_LIST="${GUARD_STATE}/immutable.dirs"
STAMP_DIR="${GUARD_STATE}/stamps"

LOCK_MIRROR="/etc/nsfw-blocker.lock"
LOCK_REPLICA="${GUARD_STATE}/lock.replica"
LOCK_SIG="${GUARD_STATE}/lock.sig"
LOCK_REPLICA_FALLBACK="${GUARD_HOME}/lock.replica"
SIG_FALLBACK="${GUARD_HOME}/lock.sig"

KEY_FILE="${GUARD_STATE}/.key"
KEY_MIRROR="${GUARD_HOME}/.key"

UNIT_DIR="/etc/systemd/system"
UNIT_SRC="${GUARD_HOME}/units"
CRON_FILE="/etc/cron.d/nsfw-guard"
IMMUTABLE_MARK="${GUARD_STATE}/immutable.on"

LOG_TAG="nsfw-guard"
STATE_LOG="${GUARD_STATE}/state.log"

# --- gioi han chong khoa vinh vien -----------------------------------------
PENALTY_STEP=86400        # moi lan pha hoai bi phat 1 ngay
PENALTY_MAX=604800        # tong phat toi da 7 ngay
HARD_CAP=31536000         # tran cung: 365 ngay tinh tu luc khoa
PENALTY_COOLDOWN=300      # 5 phut mot su kien, khong phat don lien tuc
CLOCK_SKEW=900            # lui dong ho qua 15 phut = coi la gian lan
ANCHOR_INTERVAL=60        # kiem tra neo/nft moi 60 giay
MAX_SEEN_WRITE_GAP=300    # chi ghi MAX_SEEN khi lech qua 5 phut
UPDATER_COOLDOWN=1800     # cap nhat lai danh sach DNS toi da 1 lan/30 phut

# Nguong toi thieu cua 3 danh sach DNS sinh tu dong nam trong
# "${GUARD_STATE}/managed.list" (harden.sh ghi: duong dan|so dong toi thieu).
# Khong khai bao lai o day de chi co mot nguon.

QUIET=0
ERRORS=0
RESTORED=0

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
log() {
  local level="$1"; shift
  local msg="$*"
  logger -t "${LOG_TAG}" -p "daemon.${level}" -- "${msg}" 2>/dev/null || true
  if [ "${QUIET}" -eq 0 ]; then
    printf '[%s] %s\n' "${level}" "${msg}" >&2
  fi
  if [ -d "${GUARD_STATE}" ]; then
    printf '%s [%s] %s\n' "$(date -Is)" "${level}" "${msg}" >>"${STATE_LOG}" 2>/dev/null || true
  fi
}

have() { command -v "$1" >/dev/null 2>&1; }

stamp_path() {
  printf '%s/%s' "${STAMP_DIR}" "$(printf '%s' "$1" | tr '/' '_')"
}

ensure_state() {
  # mkdir -p roi chmod: "-m" cua install chi ap cho thu muc sau cung.
  if [ ! -d "${GUARD_STATE}" ]; then
    mkdir -p "${GUARD_STATE}" 2>/dev/null || return 1
  fi
  chmod 700 "${GUARD_STATE}" 2>/dev/null || true
  if [ ! -d "${STAMP_DIR}" ]; then
    mkdir -p "${STAMP_DIR}" 2>/dev/null || true
  fi
  chmod 700 "${STAMP_DIR}" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# chu ky HMAC cho file trang thai khoa
# ---------------------------------------------------------------------------
sig_key() {
  if [ -r "${KEY_FILE}" ]; then cat "${KEY_FILE}"; return 0; fi
  if [ -r "${KEY_MIRROR}" ]; then cat "${KEY_MIRROR}"; return 0; fi
  return 1
}

sign_file() {
  local key
  key="$(sig_key)" || return 1
  if have openssl; then
    openssl dgst -sha256 -hmac "${key}" -binary "$1" 2>/dev/null | base64 | tr -d '\n'
  else
    { printf '%s' "${key}"; cat "$1"; } | sha256sum | awk '{print $1}'
  fi
}

verify_lock_signature() {
  local expect got
  [ -r "${LOCK_SIG}" ] || return 1
  [ -r "${LOCK_REPLICA}" ] || return 1
  expect="$(cat "${LOCK_SIG}" 2>/dev/null || true)"
  got="$(sign_file "${LOCK_REPLICA}" 2>/dev/null || true)"
  [ -n "${expect}" ] && [ "${expect}" = "${got}" ]
}

meta_get() {
  local k="$1"
  awk -F= -v key="$k" '$1==key { sub(/^[^=]*=/, ""); print; exit }' "${LOCK_REPLICA}" 2>/dev/null
}

# ghi lai trang thai khoa + ky lai + dong dau bat bien + mirror ra /etc
persist_lock() {
  local tmp body
  body="$(cat)" || return 1
  tmp="$(mktemp "${GUARD_STATE}/.lock.XXXXXX" 2>/dev/null)" || return 1
  printf '%s\n' "${body}" >"${tmp}" || { rm -f "${tmp}"; return 1; }
  chmod 600 "${tmp}" 2>/dev/null || true

  chattr -i "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
  mv -f "${tmp}" "${LOCK_REPLICA}" 2>/dev/null || { rm -f "${tmp}"; return 1; }

  local sig
  if sig="$(sign_file "${LOCK_REPLICA}" 2>/dev/null)" && [ -n "${sig}" ]; then
    printf '%s\n' "${sig}" >"${LOCK_SIG}.tmp" 2>/dev/null &&
      mv -f "${LOCK_SIG}.tmp" "${LOCK_SIG}" 2>/dev/null || true
    chmod 600 "${LOCK_SIG}" 2>/dev/null || true
    cp -f "${LOCK_REPLICA}" "${LOCK_REPLICA_FALLBACK}" 2>/dev/null || true
    cp -f "${LOCK_SIG}" "${SIG_FALLBACK}" 2>/dev/null || true
  fi

  chattr -i "${LOCK_MIRROR}" 2>/dev/null || true
  if cp -f "${LOCK_REPLICA}" "${LOCK_MIRROR}.tmp" 2>/dev/null; then
    mv -f "${LOCK_MIRROR}.tmp" "${LOCK_MIRROR}" 2>/dev/null || true
    chmod 644 "${LOCK_MIRROR}" 2>/dev/null || true
  fi

  chattr +i "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
  chattr +i "${LOCK_MIRROR}" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# dong ho: chong lui ngay gio + lay gio mang de khong bi lua
# ---------------------------------------------------------------------------
net_epoch_cached() {
  local cache="${GUARD_STATE}/netcache" now fetched cached up
  now="$(date +%s)"
  if [ -r "${cache}" ]; then
    read -r cached fetched <"${cache}" 2>/dev/null || true
    if [ -n "${cached:-}" ] && [ -n "${fetched:-}" ] && [ $((now - fetched)) -lt 1800 ]; then
      printf '%s' "${cached}"
      return 0
    fi
  fi
  local url hdr up
  for url in "https://cloudflare.com" "https://www.google.com" "https://one.one.one.one"; do
    hdr="$(curl -fsSI -m 4 -o /dev/null -D - "${url}" 2>/dev/null |
      awk -F': ' 'tolower($1)=="date"{print $2; exit}' | tr -d '\r' || true)"
    [ -n "${hdr}" ] || continue
    up="$(date -d "${hdr}" +%s 2>/dev/null || true)"
    [ -n "${up}" ] || continue
    [ "${up}" -gt 1600000000 ] || continue
    printf '%s %s\n' "${up}" "${now}" >"${cache}" 2>/dev/null || true
    printf '%s' "${up}"
    return 0
  done
  [ -r "${cache}" ] && { read -r cached _ <"${cache}" 2>/dev/null; printf '%s' "${cached:-}"; }
  return 0
}

effective_now() {
  local now max_seen net
  now="$(date +%s)"
  max_seen="$(meta_get MAX_SEEN_EPOCH)"
  [ -n "${max_seen}" ] || max_seen=0

  if [ "${now}" -lt $((max_seen - CLOCK_SKEW)) ]; then
    local stamp="${GUARD_STATE}/.rollback_logged"
    local last=0
    [ -r "${stamp}" ] && last="$(cat "${stamp}" 2>/dev/null || echo 0)"
    [ -n "${last}" ] || last=0
    if [ $((now - last)) -ge 3600 ] || [ $((now - last)) -lt 0 ]; then
      printf '%s' "${now}" >"${stamp}" 2>/dev/null || true
      log warning "phat hien lui dong ho: local=${now} da-thay=${max_seen}"
    fi
    now="${max_seen}"
  fi

  net="$(net_epoch_cached || true)"
  if [ -n "${net}" ] && [ "${net}" -gt "${now}" ] 2>/dev/null; then
    now="${net}"
  fi
  printf '%s' "${now}"
}

# ---------------------------------------------------------------------------
# phat khi bi pha hoai (co tran, khong bao gio vuot HARD_CAP)
# ---------------------------------------------------------------------------
violation() {
  local reason="$1"
  local now last pen base unlock viol days
  [ -r "${LOCK_REPLICA}" ] || return 0
  now="$(effective_now)"

  last=0
  [ -r "${GUARD_STATE}/last_penalty" ] && last="$(cat "${GUARD_STATE}/last_penalty" 2>/dev/null || echo 0)"
  [ -n "${last}" ] || last=0
  if [ $((now - last)) -lt "${PENALTY_COOLDOWN}" ] && [ $((now - last)) -ge 0 ]; then
    log info "bo qua phat (con trong thoi gian cho): ${reason}"
    return 0
  fi

  pen="$(meta_get PENALTY_SECONDS)"; [ -n "${pen}" ] || pen=0
  viol="$(meta_get VIOLATIONS)";      [ -n "${viol}" ] || viol=0
  days="$(meta_get DAYS)";            [ -n "${days}" ] || days=0
  base="$(meta_get LOCKED_AT)";       [ -n "${base}" ] || base="${now}"

  pen=$((pen + PENALTY_STEP))
  [ "${pen}" -gt "${PENALTY_MAX}" ] && pen="${PENALTY_MAX}"
  viol=$((viol + 1))

  unlock=$((base + days * 86400 + pen))
  local cap=$((base + HARD_CAP))
  [ "${unlock}" -gt "${cap}" ] && unlock="${cap}"

  persist_lock <<EOF
VERSION=2
LOCKED_AT=${base}
DAYS=${days}
PENALTY_SECONDS=${pen}
VIOLATIONS=${viol}
MAX_SEEN_EPOCH=${now}
UNLOCK_EPOCH=${unlock}
TOKEN_SHA256=$(meta_get TOKEN_SHA256)
EOF

  printf '%s' "${now}" >"${GUARD_STATE}/last_penalty" 2>/dev/null || true
  log warning "phat +1 ngay (tong ${pen}s, vi pham ${viol}): ${reason}"
}

# ghi MAX_SEEN dinh ky, khong ghi moi vong lap
touch_max_seen() {
  local now seen
  [ -r "${LOCK_REPLICA}" ] || return 0
  now="$(effective_now)"
  seen="$(meta_get MAX_SEEN_EPOCH)"; [ -n "${seen}" ] || seen=0
  [ $((now - seen)) -ge "${MAX_SEEN_WRITE_GAP}" ] || return 0

  persist_lock <<EOF
VERSION=2
LOCKED_AT=$(meta_get LOCKED_AT)
DAYS=$(meta_get DAYS)
PENALTY_SECONDS=$(meta_get PENALTY_SECONDS)
VIOLATIONS=$(meta_get VIOLATIONS)
MAX_SEEN_EPOCH=${now}
UNLOCK_EPOCH=$(meta_get UNLOCK_EPOCH)
TOKEN_SHA256=$(meta_get TOKEN_SHA256)
EOF
}

# ---------------------------------------------------------------------------
# kiem tra / phuc hoi file da niem phong
# ---------------------------------------------------------------------------
verify_pinned() {
  local p expected got bad=0
  [ -r "${PINNED_LIST}" ] || return 0
  while IFS= read -r p; do
    [ -n "${p}" ] || continue
    expected="$(cat "$(stamp_path "${p}")" 2>/dev/null || true)"
    if [ -z "${expected}" ]; then
      continue
    fi
    if [ ! -e "${p}" ]; then
      printf '%s\n' "${p}"
      bad=1
      continue
    fi
    got="$(sha256sum "${p}" 2>/dev/null | awk '{print $1}')"
    if [ "${got}" != "${expected}" ]; then
      printf '%s\n' "${p}"
      bad=1
    fi
  done <"${PINNED_LIST}"
  return 0
}

restore_paths() {
  local list="${1:-}"
  local src="/dev/stdin"
  local p ok=0 seen=0
  [ -n "${list}" ] && [ -r "${list}" ] && src="${list}"
  [ -r "${SEAL_TAR}" ] || { log err "khong co ban niem phong ${SEAL_TAR}"; ERRORS=$((ERRORS + 1)); return 1; }
  tar -tzf "${SEAL_TAR}" >/dev/null 2>&1 || {
    log err "ban niem phong bi hong, bo qua vong nay"
    ERRORS=$((ERRORS + 1))
    return 1
  }
  while IFS= read -r p; do
    [ -n "${p}" ] || continue
    seen=$((seen + 1))
    chattr -i "${p}" 2>/dev/null || true
    mkdir -p "$(dirname "${p}")" 2>/dev/null || true
    if tar -xzpf "${SEAL_TAR}" -C / --overwrite "${p#/}" 2>/dev/null; then
      ok=$((ok + 1))
      RESTORED=$((RESTORED + 1))
      log warning "phuc hoi ${p}"
    else
      ERRORS=$((ERRORS + 1))
      log err "khong phuc hoi duoc ${p}"
    fi
  done <"${src}"
  [ "${seen}" -eq 0 ] && return 0
  [ "${ok}" -gt 0 ]
}

# ---------------------------------------------------------------------------
# danh sach DNS sinh tu dong: khong bam hash (vi cap nhat hang tuan),
# nhung phai con day du moi muc va chua bi lam rong.
# ---------------------------------------------------------------------------
check_managed() {
  local path min count bad=0
  [ -r "${MANAGED_LIST}" ] || return 0
  while IFS='|' read -r path min; do
    [ -n "${path:-}" ] || continue
    [ -n "${min:-}" ] || min=0
    if [ ! -s "${path}" ]; then
      log warning "danh sach DNS thieu: ${path}"
      bad=1
      continue
    fi
    count="$(grep -c '^local=/' "${path}" 2>/dev/null || true)"
    [ -n "${count}" ] || count=0
    if [ "${count}" -lt "${min}" ]; then
      log warning "danh sach DNS bi cat bot (${count}<${min}): ${path}"
      bad=1
    fi
  done <"${MANAGED_LIST}"
  if [ "${bad}" -eq 1 ]; then
    run_updater
    return 1
  fi
  return 0
}

# Chi chay lai trinh cap nhat toi da 1 lan/30 phut, va khong chay chong nhau.
# Neu khong co chan nay, mot may mat mang se lien tuc tai danh sach moi 5 giay.
run_updater() {
  local now last stamp lock
  now="$(date +%s)"
  stamp="${GUARD_STATE}/last_updater"
  last=0
  [ -r "${stamp}" ] && last="$(cat "${stamp}" 2>/dev/null || echo 0)"
  [ -n "${last}" ] || last=0
  if [ $((now - last)) -lt "${UPDATER_COOLDOWN}" ] && [ $((now - last)) -ge 0 ]; then
    return 0
  fi
  [ -x /usr/local/sbin/update-adblock-dns ] || return 0

  lock="${GUARD_STATE}/.updater.lock"
  exec 8>"${lock}" 2>/dev/null || return 0
  flock -n 8 || { exec 8>&-; return 0; }

  printf '%s' "${now}" >"${stamp}" 2>/dev/null || true
  log warning "chay lai trinh cap nhat danh sach DNS"
  timeout 180 /usr/local/sbin/update-adblock-dns >>"${STATE_LOG}" 2>&1 || true
  exec 8>&-
  return 0
}

# ---------------------------------------------------------------------------
# neo he thong: unit, cron, nftables, NetworkManager
# ---------------------------------------------------------------------------
check_units() {
  local u changed=0
  for u in nsfw-guard.service nsfw-guard.timer nsfw-guard-heal.service; do
    if [ ! -f "${UNIT_DIR}/${u}" ]; then
      if [ -f "${UNIT_SRC}/${u}" ]; then
        chattr -i "${UNIT_DIR}/${u}" 2>/dev/null || true
        install -m 644 "${UNIT_SRC}/${u}" "${UNIT_DIR}/${u}" 2>/dev/null && {
          log warning "phuc hoi unit ${u}"
          changed=1
          ERRORS=$((ERRORS + 1))
        }
      fi
    fi
  done
  [ "${changed}" -eq 1 ] && systemctl daemon-reload 2>/dev/null || true

  systemctl is-enabled --quiet nsfw-guard.service 2>/dev/null || {
    systemctl enable nsfw-guard.service >/dev/null 2>&1 || true
    ERRORS=$((ERRORS + 1))
  }
  systemctl is-enabled --quiet nsfw-guard.timer 2>/dev/null || {
    systemctl enable nsfw-guard.timer >/dev/null 2>&1 || true
    ERRORS=$((ERRORS + 1))
  }
  systemctl is-active --quiet nsfw-guard.timer 2>/dev/null || systemctl start nsfw-guard.timer >/dev/null 2>&1 || true
  return 0
}

check_cron() {
  local want
  want='*/2 * * * * root /usr/lib/.nsfw-guard/heal.sh --quiet'
  if [ ! -f "${CRON_FILE}" ] || ! grep -qxF "${want}" "${CRON_FILE}" 2>/dev/null; then
    mkdir -p /etc/cron.d 2>/dev/null || true
    chattr -i "${CRON_FILE}" 2>/dev/null || true
    {
      printf '# neo du phong cho nsfw-guard\n'
      printf 'SHELL=/bin/bash\n'
      printf 'PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\n'
      printf '%s\n' "${want}"
      printf '@reboot root /usr/lib/.nsfw-guard/guard-daemon.sh\n'
    } >"${CRON_FILE}.tmp" 2>/dev/null &&
      mv -f "${CRON_FILE}.tmp" "${CRON_FILE}" 2>/dev/null || true
    chmod 644 "${CRON_FILE}" 2>/dev/null || true
    chattr +i "${CRON_FILE}" 2>/dev/null || true
    log warning "phuc hoi neo cron"
    ERRORS=$((ERRORS + 1))
  fi
}

check_nft() {
  have nft || return 0
  # Chi quan tam bang cua minh. Neu bang bi go -> nap lai tu file cau hinh
  # (file nay chi xoa/tao inet nsfw_guard, khong dung toi docker/libvirt/vpn).
  if ! nft list chain inet nsfw_guard output >/dev/null 2>&1; then
    log warning "bang nsfw_guard bi go, nap lai"
    nft -f /etc/nftables.conf 2>/dev/null || log err "nap lai nftables that bai"
    ERRORS=$((ERRORS + 1))
  elif ! nft list chain inet nsfw_guard output 2>/dev/null | grep -q 'dport 853'; then
    log warning "quy tac chan DoT bi xoa, nap lai"
    nft -f /etc/nftables.conf 2>/dev/null || true
    ERRORS=$((ERRORS + 1))
  fi
  systemctl is-active --quiet nftables 2>/dev/null || systemctl start nftables >/dev/null 2>&1 || true
}

check_networkmanager() {
  systemctl is-active --quiet NetworkManager 2>/dev/null || {
    log warning "NetworkManager khong chay, khoi dong lai"
    systemctl start NetworkManager >/dev/null 2>&1 || true
    ERRORS=$((ERRORS + 1))
  }
}

# ---------------------------------------------------------------------------
# dong dau bat bien (chattr +i) — chi khi he thong tep ho tro
# ---------------------------------------------------------------------------
enforce_attrs() {
  [ -f "${IMMUTABLE_MARK}" ] || return 0
  # APT/dpkg dang cai goi: khong khoa lai, neu khong se lam vo goi he thong.
  [ -e /run/nsfw-guard.attrs.hold ] && return 0
  local p
  if [ -r "${PINNED_LIST}" ]; then
    while IFS= read -r p; do
      [ -n "${p}" ] || continue
      [ -e "${p}" ] && chattr +i "${p}" 2>/dev/null || true
    done <"${PINNED_LIST}"
  fi
  if [ -r "${DIR_LIST}" ]; then
    while IFS= read -r p; do
      [ -n "${p}" ] || continue
      [ -d "${p}" ] && chattr +i "${p}" 2>/dev/null || true
    done <"${DIR_LIST}"
  fi
  for p in "${SEAL_TAR}" "${SEAL_SUM}" "${KEY_FILE}" "${LOCK_REPLICA}" "${LOCK_SIG}"; do
    [ -e "${p}" ] && chattr +i "${p}" 2>/dev/null || true
  done
}

# ---------------------------------------------------------------------------
# trang thai khoa: chi doc, khong bao gio tu khoa them
# ---------------------------------------------------------------------------
init_lock_state() {
  # neu mat ban replica trong /var, lay lai tu ban du phong trong /usr
  if [ ! -r "${LOCK_REPLICA}" ] || ! verify_lock_signature; then
    if [ -r "${LOCK_REPLICA_FALLBACK}" ] && [ -r "${SIG_FALLBACK}" ]; then
      if [ "$(sign_file "${LOCK_REPLICA_FALLBACK}" 2>/dev/null || true)" = "$(cat "${SIG_FALLBACK}" 2>/dev/null || true)" ]; then
        chattr -i "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
        cp -f "${LOCK_REPLICA_FALLBACK}" "${LOCK_REPLICA}" 2>/dev/null || true
        cp -f "${SIG_FALLBACK}" "${LOCK_SIG}" 2>/dev/null || true
        chmod 600 "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
        chattr +i "${LOCK_REPLICA}" "${LOCK_SIG}" 2>/dev/null || true
        log warning "khoi phuc trang thai khoa tu ban du phong"
      fi
    fi
  fi

  # mirror /etc bi lech hoac bi sua tay -> ghi de tu ban da ky
  if [ -r "${LOCK_REPLICA}" ] && verify_lock_signature; then
    if [ ! -r "${LOCK_MIRROR}" ] || ! cmp -s "${LOCK_REPLICA}" "${LOCK_MIRROR}"; then
      chattr -i "${LOCK_MIRROR}" 2>/dev/null || true
      cp -f "${LOCK_REPLICA}" "${LOCK_MIRROR}.tmp" 2>/dev/null &&
        mv -f "${LOCK_MIRROR}.tmp" "${LOCK_MIRROR}" 2>/dev/null || true
      chmod 644 "${LOCK_MIRROR}" 2>/dev/null || true
      chattr +i "${LOCK_MIRROR}" 2>/dev/null || true
      log warning "file khoa bi sua tay, da khoi phuc tu ban da ky"
      ERRORS=$((ERRORS + 1))
    fi
    return 0
  fi

  # ca hai ban deu hong: KHONG tu khoa. Chi canh bao va tiep tuc chan DNS.
  if [ -r "${LOCK_REPLICA}" ]; then
    log err "chu ky khoa khong hop le — tat phan khoa de tranh khoa vinh vien"
    chattr -i "${LOCK_REPLICA}" "${LOCK_SIG}" "${LOCK_MIRROR}" 2>/dev/null || true
    mv -f "${LOCK_REPLICA}" "${GUARD_STATE}/lock.replica.bad.$(date +%s)" 2>/dev/null || true
    mv -f "${LOCK_SIG}" "${GUARD_STATE}/lock.sig.bad.$(date +%s)" 2>/dev/null || true
    rm -f "${LOCK_MIRROR}" 2>/dev/null || true
    ERRORS=$((ERRORS + 1))
  fi
  return 0
}

auto_unlock_if_due() {
  [ -r "${LOCK_REPLICA}" ] || return 0
  verify_lock_signature || return 0
  local now unlock
  now="$(effective_now)"
  unlock="$(meta_get UNLOCK_EPOCH)"; [ -n "${unlock}" ] || return 0
  [ "${unlock}" -gt 0 ] || return 0
  if [ "${now}" -ge "${unlock}" ]; then
    log info "khoa da het han, tu dong mo"
    chattr -i "${LOCK_REPLICA}" "${LOCK_SIG}" "${LOCK_MIRROR}" 2>/dev/null || true
    rm -f "${LOCK_REPLICA}" "${LOCK_SIG}" "${LOCK_MIRROR}" \
      "${LOCK_REPLICA_FALLBACK}" "${SIG_FALLBACK}" \
      "${GUARD_STATE}/last_penalty" 2>/dev/null || true
  fi
}

# ---------------------------------------------------------------------------
main() {
  local arg
  for arg in "$@"; do
    case "${arg}" in
      --quiet) QUIET=1 ;;
      *) ;;
    esac
  done

  ensure_state || { log err "khong tao duoc ${GUARD_STATE}"; exit 0; }

  init_lock_state

  # 1. file da niem phong
  local bad_list
  bad_list="$(verify_pinned)"
  if [ -n "${bad_list}" ]; then
    local bcount
    bcount="$(printf '%s\n' "${bad_list}" | grep -c . || true)"
    [ -n "${bcount}" ] || bcount=0
    printf '%s\n' "${bad_list}" >"${GUARD_STATE}/.bad.list"
    restore_paths "${GUARD_STATE}/.bad.list" || true
    rm -f "${GUARD_STATE}/.bad.list"
    violation "${bcount} file cau hinh bi sua/xoa"
  fi

  # 2. danh sach DNS sinh tu dong
  check_managed || violation "danh sach DNS bi cat bot"

  # 3. neo nen (60s/lan)
  local now anchor_mark
  now="$(date +%s)"
  anchor_mark=0
  [ -r "${GUARD_STATE}/last_anchor" ] && anchor_mark="$(cat "${GUARD_STATE}/last_anchor" 2>/dev/null || echo 0)"
  [ -n "${anchor_mark}" ] || anchor_mark=0
  if [ $((now - anchor_mark)) -ge "${ANCHOR_INTERVAL}" ] || [ $((now - anchor_mark)) -lt 0 ]; then
    printf '%s' "${now}" >"${GUARD_STATE}/last_anchor" 2>/dev/null || true
    check_units
    check_cron
    check_nft
    check_networkmanager
    enforce_attrs
  fi

  # 4. khoa: cap nhat moc thoi gian, tu mo khi het han
  auto_unlock_if_due
  touch_max_seen

  [ "${ERRORS}" -gt 0 ] && log warning "vong heal co ${ERRORS} su co da xu ly"
  exit 0
}

main "$@"
