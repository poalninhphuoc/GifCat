# GitCat

*A macOS app that downloads videos, turns them into GIFs and Telegram video stickers. The interface is available in English and Vietnamese. See [Install](#cài-đặt).*

App macOS để tải video, chuyển thành GIF, làm video sticker và đẩy lên gói sticker Telegram của bạn.

> GitCat không liên quan đến Git, và không phải sản phẩm chính thức của X hay Telegram.

## Tính năng

- Dán link bài đăng X hoặc link `.mp4` để tải, hoặc kéo video mp4 vào cửa sổ.
- Chuyển video thành GIF, tự giảm cho đến khi vừa dung lượng tối đa đã chọn.
- Làm video sticker đúng chuẩn Telegram (WEBM VP9, cạnh dài 512px, tối đa 3 giây, 256KB).
- Tự chọn đoạn và khung hình cần cắt.
- Đẩy sticker lên gói Telegram, có chế độ quẹt để duyệt nhanh.
- Lọc, tìm, phát hiện video trùng; xoá thì vào Thùng rác.
- Giao diện tiếng Việt và tiếng Anh, theo ngôn ngữ của máy.
- Có sẵn vài GIF mèo mẫu ở lần mở đầu tiên, xoá được như ảnh thường.

## Yêu cầu

- macOS 26 trở lên. **Chưa có bản Windows.**
- ffmpeg: `brew install ffmpeg`

## Cài đặt

Tải `GitCat.zip` ở mục **Releases**, giải nén rồi kéo `GitCat.app` vào `Applications`.

App chưa được Apple công chứng (notarize), nên lần đầu macOS sẽ chặn. Vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật** và chọn **Vẫn mở**.

### Tự build

Cần Xcode hoặc Command Line Tools bản có SDK macOS 26 (`xcode-select --install`).

```bash
./app/build.sh
```

Lệnh này tạo `GitCat.app` ở thư mục gốc. Kéo vào `Applications` nếu muốn.

## Cài bot Telegram

1. Tạo bot ở [@BotFather](https://t.me/BotFather) và lấy token.
2. Trong app, mở **Cài đặt Telegram** (`⌘,`), dán token.
3. Nhắn `/start` cho bot, rồi bấm **Lấy ID**.

Token được lưu trong Keychain của máy, không ghi ra file.

## Dữ liệu lưu ở đâu

Mặc định ở `~/Pictures/GitCat`:

| Mục | Nội dung |
| --- | --- |
| `mp4/` | Video gốc |
| `gif/` | GIF |
| `sticker/` | Video sticker `.webm` |
| `gitcat.db` | Sổ theo dõi sticker đã đẩy |

Nếu đã có `gitcat.db` cạnh app hoặc trong `~/gitCat` (cách lưu cũ) thì app dùng tiếp thư mục đó.

## Dùng bằng dòng lệnh

Hai script làm việc trên `mp4/`, `gif/`, `sticker/` trong thư mục chứa chúng, hoặc trong `GITCAT_DIR`:

```bash
GITCAT_DIR=~/Pictures/GitCat ./mp42gif.sh
```

```bash
GITCAT_DIR=~/Pictures/GitCat ./sticker.sh gif/ten.gif
```

## Lưu ý khi dùng

Bạn tự chịu trách nhiệm về nội dung mình tải và chia sẻ. Hãy tôn trọng quyền của người đăng và điều khoản của X, Telegram. Tính năng tải từ X có thể ngừng hoạt động khi X thay đổi.

## Phát hành bản mới

Đẩy một tag dạng `v1.0.0` lên GitHub. Actions sẽ tự build và đăng `GitCat.zip` lên Releases.

## Giấy phép

[MIT](LICENSE) áp dụng cho mã nguồn. GIF mẫu trong `app/samples/` và icon thuộc về tác giả gốc, không theo giấy phép này.
