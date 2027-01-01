# Changelog

## 0.11.0

- Máy chưa phát gì mà bấm phím Play thì HA Music phát, không còn mở Apple Music. App phát tiếp bài dở; hàng đợi trống thì phát các bài vừa nghe.
- Thêm **HA Music → Phím Play mở HA Music**: bật lên thì bấm Play mở HA Music rồi phát, kể cả khi app đã thoát. Một tiến trình ngầm khoảng 4 MB chờ việc này. Cần dùng Apple Music mà bị chặn thì mở lại lần nữa trong 15 giây.

## 0.10.1

- Radio từ bài chưa rõ thể loại (chỉ có nhãn chung chung như "Music" do YouTube gắn) giờ dựng theo nghệ sĩ của bài, không còn trộn ngẫu nhiên cả thư viện. Radio lưu lại cũng mang tên nghệ sĩ.
- Nghệ sĩ chỉ có một bài thì radio vẫn phải trộn rộng; app báo rõ và gợi ý gắn thể loại.

## 0.10.0

- Mục Radio thành trang phát nhanh, bấm vào bìa là phát: nghe gần đây, nghe nhiều nhất, bài yêu thích, lâu chưa nghe lại, chưa nghe bao giờ, mới thêm, trộn cả thư viện, và các bộ theo thể loại, theo nghệ sĩ. Các bộ trộn đổi mới mỗi ngày.
- App nhớ 12 radio bạn tạo gần nhất, nằm đầu trang Radio cùng các radio đã lưu.
- Bấm chuột phải vào một bộ để xem các bài, thêm vào hàng đợi hoặc vào playlist.
- Bỏ đài phát thanh trên mạng của Music Assistant khỏi mục Radio, Yêu thích và kết quả tìm kiếm.

## 0.9.2

- Sửa phím media không dừng hay chuyển bài được sau khi trình duyệt hoặc app khác phát tiếng. App đó vừa dừng là HA Music lấy lại phím nếu nhạc đang phát; đang tạm dừng thì bấm vào cửa sổ app hoặc mini player.

## 0.9.1

- Mini player nổi có giao diện mới: bình thường chỉ hiện bìa lớn, tên bài và vạch tiến độ; rê chuột vào mới hiện nút phát, tua, âm lượng, chọn loa và thả tim. Bấm chuột phải để mở menu của bài.
- Mini player đổi màu theo bìa khi chuyển bài. Trước đây màu đứng yên nếu cửa sổ chính đã đóng; popover trên menu bar cũng vậy.

## 0.9.0

- "Mở trên YouTube" trong menu chuột phải của bài hát (bài đang phát: `⇧⌘Y`), để vào đó bỏ thích. Bài tải từ YouTube mở đúng video gốc; bài không có link thì mở trang tìm theo tên.
- Xoá được cả file nhạc trên ổ mạng: nối thư mục một lần ở menu HA Music → "Ổ nhạc trên mạng…", sau đó hộp xoá bài có thêm nút "Xoá cả file". Ảnh bìa và lời cùng tên được dọn theo. "Chỉ ẩn" vẫn như trước và khôi phục được.

## 0.8.0

- Chuyển trang có hiệu ứng: trang mới trượt vào, quay lại thì trượt ngược; ô sáng ở thanh bên trượt theo mục đang chọn.
- Đang tải thì hiện khung giữ chỗ thay cho vòng xoay, có dữ liệu thì các dòng và thẻ lần lượt hiện ra. Ảnh bìa mờ dần vào.
- Tìm kiếm: ô tìm rộng ra khi gõ, kính lúp thành vòng xoay lúc đang tìm, kết quả cũ mờ đi trong lúc chờ kết quả mới.
- Thả tim: trái tim nảy lên và bắn hạt. Bỏ thích trong trang Yêu thích thì dòng thu lại thay vì biến mất.
- Màn Đang phát trượt lên, bìa lùi nhẹ khi tạm dừng; đổi bài thì bìa, tên bài và màu nền hoà dần sang bài mới.
- Thanh âm lượng và thanh tua: rê chuột vào thì dày lên và hiện núm kéo, vùng bắt chuột rộng hơn nên dễ nắm.
- Bên phải thanh phát gọn lại thành ba nút: hàng đợi, chọn loa, âm lượng. Bấm nút âm lượng thì hiện thanh kéo; icon đổi theo mức to nhỏ.
- Nút và dòng có phản hồi khi rê chuột và bấm.
- Bật "Giảm chuyển động" trong cài đặt macOS thì app chỉ mờ dần, không trượt hay nảy.
- Cập nhật app không còn bị macOS hỏi mật khẩu Keychain. Riêng lần lên bản này còn hỏi một lần cuối, vì bản cũ chưa biết cách chuyển.
- Sửa nền cửa sổ chớp xám khi đổi bài, và trang Tìm kiếm trống không hiện lời nhắc.

## 0.7.0

- Tìm bài hát mà thư viện không có thì app tự tìm tiếp trên YouTube Music. Cần nối YouTube Music (tài khoản Premium) trong Music Assistant thì mới tìm và phát được trong app.
- Thư viện đã có bài khớp thì vẫn có nút "Tìm trên YouTube" để lấy thêm kết quả.
- Nút "Mở youtube.com" mở kết quả trong trình duyệt, dùng được cả khi Music Assistant chưa nối YouTube Music.
- Sửa thời lượng bài dài trên một giờ bị xuống dòng.

## 0.6.0

- Nút "Quét bài mới" trên trang Bài hát, Album, Nghệ sĩ, Playlist: tìm bài vừa tải ngay, báo có thêm bao nhiêu bài.
- Tự quét nguồn file khi mở hoặc quay lại app, cách nhau ít nhất một giờ. Quét xong thì danh sách đang mở tự hiện bài mới.
- Trang Bài hát và Yêu thích có cột "Ngày thêm" và "Nghe gần nhất", bấm tên cột để sắp xếp.

## 0.5.0

- Xoá bài hát: bấm chuột phải, chọn "Xoá bài hát…". Bài biến mất khỏi thư viện, các playlist của bạn và radio.
- Bài và playlist đã xoá không quay lại sau khi Music Assistant quét thư viện.
- Menu lọc của trang Bài hát và Playlist có mục "Đã xoá" để xem và khôi phục.

## 0.4.1

- Sửa lỗi cập nhật xong nhưng app không tự đóng và mở lại.
- Nút cập nhật hiện phần trăm đã tải và từng bước cài.

## 0.4.0

- Phím media trên bàn phím, tai nghe và Control Center điều khiển được nhạc khi đang ở app khác.
- Gắn thể loại cho bài, album hay cả playlist, lưu cố định trên Music Assistant. Bài cùng style và radio dùng nhãn này.
- Lưu radio theo bài, album, nghệ sĩ, playlist hoặc thể loại; danh sách nằm trong mục Radio.
- Ô "Lọc danh sách" đổi thành menu: sắp xếp, chọn thể loại, chỉ mục đã nghe. App nhớ lựa chọn của từng trang.

## 0.3.1

- Bản tải từ GitHub có chữ ký cố định, macOS không hỏi lại quyền Keychain sau mỗi lần cập nhật (bản này còn hỏi một lần cuối).
- App chỉ nhận bản cập nhật có đúng chữ ký của HA Music.

## 0.3.0

- Cập nhật ngay trong app: có bản mới thì hiện nút ở cuối thanh bên, bấm là tải, kiểm tra và tự mở lại.
- Bản dựng sẵn (DMG, ZIP) trên GitHub Releases.

## 0.2.1

- Sửa nút ẩn thanh bên bấm không ăn.
- Viền focus chỉ hiện khi dùng phím Tab, không tự hiện lúc mở app.

## 0.2.0

- Phát nhạc ngay trên Mac: chọn loa "Máy này". PCM 24-bit không nén, đúng tần số gốc của bài.
- Nút và phím `⇧⌘M` thu cửa sổ chính thành mini player nổi trên mọi cửa sổ khác.

## 0.1.0

- Bản đầu: thư viện, favorite, playlist, tìm kiếm, hàng đợi, điều khiển phát, chọn loa, player menu bar, giao diện chỉnh bằng `theme.json`.
- Giao diện kính trong suốt, nền và quầng sáng theo bìa album, màn Đang phát.
- Màn Đang phát: tiêu đề dài xuống tối đa 2 dòng, có nút bật tắt hàng đợi.
- Sidebar: playlist có ảnh minh hoạ, tách nhóm của tôi / đã lưu / mặc định.
- Quản lý playlist: tạo, đổi tên, xoá, thêm, bỏ và sắp xếp bài, chọn nhiều bài.
- Radio theo bài, album, nghệ sĩ, playlist; gợi ý bài cùng style; bật tắt tự phát tiếp.
- Lưu hàng đợi thành playlist, xoá hàng đợi, chuyển nhạc sang loa khác.
- Giao diện tự vẽ: menu, hộp thoại, nút, thẻ, thanh âm lượng, sidebar và thanh trên cùng, không dùng kiểu mặc định của macOS. Menu đi được bằng phím mũi tên.
- Màu mặc định và nền đăng nhập đổi sang xanh.
- Sửa lỗi bấm một bài lại phát bài khác khi đang bật trộn bài.
- Sửa ô Lọc danh sách hiện nền trắng khi bấm vào.
- Icon Lossless và Hi-Res ở danh sách, hàng đợi, thanh phát, màn Đang phát.
- Đổi tên ứng dụng từ Nhịp thành HA Music.
- Menu chọn loa: gom loa không kết nối vào một mục, bỏ phần "(AirPlay)" bị server lặp trong tên.
- Quét Music Assistant và Home Assistant trong LAN, mặc định đăng nhập bằng Home Assistant.
