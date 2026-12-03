#!/usr/bin/env python3
"""Sinh danh sách chặn cho Windows và policy trình duyệt từ một nguồn duy nhất.

Nguồn: khối heredoc RULES trong configs/update-adblock-dns (phần được cài vào
98-nsfw-strict.conf). Sửa danh sách ở đó, rồi chạy:

    python3 tools/sync-lists.py

Sinh/cập nhật:
  - windows/config/domains.txt                     (hosts + policy Windows)
  - configs/chromium/privacy-nsfw.json             (URLBlocklist)
  - configs/firefox/policies.json                  (WebsiteFilter.Block)

Dùng --check để chỉ kiểm tra (CI), exit 1 nếu lệch.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "configs" / "update-adblock-dns"
WINDOWS_LIST = ROOT / "windows" / "config" / "domains.txt"
CHROMIUM_POLICY = ROOT / "configs" / "chromium" / "privacy-nsfw.json"
FIREFOX_POLICY = ROOT / "configs" / "firefox" / "policies.json"

WINDOWS_HEADER = """# Danh sach ten mien chan cho Windows (hosts + policy).
# Sinh tu dong boi tools/sync-lists.py tu configs/update-adblock-dns.
# Khong sua tay. Moi dong mot ten mien, KHONG co http://, KHONG co duong dan.
"""

RULES_RE = re.compile(r"<<'RULES'\n(.*?)\nRULES", re.S)
LOCAL_RE = re.compile(r"^local=/([^/]+)/$")


def extract() -> tuple[list[str], list[str]]:
    text = SOURCE.read_text(encoding="utf-8")
    match = RULES_RE.search(text)
    if not match:
        raise SystemExit("Khong tim thay khoi RULES trong configs/update-adblock-dns")

    ordered: list[str] = []
    tlds: list[str] = []
    seen: set[str] = set()
    for raw in match.group(1).splitlines():
        line = raw.strip()
        m = LOCAL_RE.match(line)
        if not m:
            continue
        name = m.group(1).lower()
        if "." in name:
            if name not in seen:
                seen.add(name)
                ordered.append(name)
        else:
            if name not in tlds:
                tlds.append(name)

    if len(ordered) < 50:
        raise SystemExit(f"Danh sach qua ngan ({len(ordered)}), tu choi ghi de.")
    return ordered, sorted(tlds)


def render_windows(domains: list[str]) -> str:
    return WINDOWS_HEADER + "\n".join(sorted(domains)) + "\n"


def render_chromium(domains: list[str], tlds: list[str]) -> str:
    data = json.loads(CHROMIUM_POLICY.read_text(encoding="utf-8"))
    data["URLBlocklist"] = domains + [f"*.{t}" for t in tlds]
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n"


def render_firefox(domains: list[str], tlds: list[str]) -> str:
    data = json.loads(FIREFOX_POLICY.read_text(encoding="utf-8"))
    block = [f"*://*.{d}/*" for d in domains] + [f"*://*.{t}/*" for t in tlds]
    data["policies"]["WebsiteFilter"]["Block"] = block
    return json.dumps(data, indent=2, ensure_ascii=False) + "\n"


def main() -> int:
    check_only = "--check" in sys.argv[1:]
    domains, tlds = extract()

    outputs = {
        WINDOWS_LIST: render_windows(domains),
        CHROMIUM_POLICY: render_chromium(domains, tlds),
        FIREFOX_POLICY: render_firefox(domains, tlds),
    }

    drift = []
    for path, content in outputs.items():
        current = path.read_text(encoding="utf-8") if path.exists() else ""
        if current != content:
            drift.append(path)
            if not check_only:
                path.write_text(content, encoding="utf-8")

    if check_only:
        if drift:
            print("Loi: danh sach chua dong bo. Chay: python3 tools/sync-lists.py")
            for p in drift:
                print("  -", p.relative_to(ROOT))
            return 1
        print(f"OK: {len(domains)} domain + {len(tlds)} TLD, dong bo 3 file.")
        return 0

    print(f"Da dong bo {len(domains)} domain + {len(tlds)} TLD vao {len(outputs)} file.")
    for p in drift:
        print("  updated:", p.relative_to(ROOT))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
