#!/usr/bin/env bash
# Kiem tra toan repo: syntax, dong bo danh sach, JSON, bat bien cua guard.
# Chay: bash tools/check.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

FAIL=0
ok()  { printf '  OK   %s\n' "$1"; }
bad() { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL + 1)); }
skip() { printf '  --   %s\n' "$1"; }

echo "[1/8] bash -n"
SHELL_FILES=(
  install.sh uninstall.sh status.sh lock.sh harden.sh
  configs/update-adblock-dns
  configs/guard/heal.sh
  configs/guard/guard-daemon.sh
  configs/guard/nsfw-recovery
  configs/guard/attrs
)
for f in "${SHELL_FILES[@]}"; do
  if [ -f "$f" ]; then
    if bash -n "$f" 2>/dev/null; then ok "$f"; else bad "$f"; fi
  else
    bad "thieu file $f"
  fi
done

if command -v shellcheck >/dev/null 2>&1; then
  echo "[2/8] shellcheck (-S error)"
  if shellcheck -S error "${SHELL_FILES[@]}"; then ok "shellcheck"; else bad "shellcheck"; fi
else
  echo "[2/8] shellcheck"
  skip "khong co shellcheck"
fi

echo "[3/8] dong bo danh sach chan"
if python3 tools/sync-lists.py --check; then ok "windows + chromium + firefox"; else bad "danh sach lech"; fi

echo "[4/8] JSON + Python"
JSON_FILES=(
  configs/chromium/privacy-nsfw.json
  configs/firefox/policies.json
  chromium-extension/nsfw-search-guard/manifest.json
  chromium-extension/nsfw-search-guard/rules.json
)
for f in "${JSON_FILES[@]}"; do
  if python3 -m json.tool "$f" >/dev/null 2>&1; then ok "$f"; else bad "$f"; fi
done
if python3 -m py_compile tools/sync-lists.py >/dev/null 2>&1; then ok "tools/sync-lists.py"; else bad "tools/sync-lists.py"; fi
rm -rf tools/__pycache__

echo "[5/8] bat bien cua guard"
check_grep() { # file, pattern, mo ta
  if grep -qE "$2" "$1" 2>/dev/null; then ok "$3"; else bad "$3"; fi
}
check_absent() {
  if grep -vE '^[[:space:]]*#' "$1" 2>/dev/null | grep -qE "$2"; then bad "$3"; else ok "$3"; fi
}
check_grep lock.sh 'HARD_CAP=31536000' 'lock.sh co tran 365 ngay'
check_grep configs/guard/heal.sh 'HARD_CAP=31536000' 'heal.sh co tran 365 ngay'
check_grep configs/guard/heal.sh 'nsfw-guard\.attrs\.hold' 'heal.sh ton trong hold cua APT'
check_absent configs/nftables.conf 'flush ruleset' 'nftables khong flush ruleset'
check_grep harden.sh '99-nsfw-guard-immutable' 'harden.sh co hook APT'
check_grep install.sh 'DNSStubListener' 'install.sh co kiem tra DNS stub'
check_grep uninstall.sh 'DNSStubListener' 'uninstall.sh tra lai DNS stub'
check_grep configs/guard/heal.sh 'chattr \+i' 'heal.sh co khoa bat bien'
check_grep harden.sh '98-nsfw-strict\.conf" 100' 'harden.sh co nguong strict=100'
check_grep harden.sh '99-nsfw-multi\.conf" 5000' 'harden.sh co nguong multi=5000'
check_grep harden.sh '99-hagezi-adblock\.conf" 1000' 'harden.sh co nguong adblock=1000'
check_grep harden.sh 'managed\.list' 'heal.sh doc nguong tu managed.list'

echo "[6/8] rule trinh duyet (DNR)"
python3 - <<'PY'
import json, sys
rules = json.load(open('chromium-extension/nsfw-search-guard/rules.json'))
ids = [r['id'] for r in rules]
errs = []
if len(ids) != len(set(ids)):
    errs.append('id trung')
if any(r['action'].get('type') != 'block' for r in rules):
    errs.append('co rule khong phai block')
if any(not r['condition'].get('urlFilter') for r in rules):
    errs.append('urlFilter rong')
if any(not r['condition'].get('requestDomains') for r in rules):
    errs.append('requestDomains rong')
need = {'google.com', 'bing.com', 'duckduckgo.com', 'youtube.com'}
have = {d for r in rules for d in r['condition']['requestDomains']}
missing = need - have
if missing:
    errs.append('thieu engine: ' + ','.join(sorted(missing)))
if len(rules) < 70:
    errs.append('qua it rule')
if errs:
    print('  FAIL ' + '; '.join(errs)); sys.exit(1)
print(f'  OK   {len(rules)} rule, {len(have)} engine, id duy nhat')
PY
[ $? -eq 0 ] || FAIL=$((FAIL + 1))

echo "[7/8] link tuong doi trong tai lieu"
python3 - <<'PY'
import re, sys
from pathlib import Path
bad = 0
for doc in [Path('README.md'), Path('README.vi.md'), Path('windows/README.md'), Path('CONTRIBUTING.md'), Path('SECURITY.md')]:
    if not doc.exists():
        continue
    text = doc.read_text(encoding='utf-8')
    for m in re.finditer(r'\[[^\]]*\]\(([^)]+)\)', text):
        target = m.group(1).split('#', 1)[0]
        if not target or target.startswith(('http://', 'https://', 'mailto:')):
            continue
        p = (doc.parent / target).resolve()
        if not p.exists():
            print(f'  FAIL {doc}: {target}')
            bad += 1
print('  OK   link tuong doi' if not bad else f'  FAIL {bad} link hong')
sys.exit(1 if bad else 0)
PY
[ $? -eq 0 ] || FAIL=$((FAIL + 1))

echo "[8/8] so lieu trong tai lieu khop voi file"
python3 - <<'PY'
import json, re, sys
from pathlib import Path
errs = []

rules = json.load(open('chromium-extension/nsfw-search-guard/rules.json'))
engines = {d for r in rules for d in r['condition']['requestDomains']}

# Moi con so duoc cong bo trong tai lieu phai khop file that. Quet ca ban
# tieng Anh va tieng Viet de khong co trang nao bi lech sau khi sua danh sach.
DOCS = ['README.md', 'README.vi.md', 'CONTRIBUTING.md']
# So rule/engine con duoc ve trong banner -> cung phai khop.
SCAN_NUM = DOCS + ['assets/layers.svg']
for name in SCAN_NUM:
    p = Path(name)
    if not p.exists():
        continue
    text = p.read_text(encoding='utf-8')
    for m in re.finditer(r'(\d+)\s+rules?\b', text):
        if int(m.group(1)) != len(rules):
            errs.append(f'{name}: "{m.group(0)}", thuc te {len(rules)}')
    for m in re.finditer(r'(\d+)\s+engines?\b', text):
        if int(m.group(1)) != len(engines):
            errs.append(f'{name}: "{m.group(0)}", thuc te {len(engines)}')

domains = [l for l in Path('windows/config/domains.txt').read_text(encoding='utf-8').splitlines()
           if l.strip() and not l.startswith('#')]
for name in ['windows/README.md'] + DOCS:
    p = Path(name)
    if not p.exists():
        continue
    text = p.read_text(encoding='utf-8')
    for m in re.finditer(r'(\d+)\s+domain\b', text):
        if int(m.group(1)) != len(domains):
            errs.append(f'{name}: "{m.group(0)}", thuc te {len(domains)}')

if errs:
    print('  FAIL ' + '; '.join(errs))
    sys.exit(1)
print(f'  OK   {len(rules)} rule, {len(engines)} engine, {len(domains)} domain')
PY
[ $? -eq 0 ] || FAIL=$((FAIL + 1))

if command -v pwsh >/dev/null 2>&1; then
  pwsh -NoProfile -Command '
    $bad = 0
    foreach ($f in (Get-ChildItem -Recurse -Filter *.ps1 -Path windows)) {
      $t = $null; $e = $null
      [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$t, [ref]$e) | Out-Null
      if ($e.Count) { $bad++; Write-Host "  FAIL $($f.Name)"; $e | ForEach-Object { Write-Host "       $($_.Message)" } }
    }
    if ($bad -eq 0) { Write-Host "  OK   PowerShell parse" } else { exit 1 }
  ' || FAIL=$((FAIL + 1))
else
  skip "khong co pwsh — bo qua parse PowerShell"
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "TAT CA OK"
  exit 0
fi
echo "$FAIL muc that bai"
exit 1
