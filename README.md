# NSFW Blocker & Privacy Guard

Bộ cấu hình chặn trang web 18+ toàn hệ thống nhiều lớp, có lớp chống xóa/sửa và chế độ cai nghiện — cho **Linux** (Debian, Ubuntu, Linux Mint, Fedora, Arch Linux, openSUSE) và **Windows 10 / 11**.

- Linux: `install.sh` / `lock.sh` / `status.sh` / `uninstall.sh`
- Windows: [`windows/`](windows/README.md) — `install.ps1`, `lock.ps1`, `status.ps1`, `uninstall.ps1`

## Cài đặt nhanh bằng 1 lệnh (Linux)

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
6. **Lớp bảo vệ `nsfw-guard` (chống xóa, chống sửa, chống gỡ lén):**
   - Xem mục riêng bên dưới.

## Lớp bảo vệ `nsfw-guard` — cài đặt

```bash
sudo ./harden.sh          # bật lớp bảo vệ
sudo ./harden.sh --status # xem trạng thái
```

`install.sh` đã tự gọi `harden.sh` ở bước cuối, chạy lại lệnh trên là an toàn (idempotent).

Mỗi file cấu hình quan trọng được **niêm phong** (bản sao + mã băm SHA-256) tại `/var/lib/.nsfw-guard/` và được dựng lại nguyên trạng nếu bị sửa hoặc xóa.

| Thành phần | Vai trò |
|---|---|
| `nsfw-guard.service` | Vòng lặp 5 giây: kiểm tra băm, phục hồi file, bật lại unit/nftables/DNS bị gỡ |
| `nsfw-guard.timer` | Quét dự phòng mỗi 2 phút, sống độc lập với service |
| `/etc/cron.d/nsfw-guard` | Neo thứ ba: khởi động lại service nếu ai đó `systemctl stop` |
| `/var/lib/.nsfw-guard/sealed.tar.gz` | Bản niêm phong đầy đủ, `chmod 600`, `chattr +i` |
| `/usr/lib/.nsfw-guard/.key` | Khóa HMAC ký trạng thái khóa (2 bản) |

Cơ chế chống phá hoại:

- **File bị sửa tay** → phát hiện trong ≤ 5 giây, ghi đè từ bản niêm phong.
- **File bị xóa** → tạo lại y nguyên đường dẫn và nội dung.
- **`chattr -i` rồi sửa** → vòng quét vẫn bắt được và đặt lại `chattr +i`.
- **`systemctl stop`/`disable`** → timer và cron bật lại.
- **`nft flush ruleset`** → ruleset được nạp lại từ `/etc/nftables.conf`.
- **Danh sách DNS bị cắt bớt** → đếm số dòng `local=/`, thiếu thì chạy lại trình cập nhật.
- **Chỉnh đồng hồ lùi để hết hạn sớm** → mốc `MAX_SEEN_EPOCH` chỉ tiến, lùi quá 15 phút bị ghi nhận và cộng 1 ngày phạt (tối đa 7 ngày).
- **Sửa file khóa để đổi `UNLOCK_EPOCH`** → chữ ký HMAC không khớp, bị ghi đè từ bản đã ký.

## An toàn khi cài đặt — cái gì **không** bị đụng

Bộ script này chạm vào DNS, firewall và policy trình duyệt, nên các điểm sau được xử lý để không làm hỏng máy:

- **Không `flush ruleset`.** Tường lửa chỉ dùng một bảng riêng `inet nsfw_guard`, tạo/xóa đúng bảng đó. Docker, libvirt, tailscale, wireguard, fail2ban của bạn giữ nguyên. (Có test: thêm bảng giả lập docker + rule NAT, nạp lại cấu hình 3 lần, bảng và rule vẫn còn.)
- **Không phá dpkg/apt.** `/etc/nftables.conf` là conffile của gói `nftables`, nên `harden.sh` cài hook `/etc/apt/apt.conf.d/99-nsfw-guard-immutable`: trước mỗi thao tác gói thì bỏ `chattr +i`, xong thì khóa lại. Nếu không có hook này, `apt upgrade` sẽ gặp "Operation not permitted" và có thể làm hỏng trạng thái gói.
- **Không để máy mất DNS.** Sau khi cài, `install.sh` kiểm tra dnsmasq có trả lời trên `127.0.0.1` không. Nếu không, nó **tự bật lại** `DNSStubListener` của `systemd-resolved` và reload NetworkManager. `uninstall.sh` cũng gỡ file đó và bật lại stub — trước đây file này bị bỏ sót khi gỡ.
- **Không chặn nhầm tên miền phổ biến.** Danh sách sau khi cài (≈244.000 mục) được đối chiếu: không có `google.com`, `youtube.com`, `facebook.com`, `github.com`, `cloudflare.com`, `wikipedia.org`, `reddit.com`, `microsoft.com`, `apple.com`, `shopee.vn`, `zalo.me`, `vnexpress.net`... TLD trần bị chặn chỉ có 4: `.porn`, `.sex`, `.xxx`, `.adult`.
- **Không tự khóa vĩnh viễn.** Đã mô tả ở mục trên: trần 365 ngày, phạt tối đa 7 ngày, fail-open khi trạng thái hỏng.
- **Không làm chậm máy khi mất mạng.** Trình cập nhật danh sách có khóa `flock` và cooldown 30 phút — mất mạng thì nó không quay vòng tải lại mỗi 5 giây.

Hai thứ vẫn có thể gây khó chịu, nói trước:

- **DNS thượng nguồn bị ép về Cloudflare Family (`1.1.1.3`).** Nếu bạn dùng DNS nội bộ công ty, VPN có split-DNS, hoặc mạng phải qua captive portal, tên miền nội bộ sẽ không phân giải được. Gỡ `configs/networkmanager/15-family-dns.conf` trước khi cài nếu thuộc trường hợp đó.
- **Danh sách adblock (≈80.000 mục) chặn cả tracker.** Vài tính năng của trang web (đăng nhập qua SDK, thanh toán nhúng) có thể hỏng. Đây là lựa chọn của repo, không phải của lớp `nsfw-guard`.

## Chế độ cai nghiện (`lock.sh`)

```bash
sudo ./lock.sh 30            # khóa 30 ngày
sudo ./lock.sh 90 --strict   # thêm: cấm sudo mở shell / chattr / nft / systemctl
```

Khi bật khóa, script in ra **mã khôi phục 16 ký tự** — hãy lưu ở nơi khác. Mã này dùng để thoát khóa sớm hoặc gỡ cài đặt trước hạn.

```bash
sudo nsfw-recovery --status        # xem còn bao lâu
sudo nsfw-recovery --token <ma>    # mở khóa sớm
sudo ./uninstall.sh --token <ma>   # gỡ khi đang khóa
```

Giới hạn an toàn để **không bao giờ tự khóa vĩnh viễn**:

- Phạt tối đa 7 ngày, cộng dồn trên thời gian đã đặt.
- Trần cứng 365 ngày kể từ lúc khóa — quá mốc đó khóa tự mở.
- File trạng thái hỏng/hết chữ ký → **tắt phần khóa** (fail-open), giữ nguyên phần chặn DNS.
- `harden.sh` khi chạy lỗi sẽ để nguyên hệ thống đang chạy, không chặn boot, không đụng mạng.

Giới hạn thật lòng: ai có **quyền root và ngồi trước máy** thì luôn thắng — họ có thể xóa toàn bộ `/var/lib/.nsfw-guard`, sửa kernel, vào live USB. Lớp này không chống được người đó; nó khiến việc phá trở nên **tốn công, lộ liễu và bị phạt thời gian**, đủ để một cú bốc đồng không qua được. Muốn chặn cả root thì cần thiết bị ngoài (router/DNS gia đình) — xem mục DNS thượng nguồn.

## Gỡ cài đặt

```bash
sudo ./uninstall.sh
```

Đang trong thời gian khóa thì cần mã khôi phục:

```bash
sudo ./uninstall.sh --token <ma_khoi_phuc>
```

`uninstall.sh` dừng và gỡ `nsfw-guard`, bỏ `chattr +i`, xóa bản niêm phong, rồi mới gỡ các lớp chặn.

### Windows 10 / 11

Xem hướng dẫn riêng: [`windows/README.md`](windows/README.md).

```powershell
# PowerShell (Run as administrator), trong thư mục windows/
.\install.ps1
.\lock.ps1 -Days 30
.\status.ps1
.\uninstall.ps1
```

Bản Windows dùng Task Scheduler (2 neo độc lập) thay cho systemd, Windows
Firewall thay cho nftables, và registry policy thay cho policy file. Cùng một
mô hình: trạng thái khóa ký HMAC, bản sao dự phòng, chống lùi đồng hồ, phạt
tối đa 7 ngày, trần 365 ngày, fail-open khi trạng thái hỏng.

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
