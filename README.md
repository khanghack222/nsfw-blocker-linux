# NSFW Blocker & Privacy Guard for Linux

Bộ cấu hình chặn trang web 18+ toàn hệ thống nhiều lớp cho Linux (Debian, Ubuntu, Linux Mint, Fedora, Arch Linux, openSUSE), chống lách DNS, chặn truy vấn tìm kiếm 18+ ngay trong trình duyệt và tắt lưu lịch sử duyệt web cục bộ.

## Cài đặt nhanh bằng 1 lệnh

```bash
curl -fsSL https://raw.githubusercontent.com/khanghack222/nsfw-blocker-linux/main/install.sh | sudo bash
```

Hoặc clone repo về máy:

```bash
git clone https://github.com/khanghack222/nsfw-blocker-linux.git
cd nsfw-blocker-linux
sudo ./install.sh
./status.sh
```

## Các lớp bảo vệ

1. **DNS cục bộ (`dnsmasq` + HaGeZi NSFW + tên miền Việt Nam):**
   - Chặn >100.000 tên miền 18+ quốc tế (`99-hagezi-nsfw.conf`), các trang/gương 18+ Việt Nam (`vlxx.*`, `sextop1.*`, `phimsex.*`, `viet69.*`, `heovl.*`, `gaigu.*`, `thiendia*`, `lauxanh.*`, `hentaivn.*`, `lxhentai.*`, `sayhentai.*`...) và toàn bộ đuôi miền `.porn`, `.sex`, `.xxx`, `.adult`.
   - Chặn các máy chủ DNS-over-HTTPS (`dns.google`, `cloudflare-dns.com`, `mozilla.cloudflare-dns.com`...).
   - Ép SafeSearch qua DNS cho `Google`, `Bing`, `DuckDuckGo`.
   - Tự động cập nhật hàng tuần qua `adblock-dns-update.timer`.
2. **DNS gia đình thượng nguồn (`NetworkManager` + Cloudflare for Families):**
   - Ép dùng `1.1.1.3` và `1.0.0.3` cho mọi kết nối Wi-Fi/Ethernet (`15-family-dns.conf`), chặn cả tên miền 18+ mới chưa có trong danh sách cục bộ.
3. **Tường lửa chống vượt rào (`nftables`):**
   - Chặn kết nối ra cổng DoT (`853`), chặn truy vấn DNS trực tiếp ra ngoài cổng `53` (chỉ cho phép loopback, LAN nội bộ và `1.1.1.3` / `1.0.0.3`), chặn rò rỉ DNS IPv6.
4. **Chính sách trình duyệt (`Chromium`, `Google Chrome`, `Brave`, `Firefox`):**
   - Tắt DoH, ép SafeSearch, chặn tên miền 18+ (`URLBlocklist` / `WebsiteFilter`).
   - Tắt lưu lịch sử duyệt web cục bộ (`SavingBrowserHistoryDisabled: true`, tự dọn khi thoát, tắt Chrome Sync).
5. **Tiện ích `NSFW Search Guard` (MV3 `declarativeNetRequest`):**
   - Chặn truy vấn tìm kiếm từ khóa 18+ trên Google, YouTube, Bing, DuckDuckGo, Yahoo, Cốc Cốc ngay tại trình duyệt (`ERR_BLOCKED_BY_CLIENT`) **trước khi gửi request ra mạng**, giúp tránh lưu truy vấn lên Google My Activity.

## Gỡ cài đặt

```bash
sudo ./uninstall.sh
```

## Kết quả kiểm tra thực tế (`./status.sh`)

```text
=== 1. Dịch vụ hệ thống ===
  NetworkManager:              active
  nftables:                    active
  adblock-dns-update.timer:    active
=== 2. Kiểm tra DNS 18+ & SafeSearch (@127.0.0.1) ===
  pornhub.com          -> NXDOMAIN
  xvideos.com          -> NXDOMAIN
  vlxx.dev             -> NXDOMAIN
  test.porn            -> NXDOMAIN
  dns.google           -> NXDOMAIN
  www.google.com       -> NOERROR    216.239.38.120
  youtube.com          -> NOERROR    142.250.199.238
=== 3. Kiểm tra chống vượt rào DNS trực tiếp (@8.8.8.8) ===
;; communications error to 8.8.8.8#53: connection refused
```

- Khi tìm kiếm từ khóa 18+ trên Google/YouTube trong Chromium: trả về **`ERR_BLOCKED_BY_CLIENT`** trước khi gửi request ra mạng.
- Xem thêm bộ danh sách chặn tên miền Việt Nam dùng cho Pi-hole / AdGuard Home / OpenWrt: [khanghack222/vn-blocklist](https://github.com/khanghack222/vn-blocklist).

## Lưu ý về tài khoản Google / Gmail

Chính sách trên máy Linux không thể tự xóa dữ liệu đã đồng bộ sẵn trên máy chủ Google. Nếu trước đó có đồng bộ qua tài khoản Gmail, hãy vào `https://myactivity.google.com/activitycontrols` để tắt **Hoạt động trên web và ứng dụng** (*Web & App Activity*) và xóa hoạt động cũ nếu cần.
