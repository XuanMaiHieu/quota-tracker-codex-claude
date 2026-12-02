# Quản lý tài khoản Codex

Codex Meter dùng [codex-auth](https://github.com/loongphy/codex-auth) để quản lý các lần đăng nhập Codex có trên máy. Đây là tool local: mỗi account có một snapshot đăng nhập riêng, còn account đang dùng được chép vào `~/.codex/auth.json`.

## Cài codex-auth

```bash
npm i -g @loongphy/codex-auth
```

Mở **Settings → Codex Accounts** sau khi cài. App tự tìm binary native trong npm/nvm, các thư mục Homebrew/local phổ biến, hoặc `codex-auth` trong `PATH`. Nếu chưa tìm được, tab và popup sẽ hiện đúng lệnh cài ở trên.

Các lệnh CLI tương đương:

```bash
codex-auth list
codex-auth login
codex-auth alias set <account_key> <ten>
codex-auth switch <account_key>
codex-auth remove <account_key>
codex-auth -
```

`account_key` là selector ổn định; đừng dùng số thứ tự dòng khi viết script. `codex-auth -` quay về account trước đó.

## Các nút trong app

- **Sign in with ChatGPT** chạy `codex-auth login`, mở OAuth trên `localhost:1455`, rồi lấy account mới active. Có thể nhập Name trước để app chạy `alias set`; bật **Use device code** nếu cần device-auth. Khi browser không tự mở, bấm **Open login page**. Login tối đa 10 phút và có nút Cancel.
- **Switch** chạy `codex-auth switch <account_key> --json --no-restart-daemon`.
- **Rename** chạy `alias set`; **Clear alias** chạy `alias clear`.
- **Remove** chạy `codex-auth remove <account_key> --json`. App hỏi lại trước khi xóa snapshot đã lưu trên máy.

Sau mỗi thay đổi, app đọc lại registry local, cập nhật account hiện tại rồi restart `codex app-server` của chính Codex Meter nếu nó đang mang account cũ; quota được fetch ngay. Cờ `--no-restart-daemon` rất quan trọng: app không restart daemon/App session Codex của bạn. Những session đó vẫn giữ account cũ cho đến khi tự restart.

Không nên đăng nhập cùng một account ở máy/server khác cùng lúc: OpenAI có thể rotate refresh token và làm lần đăng nhập cũ hết hiệu lực.

## File state và khắc phục sự cố

State của codex-auth nằm trong `~/.codex/accounts/`: `registry.json`, các snapshot account và backup. Nếu có `CODEX_HOME`, cả Codex Meter lẫn codex-auth dùng home đó thay vì `~/.codex`.

- **Không tìm thấy codex-auth:** chạy `npm i -g @loongphy/codex-auth`, sau đó mở lại Settings hoặc bấm Refresh. Với GUI mở từ Finder, binary native npm là lựa chọn đáng tin cậy nhất.
- **Login đứng ở port 1455:** kiểm tra browser có mở trang OpenAI, tắt tiến trình đang chiếm port rồi thử lại; có thể dùng device code. Nút Cancel chỉ dừng login, không xóa account cũ.
- **Registry do tool khác tạo:** `schema_version: 1` trong `list --json` là version của JSON API, không phải format `registry.json`. Nếu registry lạ/phiên bản mới hơn báo `UnsupportedRegistryVersion`, đóng Codex trước, chuyển `~/.codex/accounts` sang chỗ khác để backup, rồi đăng nhập/import lại bằng codex-auth. Không xóa vội nếu còn cần các snapshot cũ.

`list --skip-api` mà app dùng chỉ đọc state/cache local; phần trăm 5H/W hiển thị trong tab là snapshot cache cuối cùng, không phải một API refresh mới.
