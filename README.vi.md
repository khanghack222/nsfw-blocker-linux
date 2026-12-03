<div align="center">
  <img src="assets/hero.svg" alt="NSFW Blocker & Privacy Guard" width="100%">
</div>

<h1 align="center">NSFW Blocker &amp; Privacy Guard</h1>

<p align="center">
  <b>Chặn 18+ ở tầng DNS, niêm phong cấu hình, và làm cho việc gỡ ra tốn thời gian thật.</b><br>
  Linux · Windows 10/11 · một lệnh cài · MIT
</p>

<p align="center">
  <a href="https://github.com/khanghack222/nsfw-blocker-linux/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/khanghack222/nsfw-blocker-linux/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="License" src="https://img.shields.io/badge/license-MIT-22c55e?style=flat-square">
  <img alt="Platforms" src="https://img.shields.io/badge/platform-Linux%20%7C%20Windows%2010%2F11-0ea5e9?style=flat-square">
  <a href="https://github.com/khanghack222/nsfw-blocker-linux/stargazers"><img alt="Stars" src="https://img.shields.io/github/stars/khanghack222/nsfw-blocker-linux?style=flat-square&color=f59e0b"></a>
  <a href="README.md"><img alt="English" src="https://img.shields.io/badge/README-English-2563eb?style=flat-square"></a>
</p>

---

Phần lớn bộ lọc nội dung hỏng theo cùng một cách: **cách tắt nó đúng một lệnh.**

Đổi DNS, mở cửa sổ ẩn danh, xóa một dòng trong `/etc/hosts` — xong. Repo này dựng cho kiểu hỏng còn lại: **cú bốc đồng lúc 2 giờ sáng.** Năm lớp chặn, một lớp giám sát dựng lại mọi thứ trong vài giây, và một chế độ khóa mà việc gỡ nó tốn **vài ngày**.

```
Policy trình duyệt  →  DNS  →  firewall  →  search guard     nằm trong
        ↑                                                    nsfw-guard
        └──────── niêm phong · tự phục hồi · phạt thời gian
```

## Cài nhanh

**Linux** — Debian, Ubuntu, Mint, Fedora, Arch, openSUSE:

```bash
curl -fsSL https://raw.githubusercontent.com/khanghack222/nsfw-blocker-linux/main/install.sh | sudo bash
```

**Windows 10 / 11** — PowerShell, Run as administrator:

```powershell
git clone https://github.com/khanghack222/nsfw-blocker-linux.git
cd nsfw-blocker-linux\windows
Set-ExecutionPolicy -Scope Process Bypass -Force
.\install.ps1
```

Kiểm tra máy có chặn đúng như nó nói:

```bash
./status.sh          # Linux
.\status.ps1         # Windows
```

## Vì sao khó gỡ

| Cách phá | Chuyện gì xảy ra |
|---|---|
| Sửa hoặc xóa file cấu hình | Dựng lại từ bản niêm phong SHA-256 trong vài giây (Linux: vòng 5 giây; Windows: task 5 phút) |
| `chattr -i` rồi sửa | Gắn lại thuộc tính, phục hồi file, ghi log vi phạm |
| `systemctl stop` / disable guard | Timer thứ hai và neo cron bật lại |
| `nft flush ruleset` | Nạp lại ruleset từ `/etc/nftables.conf` |
| Cắt bớt danh sách DNS | Đếm số dòng `local=/`, thiếu thì chạy lại trình cập nhật |
| Chỉnh đồng hồ lùi | `MaxSeen` chỉ tiến; lùi quá 15 phút bị ghi nhận và phạt |
| Sửa tay trạng thái khóa | Chữ ký HMAC-SHA256 hỏng, bị thay bằng bản đã ký |
| Xóa key registry (Windows) | Đọc bản sao `lock.replica` trong thư mục niêm phong |
| Xóa scheduled task (Windows) | Mỗi task tạo lại task kia ở lần chạy kế tiếp |

Mỗi lần phá cộng **1 ngày** vào thời hạn khóa, tối đa 7 ngày. Bản thân khóa bị chặn trần **365 ngày** kể từ lúc đặt, và trạng thái hỏng thì **mở khóa** chứ không làm máy kẹt vĩnh viễn.

## Chế độ cai nghiện

```bash
sudo ./lock.sh 30            # khóa 30 ngày, in mã khôi phục 16 ký tự
sudo ./lock.sh 90 --strict   # thêm: cấm sudo mở shell / chattr / nft / systemctl
```

```powershell
.\lock.ps1 -Days 30
```

Ghi mã ra giấy, cất khỏi máy. Đó là đường ra duy nhất trước khi hết hạn:

```bash
sudo nsfw-recovery --status
sudo nsfw-recovery --token <ma>
sudo ./uninstall.sh --token <ma>
```

```powershell
.\lock.ps1 -Status
.\lock.ps1 -Unlock <ma>
.\uninstall.ps1 -Token <ma>
```

Mã được lưu dưới dạng hash trong trạng thái đã ký — xem lại bằng `lock.ps1 -Token` (cần admin), nhưng không thể tự chế mã mới bằng cách sửa file.

## Chặn những gì

<div align="center"><img src="assets/layers.svg" alt="Các lớp bảo vệ" width="100%"></div>

1. **DNS cục bộ** (`dnsmasq`): ~245.000 tên miền NSFW/adblock, các trang 18+ Việt Nam (`vlxx.*`, `sextop1.*`, `phimsex.*`, `viet69.*`, `heovl.*`, `gaigu.*`, `thiendia*`, `hentaivn.*`…), bốn đuôi `.porn/.sex/.xxx/.adult`, và các máy chủ DoH công cộng. Ép SafeSearch cho Google, Bing, DuckDuckGo. Cập nhật hằng tuần bằng systemd timer.
2. **DNS thượng nguồn gia đình**: `1.1.1.3` / `1.0.0.3` cho mọi kết nối Wi-Fi/Ethernet, nên tên miền mới chưa có trong danh sách vẫn bị lọc.
3. **Tường lửa**: chặn DoT (853); chặn DNS trực tiếp (53) ra ngoài, chỉ cho loopback + LAN + resolver gia đình; chặn rò rỉ DNS qua IPv6. Linux dùng bảng riêng `inet nsfw_guard` — **không bao giờ** `flush ruleset`, nên rule của Docker, libvirt, WireGuard, fail2ban còn nguyên.
4. **Policy trình duyệt**: `URLBlocklist` / `WebsiteFilter`, tắt DoH, ép SafeSearch, YouTube Restricted, tắt ẩn danh + lịch sử, tắt Chrome Sync.
5. **Extension search guard** (`declarativeNetRequest`, MV3): 84 rule trên 11 engine (Google, YouTube, Bing, DuckDuckGo, Yahoo, Cốc Cốc, Brave, Ecosia, Startpage, Yandex), chặn truy vấn 18+ bằng `ERR_BLOCKED_BY_CLIENT` **trước khi** request rời trình duyệt — không vào Google My Activity.
6. **`nsfw-guard`**: lớp niêm phong, phục hồi, phạt. Linux dùng systemd + timer + cron; Windows dùng hai scheduled task độc lập.

## Không đụng gì

- **Rule firewall khác của bạn.** Chỉ một bảng riêng, không `flush ruleset`.
- **`apt` / `dpkg`.** `/etc/nftables.conf` là conffile của gói, nên `harden.sh` cài hook APT: bỏ `chattr +i` trước mỗi thao tác gói, khóa lại sau. Thiếu hook này, `apt upgrade` sẽ báo *Operation not permitted*.
- **DNS khi mạng đang hỏng.** Phân giải được kiểm tra **trước** khi đổi và lại **sau** khi đổi; DNS cũ được trả lại tự động nếu DNS mới không trả lời. `uninstall.sh` bật lại stub listener của `systemd-resolved`.
- **Tên miền phổ biến.** Sau khi cài đã đối chiếu: không có `google.com`, `youtube.com`, `facebook.com`, `github.com`, `cloudflare.com`, `wikipedia.org`, `reddit.com`, `microsoft.com`, `shopee.vn`, `vnexpress.net`. Chỉ chặn 4 TLD trần.
- **Máy của bạn, không bao giờ kẹt.** Trần 365 ngày, phạt tối đa 7 ngày, fail-open khi trạng thái hỏng, cooldown 30 phút cho trình cập nhật danh sách.
- **Dữ liệu cá nhân.** Không telemetry, không analytics, không tài khoản; chỉ gọi mạng để tải blocklist công khai.

## Hỏi nhanh

**Có phá VPN công ty / split-DNS không?**
Linux: xóa `configs/networkmanager/15-family-dns.conf` trước khi cài. Windows: `.\install.ps1 -SkipDns` — guard ghi nhớ và không đổi DNS nữa. Lớp chặn vẫn chạy qua hosts + policy trình duyệt.

**Có làm mạng chậm không?**
`dnsmasq` chạy tại máy với cache 4.096 mục, thượng nguồn là Cloudflare. DNS thường nhanh hơn mặc định.

**Docker / libvirt / Tailscale còn chạy không?**
Còn. nftables chỉ đụng một bảng riêng; Windows bỏ qua adapter VPN/ảo khi đổi DNS.

**Quên mã khôi phục thì sao?**
Khóa tự hết hạn (tối đa 365 ngày). Gỡ sớm mà không có mã thì phải can thiệp bằng quyền Administrator/root — đây là giới hạn nói thật: **root tại máy luôn thắng.** Lớp này làm việc phá tốn công, lộ dấu và bị trừ thời gian; nó không phải nhà tù cho admin cứng đầu.

**Có phải spyware không?**
Không tiến trình nào đọc lịch sử duyệt web, không gửi gì đi đâu, không có server. Toàn bộ là shell và PowerShell, đọc được từng dòng.

**Windows 10 có chạy không?**
Có, build 19041+ (2004) và mọi bản Windows 11. Chi tiết, cách gỡ: [`windows/README.md`](windows/README.md).

## Cấu trúc

```text
install.sh, uninstall.sh, status.sh, lock.sh, harden.sh   điểm vào Linux
configs/            dnsmasq, nftables, NetworkManager, policy trình duyệt, guard
chromium-extension/ search guard MV3 (84 rule DNR)
windows/            bản PowerShell: installer, guard, lock, status, uninstall
tools/              sync-lists.py (một nguồn duy nhất), check.sh (CI)
```

Danh sách chặn có **một nguồn duy nhất**: khối `RULES` trong `configs/update-adblock-dns`. Mọi file khác được sinh ra, và CI báo đỏ nếu lệch:

```bash
python3 tools/sync-lists.py --check
bash tools/check.sh
```

## Bằng chứng

Kết quả thật từ một máy đã cài (IP thay đổi theo mạng):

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
=== 3. Thử vượt rào DNS trực tiếp (@8.8.8.8) ===
;; communications error to 8.8.8.8#53: connection refused
```

Danh sách tên miền Việt Nam cho Pi-hole / AdGuard Home / OpenWrt: [khanghack222/vn-blocklist](https://github.com/khanghack222/vn-blocklist).

## Một lưu ý về tài khoản Google

Máy cục bộ không thể xóa dữ liệu đã đồng bộ lên máy chủ Google. Nếu từng dùng Chrome khi đăng nhập, vào <https://myactivity.google.com/activitycontrols> tắt **Hoạt động trên web và ứng dụng** và xóa hoạt động cũ.

---

<div align="center">

**Nếu repo này giữ bạn khỏi một tab xấu lúc 2 giờ sáng, thả một ngôi sao — đó là cách người tiếp theo tìm thấy nó.**

<a href="https://github.com/khanghack222/nsfw-blocker-linux/stargazers"><img src="https://img.shields.io/github/stars/khanghack222/nsfw-blocker-linux?style=for-the-badge&color=f59e0b" alt="Star this repo"></a>

[English](README.md) · [Hướng dẫn Windows](windows/README.md) · [Đóng góp](CONTRIBUTING.md) · [Bảo mật](SECURITY.md) · [MIT](LICENSE)

</div>
