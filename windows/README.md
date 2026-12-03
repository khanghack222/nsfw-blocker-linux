# NSFWGuard cho Windows 10 / 11

Bản Windows của lớp chặn 18+ và lớp chống xóa/sửa (`nsfw-guard`). Không cần
WSL, không cần phần mềm ngoài — chỉ dùng thành phần có sẵn của Windows
(PowerShell 5.1, Task Scheduler, Windows Firewall, Group Policy registry,
file hosts).

## Yêu cầu

- Windows 10 (build 19041+) hoặc Windows 11
- PowerShell 5.1 (có sẵn)
- Quyền Administrator

## Cài đặt

Mở PowerShell **Run as administrator**, `cd` vào thư mục này rồi chạy:

```powershell
Set-ExecutionPolicy -Scope Process Bypass -Force
.\install.ps1
```

Muốn **không đổi DNS** của máy (mạng công ty có split-DNS, VPN nội bộ,
captive portal):

```powershell
.\install.ps1 -SkipDns
```

Lớp chặn vẫn hoạt động qua hosts + policy trình duyệt.

Sau khi cài, khởi động lại Chrome / Edge / Firefox để policy có hiệu lực.

## Cái gì được cài

| Thành phần | Vị trí | Tác dụng |
|---|---|---|
| Danh sách domain | `C:\ProgramData\NSFWGuard\domains.txt` | 114 domain 18+ cụ thể (sinh từ bản Linux) |
| Khối hosts | `C:\Windows\System32\drivers\etc\hosts` | Chỉ thêm/xóa giữa 2 marker `# >>> NSFWGuard >>>` |
| Firewall | rule `NSFWGuard-*` | Chặn DoT 853; chặn DNS trực tiếp ra resolver công cộng **chỉ khi** DNS đang là DNS gia đình |
| DNS | adapter đang hoạt động | `1.1.1.3`, `1.0.0.3` — có kiểm tra mạng trước và sau, tự trả lại DNS cũ nếu hỏng |
| DoH | `HKLM\SYSTEM\...\Dnscache\Parameters` | Tắt DoH tự động của Windows |
| Chrome/Edge/Brave/Chromium | `HKLM\SOFTWARE\Policies\...` | `URLBlocklist`, SafeSearch, YouTube Restricted, tắt Incognito/Sync/lịch sử |
| Firefox | `%ProgramFiles%\Mozilla Firefox\distribution\policies.json` | `WebsiteFilter`, tắt DoH, xóa dữ liệu khi thoát |
| Guard | `C:\Windows\System32\NSFWGuard\` | Script + bản đóng dấu (seal) + manifest SHA-256 |
| Task | `NSFWGuardGuard`, `NSFWGuardGuardAlt` | 2 neo độc lập, chạy bằng SYSTEM |

## Chống xóa / sửa

- **2 scheduled task độc lập**: `NSFWGuardGuard` chạy khi khởi động + mỗi 5 phút;
  `NSFWGuardGuardAlt` chạy khi đăng nhập + mỗi 15 phút. Mỗi task tự kiểm tra và
  tạo lại task kia nếu bị xóa.
- **Tự phục hồi script**: mỗi lần chạy, guard so SHA-256 của `Guard.ps1` và
  `Common.ps1` với `seal\manifest.json`; lệch thì chép lại từ `seal\`.
- **Tự phục hồi cấu hình**: hosts, firewall, DNS, policy trình duyệt, task —
  cái nào bị gỡ thì cài lại, ghi log, và tính 1 vi phạm.
- **Trạng thái khóa có chữ ký**: HMAC-SHA256 với khóa 32 byte ngẫu nhiên trong
  registry. Sửa tay `LockState` là chữ ký hỏng.
- **Bản sao trạng thái**: `lock.replica` trong thư mục đóng dấu; xóa registry
  vẫn đọc được bản sao.
- **Chống lùi đồng hồ**: `MaxSeen` chỉ tiến; lùi quá 15 phút thì lấy mốc cao
  nhất đã thấy (và hỏi giờ mạng khi cần).
- **Phạt khi phá**: mỗi vi phạm +1 ngày, tối đa 7 ngày, cooldown 5 phút giữa
  các lần phạt.

## Khóa cai nghiện

```powershell
.\lock.ps1 -Days 30      # khóa 30 ngày, in token 16 ký tự
.\lock.ps1 -Status       # còn bao lâu, bao nhiêu vi phạm
.\lock.ps1 -Token        # xem lại token (cần admin)
.\lock.ps1 -Unlock ABC2DEF3GHJ4KLMN
```

Token chỉ hiện **một lần** lúc khóa và được lưu để xem lại bằng `-Token`.
Ghi ra giấy ngay.

## Trạng thái

```powershell
.\status.ps1
.\status.ps1 -Json
```

Kiểm tra: cài đặt, hosts, firewall, task, DNS, sức khỏe phân giải, khóa,
lần chạy cuối, log 8 dòng gần nhất. Nếu guard không chạy trong 20 phút,
status báo đỏ.

## Gỡ cài đặt

```powershell
.\uninstall.ps1             # hỏi xác nhận
.\uninstall.ps1 -Yes        # không hỏi
.\uninstall.ps1 -Token XXXX # bắt buộc khi đang bị khóa
```

Gỡ đúng những gì đã thêm: khối hosts (giữ nguyên mọi dòng khác), rule firewall,
policy trình duyệt, task, registry, DNS trả từ `dns-backup.json`.

## An toàn — cái gì **không** bị đụng

- **Không ghi đè hosts của bạn.** Chỉ thêm/xóa giữa 2 marker. Bản gốc được sao
  lưu một lần vào `C:\ProgramData\NSFWGuard\hosts.backup`.
- **Không đổi DNS khi mạng đang hỏng.** Trước khi đổi, guard phân giải
  `example.com`/`www.iana.org`; sau khi đổi, kiểm tra lại. Không phân giải được
  thì trả DNS cũ ngay.
- **Không đụng adapter VPN / Hyper-V / VMware / VirtualBox / Bluetooth.**
  Danh sách loại trừ nằm trong `Get-DnsTargetAdapters`.
- **Không chặn resolver công cộng khi DNS không phải DNS gia đình.** Nếu bạn
  dùng DNS nội bộ công ty, rule chặn 53 ra ngoài không được tạo — tránh mất
  phân giải.
- **Không restart adapter, không đụng dịch vụ mạng, không đụng boot.**
- **Fail-open khi trạng thái khóa hỏng.** Chữ ký sai = bỏ khóa, không bao giờ
  kẹt vĩnh viễn. Trần khóa 365 ngày, phạt tối đa 7 ngày.
- **Không đụng file hệ thống nào khác.** Không `takeown`, không `icacls` lên
  thư mục hệ thống, không sửa quyền của hosts.

## Giới hạn — nói thẳng

- **Administrator trên máy luôn thắng.** Người có quyền admin có thể tắt task,
  xóa `C:\Windows\System32\NSFWGuard`, sửa registry. Guard chỉ làm việc đó tốn
  thời gian và để lại dấu vết, không chống được admin.
- **Safe mode / boot USB** bỏ qua toàn bộ.
- **Bản sao lưu `hosts.backup`** cho phép đối chiếu, không tự khôi phục —
  tránh ghi đè thay đổi hợp lệ của bạn.
- **Antivirus** có thể cảnh báo vì có scheduled task + sửa hosts; đây là hành
  vi bình thường của một công cụ chặn nội dung.

## Cấu trúc

```
windows/
├── install.ps1
├── uninstall.ps1
├── lock.ps1
├── status.ps1
├── Guard.ps1              # vòng lặp giám sát (Task Scheduler gọi)
├── lib/Common.ps1         # hosts, DNS, firewall, policy, ký trạng thái, task
└── config/domains.txt     # 114 domain, sinh từ bản Linux
```

## Kiểm thử

```powershell
pwsh -NoProfile -File windows\tests\selftest.ps1
```

Self-test chạy trong thư mục tạm với backend file — không chạm registry, hosts,
DNS hay firewall thật. Nó kiểm tra: ký/đọc trạng thái, sửa state → fail-open,
bản sao dự phòng, phạt +1 ngày, cooldown, trần phạt 7 ngày, trần khóa 365 ngày,
hết hạn → mở, lùi đồng hồ → chặn, hosts giữ nguyên dòng người dùng, idempotent,
gỡ sạch marker, lọc danh sách, hash token.

Danh sách domain sinh từ `configs/update-adblock-dns` bằng
`python3 tools/sync-lists.py` (nguồn duy nhất); `tools/check.sh` kiểm tra ba
file luôn đồng bộ.

## Kiểm thử đã chạy trong repo

- Parse toàn bộ `.ps1` bằng parser PowerShell 7.4 — sạch (CI cũng chạy).
- `windows/tests/selftest.ps1` — **toàn bộ pass**.
- `tools/check.sh` — bash, JSON, đồng bộ danh sách, bất biến guard, link — pass.

Chưa chạy được trên máy Windows thật trong môi trường này: phần gọi
`Get-NetAdapter`, `New-NetFirewallRule`, `Register-ScheduledTask`,
`Set-DnsClientServerAddress` cần Windows để kiểm chứng. Chạy `.\status.ps1`
sau khi cài để xác nhận từng lớp.
