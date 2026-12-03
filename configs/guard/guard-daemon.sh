#!/usr/bin/env bash
# nsfw-guard — tien trinh nen giu cho lop chan luon song.
# Vong lap 5 giay: tu kiem tra chinh engine, roi goi heal.sh.
set -uo pipefail

GUARD_HOME="/usr/lib/.nsfw-guard"
HEAL="${GUARD_HOME}/heal.sh"
SEAL="${GUARD_STATE_SEAL:-/var/lib/.nsfw-guard/sealed.tar.gz}"
INTERVAL="${NSFW_GUARD_INTERVAL:-5}"

# mot tien trinh duy nhat
exec 9>/run/nsfw-guard.lock
if ! flock -n 9; then
  exit 0
fi

trap 'exit 0' TERM INT HUP

mkdir -p /run 2>/dev/null || true

case "${INTERVAL}" in
  ''|*[!0-9]*) INTERVAL=5 ;;
esac
[ "${INTERVAL}" -lt 2 ] && INTERVAL=2
[ "${INTERVAL}" -gt 300 ] && INTERVAL=300

# Engine bi xoa, bi cat cut hay hong cu phap -> keo lai tu ban niem phong.
ensure_heal() {
  [ -f "${HEAL}" ] && [ -x "${HEAL}" ] || return 1
  bash -n "${HEAL}" 2>/dev/null || return 1
  return 0
}

repair_heal() {
  [ -r "${SEAL}" ] || return 1
  tar -tzf "${SEAL}" >/dev/null 2>&1 || return 1
  chattr -i "${HEAL}" 2>/dev/null || true
  tar -xzpf "${SEAL}" -C / --overwrite "usr/lib/.nsfw-guard/heal.sh" 2>/dev/null || return 1
  chmod 755 "${HEAL}" 2>/dev/null || true
  logger -t nsfw-guard -p daemon.warning -- "engine heal.sh bi hong, da khoi phuc tu ban niem phong" 2>/dev/null || true
  return 0
}

logger -t nsfw-guard -p daemon.info -- "guard daemon bat dau (chu ky ${INTERVAL}s)" 2>/dev/null || true

tick=0
while :; do
  if ! ensure_heal; then
    repair_heal || true
  fi

  if ensure_heal; then
    "${HEAL}" --quiet || true
  fi

  tick=$((tick + 1))
  sleep "${INTERVAL}" &
  wait $! 2>/dev/null || true
done
