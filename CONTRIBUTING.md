# Contributing

Cảm ơn bạn đã góp ý. Repo này chạm vào DNS, firewall và policy trình duyệt của
máy người dùng, nên mọi thay đổi cần kèm kiểm tra tự động.

## Thêm / sửa tên miền chặn

**Một nguồn duy nhất:** khối `RULES` trong `configs/update-adblock-dns`
(phần sinh ra `98-nsfw-strict.conf`). Đừng sửa tay các file đã sinh.

```bash
# 1. sửa khối RULES
$EDITOR configs/update-adblock-dns

# 2. sinh lại 3 file phụ thuộc
python3 tools/sync-lists.py

# 3. kiểm tra
bash tools/check.sh
```

`tools/sync-lists.py` cập nhật:

- `windows/config/domains.txt` (hosts + policy Windows)
- `configs/chromium/privacy-nsfw.json` (`URLBlocklist`)
- `configs/firefox/policies.json` (`WebsiteFilter.Block`)

Dòng `local=/ten-mien/` có dấu chấm = tên miền cụ thể. Dòng không có dấu chấm
(`local=/porn/`) = chặn cả TLD; chỉ thêm TLD khi toàn bộ TLD đó là nội dung
người lớn. Không thêm `host-record=` vào danh sách Windows — hosts không hỗ trợ
ghim IP.

## Thêm từ khóa tìm kiếm

Sửa `chromium-extension/nsfw-search-guard/rules.json`:

- `id` phải duy nhất và tăng dần.
- `condition.urlFilter` là chuỗi con của URL, không phải regex.
- Giữ danh sách `requestDomains` đồng nhất giữa các rule (hiện có 11 engine).
- Từ khóa phải **rõ ràng** là 18+; một từ tiếng Việt trần như `sex` có thể chặn
  nhầm bài báo y tế — cân nhắc thêm ngữ cảnh (`phim sex`, `clip sex`...).
- Với cụm có dấu cách, thêm cả biến thể `+` và `%20` (Google dùng `+`, engine
  khác dùng `%20`).

Sau khi sửa, tăng `version` trong `manifest.json` và chạy `bash tools/check.sh`.

## Sửa lớp guard

- `configs/guard/heal.sh`, `lock.sh`, `harden.sh` là phần nhạy cảm: một lỗi ở
  đây có thể khóa máy hoặc làm hỏng `dpkg`. Giữ nguyên các bất biến:
  - trần khóa `HARD_CAP=31536000`, phạt tối đa `PENALTY_MAX=604800`
  - chữ ký hỏng → fail-open (bỏ khóa), không bao giờ kẹt
  - `nftables.conf` không dùng `flush ruleset`
  - APT hook `99-nsfw-guard-immutable` phải còn
- Sau khi sửa file nằm trong danh sách niêm phong, **chạy lại `sudo ./harden.sh`**
  để cập nhật `sealed.tar.gz`; nếu không guard sẽ phục hồi bản cũ.
- Chạy `bash -n` và `bash tools/check.sh`.

## Windows

```powershell
pwsh -NoProfile -File windows/tests/selftest.ps1
```

Self-test chỉ dùng backend file, không chạm registry/hosts/firewall thật. Phần
gọi `Get-NetAdapter`, `New-NetFirewallRule`, `Register-ScheduledTask` cần kiểm
tra trên máy Windows thật trước khi merge.

## Trước khi mở PR

```bash
bash tools/check.sh
python3 tools/sync-lists.py --check
```

Checklist:

- [ ] `tools/check.sh` xanh (bash, JSON, đồng bộ danh sách, bất biến guard)
- [ ] `windows/tests/selftest.ps1` xanh
- [ ] Không thêm tên miền phổ biến vào danh sách chặn
- [ ] Nếu sửa file được niêm phong: đã chạy lại `harden.sh`
- [ ] Mô tả rõ lý do và cách đã kiểm tra
