# Security Policy

## Phạm vi

Repo cấu hình chặn nội dung 18+ ở nhiều lớp:

- **Linux:** DNS cục bộ (`dnsmasq`), firewall (`nftables`), policy trình duyệt,
  extension tìm kiếm, và lớp chống xóa/sửa `nsfw-guard` (systemd + cron).
- **Windows 10/11:** file `hosts`, Windows Firewall, registry policy, policy
  Firefox, và lớp giám sát qua Task Scheduler (`windows/`).

## Báo lỗi bảo mật hoặc chặn nhầm

Mở GitHub Issue kèm:

- hệ điều hành + phiên bản
- tên miền bị chặn nhầm **nếu không phải trang 18+** (đừng dán lịch sử duyệt web)
- cách tái hiện, log liên quan

Không dán token khôi phục, khóa HMAC, hay thông tin cá nhân vào Issue.

## Giới hạn đã biết (không phải lỗ hổng)

- Người có **root / Administrator và quyền truy cập vật lý** luôn có thể gỡ lớp
  bảo vệ: sửa kernel, vào safe mode, boot USB, tắt task, xóa file. Guard chỉ làm
  việc đó tốn công, lộ dấu và bị phạt thời gian.
- Chặn ở tầng máy không bảo vệ được khi dùng mạng ngoài (4G, DNS của router
  khác). Muốn chặn cả thiết bị khác: đặt DNS lọc ở router hoặc dùng DNS gia đình
  (`1.1.1.3`).
- Lớp chặn có thể làm hỏng vài tính năng nhúng của trang web (đăng nhập qua SDK
  quảng cáo, thanh toán nhúng) do danh sách adblock — đây là đánh đổi đã ghi
  trong README.
- Token khôi phục lưu trên máy để tránh tự khóa vĩnh viễn; ai có quyền admin
  đọc được nó. Đây là lựa chọn có chủ đích.
