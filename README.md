# HA Music

Player macOS siêu nhẹ cho [Music Assistant](https://www.music-assistant.io). Viết bằng Swift, không kèm trình duyệt hay thư viện ngoài.

![Trang playlist và hàng đợi](docs/screenshots/playlist.png)

| Đang phát, nền theo màu bìa | Menu chuột phải |
| --- | --- |
| ![Màn Đang phát](docs/screenshots/now-playing.png) | ![Menu chuột phải](docs/screenshots/menu.png) |

| Mini player nổi | Khi rê chuột vào | Trên menu bar |
| --- | --- | --- |
| <img src="docs/screenshots/mini-cover.png" width="240" alt="Mini player chỉ có bìa và tên bài"> | <img src="docs/screenshots/mini-hover.png" width="240" alt="Mini player hiện nút điều khiển"> | <img src="docs/screenshots/mini-player.png" width="260" alt="Player nhỏ trên menu bar"> |

Ảnh chụp với nhạc và bìa giả.

## Tính năng

- Phát ngay trên Mac, hoặc điều khiển bất kỳ loa nào của Music Assistant
- Mini player nổi trên mọi cửa sổ: bấm nút ở góc trên bên phải. Bình thường chỉ hiện bìa và tên bài, rê chuột vào mới hiện nút
- Thích / bỏ thích bài hát, album, nghệ sĩ, playlist ở mọi nơi
- Thư viện, tìm kiếm, mở nghệ sĩ và album của bài
- Bài không có trong thư viện thì tự tìm tiếp trên YouTube Music (cần nối trong Music Assistant, tài khoản Premium), hoặc mở kết quả trên youtube.com
- Quản lý playlist: tạo, đổi tên, xoá, thêm bài hoặc cả album; chọn nhiều bài để bỏ hoặc chép sang playlist khác, kéo để sắp xếp
- Xoá bài hát và playlist không muốn nghe, quét lại thư viện không quay về; khôi phục được
- Phím media trên bàn phím, tai nghe và Control Center điều khiển được cả khi đang ở app khác
- Máy chưa phát gì, bấm Play là HA Music phát thay vì mở Apple Music. Bật **HA Music → Phím Play mở HA Music** để dùng được cả khi app đã thoát
- Lọc theo thể loại, sắp xếp theo tên, mới thêm, mới nghe, nghe nhiều; app nhớ lựa chọn của từng trang
- Quét bài mới tải ngay trong app, app cũng tự quét nguồn file khi mở hoặc quay lại; cột ngày thêm và lần nghe gần nhất
- Trang Radio phát nhanh: các bộ nhạc dựng từ thư viện theo thói quen nghe, thể loại, nghệ sĩ, đổi mới mỗi ngày
- Radio theo bài, album, nghệ sĩ, playlist hay thể loại; app nhớ các radio vừa tạo, lưu lại được trong mục Radio; danh sách bài cùng style với bài đang phát; hết hàng đợi thì tự phát tiếp
- Playlist có ảnh minh hoạ, chia nhóm: của tôi, đã lưu từ dịch vụ, mặc định (có ổ khoá, không xoá được)
- Icon chất lượng: vòng sóng viền là Lossless, vàng đặc là Hi-Res, rê chuột để xem định dạng
- Hàng đợi (cả trong màn Đang phát), lưu thành playlist, chuyển nhạc sang loa khác, tua, trộn bài, lặp lại, âm lượng, chọn loa
- Menu, hộp thoại, nút và thanh bên tự vẽ, dùng được bằng phím mũi tên, Return, Esc
- Giao diện kính trong suốt của macOS 26+, nền và quầng sáng lấy màu từ bìa đang phát, màn Đang phát phủ kín cửa sổ
- Tự tìm Music Assistant và Home Assistant trong mạng nhà, đăng nhập bằng Home Assistant
- Player nhỏ trên menu bar; đóng cửa sổ chính thì app giải phóng giao diện
- Sửa giao diện bằng file JSON, không cần build lại

## Phát trên máy này

Bấm tên loa ở góc phải thanh phát rồi chọn **Máy này**. Lần đầu dùng, app tự chọn sẵn nếu không có loa nào đang phát. Với các thiết bị khác, Mac hiện ra như một loa tên "<tên máy> (HA Music)", chừng nào app còn mở.

Nhạc đi từ server tới Mac bằng PCM 24-bit không nén, đúng tần số gốc của bài, từ 44,1 đến 192 kHz. Để giữ chất lượng cao nhất:

- Để âm lượng trong app ở 100% rồi chỉnh ở loa hoặc hệ thống.
- Đặt tần số của loa trong Audio MIDI Setup khớp với nhạc hay nghe, nếu không macOS sẽ đổi tần số ở bước cuối.
- Tắt cân bằng âm lượng (volume normalization) của loa này trong Music Assistant.
- Bài Hi-Res nằm sau một bài 44,1 kHz trong hàng đợi bị server giữ ở 44,1 kHz; bấm phát thẳng bài đó thì đủ tần số.

Nguồn nén sẵn như YouTube Music thì chất lượng vẫn là của nguồn đó. Đường truyền tốn khoảng 2 đến 9 Mbit/s, nên hợp với mạng nhà hơn là 4G.

## Nhạc cùng style

Gợi ý lấy từ hai nơi: thể loại gắn trên bài trong thư viện, rồi tới nguồn nhạc của bài đó (YouTube Music, Spotify, Deezer, Apple Music, SoundCloud…). HA Music không tự nghe để đoán thể loại.

- **Gắn thể loại:** bấm chuột phải vào bài, chọn **Gắn thể loại…** rồi gõ, ví dụ Drill. Làm trên album hay playlist thì gắn cho mọi bài bên trong. Nhãn lưu trên Music Assistant, không mất khi quét lại thư viện và mọi thiết bị đều thấy. Cần tài khoản có quyền quản lý thư viện; bài chưa có trong thư viện sẽ được lưu vào.
- **Xoá bài, playlist:** bấm chuột phải rồi chọn **Xoá…**. Playlist tạo trong Music Assistant bị xoá hẳn. Bài hát và playlist từ file hay dịch vụ nhạc thì app không xoá được bản gốc, nên đánh dấu "không thích" trên server (với YouTube Music, dấu này được gửi lên cả tài khoản của bạn) và ẩn đi; lấy lại trong menu lọc, mục **Đã xoá**. App khác vẫn thấy chúng, và playlist mặc định như 500 Random tracks vẫn có thể phát trúng.
- **Xoá cả file trên ổ mạng:** vào menu **HA Music → Ổ nhạc trên mạng…**, chọn đúng thư mục mà Music Assistant đang đọc (ví dụ thư mục chia sẻ của NAS đã mở trong Finder). App so với thư viện, không khớp thì không nhận. Từ đó hộp xoá bài hiện đường dẫn file và nút **Xoá cả file**: xoá hẳn file nhạc cùng ảnh bìa, lời, file nfo cùng tên, app không khôi phục được.
- **Mở trên YouTube:** bấm chuột phải vào bài, hoặc `⇧⌘Y` cho bài đang phát. Bài tải bằng yt-dlp có lưu link trong thẻ comment thì mở đúng video. Nếu có công cụ tự tải nhạc đã thích, hãy bỏ thích ở đây trước khi xoá, kẻo bài bị tải lại.
- **Lưu radio:** bấm chuột phải, chọn **Lưu radio**, hoặc bấm **Lưu radio theo thể loại** trong mục Radio. Radio đã lưu dùng được trên mọi thiết bị; radio chỉ bấm phát thì app này nhớ 12 lần gần nhất.

- **Radio:** bấm chuột phải vào bài, hoặc `⇧⌘R` cho bài đang phát. Bài đang nghe không bị ngắt, server tự nối bài mới mãi.
- **Cùng style:** thẻ cạnh Hàng đợi, đổi theo bài đang phát.
- **Tự phát tiếp:** nút `…` ở Hàng đợi. Không có bài tương tự thì server lấy bài trong thư viện.

## Cài đặt

Cần macOS 26 trở lên. Máy Apple Silicon thì tải DMG ở [Releases](https://github.com/leolionart/ha-music/releases/latest), kéo HA Music vào Applications. App chưa được Apple công chứng nên macOS chặn lần mở đầu: vào **System Settings → Privacy & Security**, chọn **Open Anyway**.

Các bản sau cập nhật ngay trong app: app hỏi GitHub lúc mở và mỗi ngày một lần, có bản mới thì hiện nút ở cuối thanh bên. Muốn hỏi ngay thì vào menu **HA Music → Kiểm tra bản mới…**. Lần đầu chuyển sang bản tải từ GitHub, macOS hỏi quyền đọc Keychain; chọn **Always Allow**.

Tự build thì cần Xcode hoặc Command Line Tools có SDK 26:

```shell
git clone https://github.com/leolionart/ha-music.git
cd ha-music
./scripts/build-app.sh --install
```

Lần đầu mở, cho phép HA Music truy cập mạng cục bộ. App quét LAN, chọn sẵn Music Assistant chạy cùng máy với Home Assistant; bấm **Đăng nhập bằng Home Assistant**, đăng nhập trên trình duyệt rồi quay lại app. Không quét thấy thì nhập địa chỉ bằng tay.

Địa chỉ quét được là địa chỉ trong nhà. Muốn dùng cả khi ra ngoài thì nhập tên miền công khai của Music Assistant; lần đăng nhập đầu vẫn nên làm ở nhà vì server trả trình duyệt về địa chỉ nội bộ.

Mục "Cách đăng nhập khác" có tài khoản Music Assistant và access token (web Music Assistant: Profile → Access Tokens). Phiên đăng nhập bằng Home Assistant hoặc tài khoản hết hạn sau 30 ngày không dùng và tối đa 90 ngày; access token dùng được một năm. Token được lưu trong Keychain.

## Tuỳ biến giao diện

Bấm `⌘,` để mở `~/Library/Application Support/Nhip/theme.json`, sửa rồi bấm `⌘R` để nạp lại.

| Khoá | Ý nghĩa |
| --- | --- |
| `accent` | `auto` để lấy màu từ bìa đang phát, hoặc màu cố định dạng `#RRGGBB` |
| `glow` | Độ mạnh của màu bìa và quầng sáng, từ 0 (tắt) đến 2 |
| `fontSize`, `rowHeight`, `artworkSize` | Cỡ chữ, chiều cao dòng, ảnh trong danh sách (0 để ẩn ảnh) |
| `cardSize`, `cornerRadius` | Cỡ ô album, độ bo góc |
| `sidebarWidth`, `queueWidth` | Độ rộng cột trái và hàng đợi. Kéo mép cột cũng đổi được, nhưng chỉ trong lần chạy đó |
| `showAlbumColumn`, `showMenuBarIcon` | Hiện cột album, icon menu bar |

Bố cục nằm trong `Sources/HAMusic/`, sửa rồi chạy lại script cài đặt.

## Phím tắt

| Phím | Việc |
| --- | --- |
| Dấu cách, `⌘P` | Phát / tạm dừng |
| `⌘→`, `⌘←` | Bài kế, bài trước |
| `⌘↑`, `⌘↓` | Âm lượng |
| `⌘L` | Thích bài đang phát |
| `⇧⌘R` | Radio theo bài đang phát |
| `⇧⌘N` | Playlist mới |
| `⇧⌘M`, `⌘0` | Chuyển sang mini player, về cửa sổ chính |
| `⌘F`, `⌘U`, `⌘N`, `⌘[` | Tìm kiếm, hàng đợi, màn Đang phát, quay lại |
