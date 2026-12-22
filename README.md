# GifCat

**Tiếng Việt** · [English](README.en.md)

App macOS để tải video, chuyển thành GIF, làm video sticker và đẩy lên gói sticker Telegram của bạn.

> GifCat không phải sản phẩm chính thức của X hay Telegram.

| Sáng | Tối |
| --- | --- |
| ![GifCat giao diện sáng](docs/vi-light.png) | ![GifCat giao diện tối](docs/vi-dark.png) |

## Tính năng

- Dán link bài đăng X hoặc link `.mp4` để tải, hoặc kéo video mp4 vào cửa sổ.
- Chuyển video thành GIF, tự giảm cho đến khi vừa dung lượng tối đa đã chọn.
- Làm video sticker đúng chuẩn Telegram (WEBM VP9, cạnh dài 512px, tối đa 3 giây, 256KB).
- Quản lý gói sticker: tạo, đổi tên, xoá gói; gỡ, đổi emoji, đưa sticker lên đầu.
- Tự chọn đoạn và khung hình cần cắt.
- Đẩy sticker lên gói Telegram, có chế độ quẹt để duyệt nhanh.
- Xem video ngay trong app, dạng lưới hoặc danh sách; kéo một hay nhiều file sang app khác.
- Khu ẩn mở bằng mật khẩu hoặc Touch ID: mã hoá file, hoặc chỉ ẩn trong app.
- Hàng đợi tải nhiều link; dán và thả nhanh ở tai thỏ hoặc menu bar.
- Xem và dọn dung lượng, sao lưu và khôi phục cả thư viện.
- Lọc, tìm, phát hiện video trùng và GIF nghi trùng (cùng clip khác cỡ hoặc bị cắt ngắn); xoá thì vào Thùng rác.
- Giao diện tiếng Việt và tiếng Anh, theo ngôn ngữ của máy.
- Có sẵn vài GIF mèo mẫu ở lần mở đầu tiên, xoá được như ảnh thường.

## Yêu cầu

- macOS 26 trở lên. **Chưa có bản Windows.**
- ffmpeg: `brew install ffmpeg`

## Cài đặt

Tải `GifCat.zip` ở mục **Releases**, giải nén rồi kéo `GifCat.app` vào `Applications`.

App chưa được Apple công chứng (notarize), nên lần đầu macOS sẽ chặn. Vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật** và chọn **Vẫn mở**.

### Tự build

Cần Xcode hoặc Command Line Tools bản có SDK macOS 26 (`xcode-select --install`).

```bash
./app/build.sh
```

Lệnh này tạo `GifCat.app` ở thư mục gốc. Kéo vào `Applications` nếu muốn.

## Cài bot Telegram

1. Tạo bot ở [@BotFather](https://t.me/BotFather) và lấy token.
2. Trong app, mở **Cài đặt** (`⌘,`), dán token.
3. Nhắn `/start` cho bot, rồi bấm **Lấy ID**.

Token được lưu trong Keychain của máy, không ghi ra file.

## Dữ liệu lưu ở đâu

Mặc định ở `~/Pictures/GifCat`:

| Mục | Nội dung |
| --- | --- |
| `mp4/` | Video gốc |
| `gif/` | GIF |
| `sticker/` | Video sticker `.webm` |
| `img/` | Ảnh gốc của GIF làm từ ảnh tĩnh |
| `vault/` | Khu ẩn, phần đã mã hoá |
| `.hidden/` | Khu ẩn, phần chỉ ẩn trong app (file để nguyên) |
| `gitcat.db` | Sổ theo dõi sticker đã đẩy |

Nếu đã có `gitcat.db` cạnh app hoặc trong `~/gitCat` (cách lưu cũ) thì app dùng tiếp thư mục đó.

### Khu ẩn

- File mã hoá bằng AES-GCM. Khoá được bảo vệ bằng mật khẩu (PBKDF2), mã khôi phục, và Touch ID qua Secure Enclave nếu bật.
- **Mất cả mật khẩu lẫn mã khôi phục thì không ai lấy lại được file đã mã hoá.** Mục chỉ ẩn thì vẫn nằm trong `.hidden/`.
- Bản cũ trong Time Machine, sticker đã đẩy lên Telegram và file đã chép đi nơi khác không bị ảnh hưởng.
- Khi kéo file ra khỏi khu ẩn, app tạo một bản tạm chưa mã hoá, xoá khi khoá hoặc mở lại app.

## Dùng bằng dòng lệnh

Hai script làm việc trên `mp4/`, `gif/`, `sticker/` trong thư mục chứa chúng, hoặc trong `GIFCAT_DIR`:

```bash
GIFCAT_DIR=~/Pictures/GifCat ./mp42gif.sh
```

```bash
GIFCAT_DIR=~/Pictures/GifCat ./sticker.sh gif/ten.gif
```

## Lưu ý khi dùng

Bạn tự chịu trách nhiệm về nội dung mình tải và chia sẻ. Hãy tôn trọng quyền của người đăng và điều khoản của X, Telegram. Tính năng tải từ X có thể ngừng hoạt động khi X thay đổi.

## Kiểm tra

```bash
./tests/run.sh
```

GitHub Actions tự chạy lệnh này và build thử mỗi lần đẩy code.

## Phát hành bản mới

Đẩy một tag dạng `v1.0.0` lên GitHub. Actions sẽ tự build và đăng `GifCat.zip` lên Releases.

## Giấy phép

[MIT](LICENSE) áp dụng cho mã nguồn. GIF mẫu trong `app/samples/` và icon thuộc về tác giả gốc, không theo giấy phép này.
