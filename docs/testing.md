# Thử nghiệm

`swift test` chạy test không cần server; in thêm khoảng hở giữa mini player và menu bar (đúng là vài điểm âm). `HAMUSIC_MINI=1` thì dừng sau phần mini player. Đặt các biến dưới đây thì chạy thêm `ServerTests`.

**Dùng thẳng Music Assistant trong LAN,** không dựng server riêng trên máy. Test chỉ phát ra một loa câm tự tạo ("Máy thử") rồi gỡ loa đó, trả lại dấu thích và đã xoá như cũ, xoá playlist thử. Nếu tiến trình bị tắt ngang thì phần dọn không chạy: tìm loa "Máy thử" và playlist tên "Thử …", "Xoá thử …" để xoá tay. Lịch sử nghe có thêm vài bài.

| Biến | Giá trị |
| --- | --- |
| `HAMUSIC_TEST_SERVER`, `HAMUSIC_TEST_TOKEN` | Địa chỉ và token của server. Token nằm ở mục Enpass `music-assistant/token`, không ghi ra file |
| `HAMUSIC_TEST_HASS` | Địa chỉ Music Assistant có Home Assistant. Test chỉ xin địa chỉ trang đăng nhập rồi huỷ |
| `HAMUSIC_TEST_USER`, `HAMUSIC_TEST_PASSWORD` | Không bắt buộc, để kiểm tra đăng nhập bằng mật khẩu |
| `HAMUSIC_TEST_RADIO_PLAYER`, `HAMUSIC_TEST_VOLUME_PLAYER` | Không đặt khi dùng server trong LAN: hai phần này phát ra và chỉnh âm lượng của loa được chỉ định |

Cần sẵn một playlist sửa được có ít nhất 3 bài.

## Chụp giao diện

**Với server trong LAN chỉ chạy lệnh dưới đây, không thêm biến chế độ nào ngoài `HAMUSIC_MEDIA=trong`, `HAMUSIC_RADIO`, `HAMUSIC_DARK`, `HAMUSIC_QUERY`, `HAMUSIC_HOLD`, `HAMUSIC_TUBE`:** khi đó app chỉ xem và chụp. Các chế độ còn lại đổi dữ liệu, hoặc phát ra loa app đang chọn, có thể là loa thật. Muốn dùng thì trước hết sửa cho chúng chỉ phát ra loa câm và tự dọn. `HAMUSIC_SAMPLE=1` không cần server. `HAMUSIC_RADIO=1` chụp trang Radio, trang các bài của một bộ, và in danh sách các bộ.

```shell
HAMUSIC_PREVIEW=/tmp/anh HAMUSIC_SERVER=http://<server>:8095 HAMUSIC_TOKEN=… .build/debug/HAMusic
```

App tự đi qua các màn, ghi PNG rồi thoát, không nhận bàn phím. `HAMUSIC_DARK=1` chụp nền tối, `HAMUSIC_QUERY` là từ khoá tìm kiếm. Cửa sổ thử không phải cửa sổ đang dùng nên tiêu đề và nút chính nhạt hơn thực tế. Có provider `test` thì app chạy thêm luồng tạo, đổi tên, xoá playlist, thử chuột phải, phím mũi tên, hộp thoại, và in `đạt` / `HỎNG`. Server thử hay kẹt hàng đợi việc nền vì tra thông tin bài giả: tắt các provider metadata, và khởi động lại nếu bước thêm bài báo hỏng. `HAMUSIC_README=1` chụp bốn ảnh cho README (hai ảnh mini player nổi lấy từ `HAMUSIC_SWITCH=1`): chỉ dùng nhạc giả, cần loa tên "Phòng khách" và playlist "Lái xe đêm"; thu nhỏ, xoá metadata rồi chép vào `docs/screenshots/`. `HAMUSIC_SAMPLE=1 HAMUSIC_SIDEBAR=1` chỉ thử nút thanh bên và viền focus. `HAMUSIC_SAMPLE=1 HAMUSIC_UPDATE=1` chụp nút và hộp thoại cập nhật. `HAMUSIC_SWITCH=1` chỉ thử chuyển qua lại với mini player, nút hiện khi rê chuột và màu của nó khi đổi bài (cần hai bài khác bìa tên "Bóng nắng" và "Drill bến cảng"). `HAMUSIC_LOCAL=1` chỉ thử phát trên máy này, không ra tiếng. `HAMUSIC_FIELDS=1` chỉ thử bấm bài khi đang trộn và ô tìm kiếm. `HAMUSIC_STYLE=1` chỉ thử menu lọc, gắn thể loại, bài cùng style, lưu radio. `HAMUSIC_SCAN=<file .mp3.off trong thư mục nhạc của server thử>` thử quét bài mới (bài phải có tên riêng). `HAMUSIC_TUBE="track|từ khoá khác"` chụp trang tìm kiếm với từng từ khoá, và bấm nút "Tìm trên YouTube" với từ khoá bắt đầu bằng `track`; server thử cần nối YouTube Music, chưa nối thì chụp được lời nhắc. `HAMUSIC_MOTION=1` chụp liên tiếp từng hiệu ứng chuyển động (`HAMUSIC_MOTION=b,l` chỉ chụp vài đoạn, theo chữ đầu tên ảnh); có thả tim và đổi bài nên chỉ dùng server thử. `HAMUSIC_KNOB=1` chỉ thử kéo thanh âm lượng (mở bằng nút, đóng khi bấm ra ngoài) và thanh tua. `HAMUSIC_ERASE=1` chỉ thử xoá và khôi phục bài, playlist (cần một playlist từ file). `HAMUSIC_FOLDER=<thư mục nhạc của server thử>` thử mở YouTube (không mở trình duyệt thật), nối thư mục rồi **xoá thật** file của một bài, nên chỉ trỏ vào nhạc giả; cần một bài có thẻ comment là link YouTube và một bài không có. `HAMUSIC_MEDIA=1` khai báo với macOS rồi in mỗi lần đổi bài hay phát/dừng trong 25 giây; trong lúc đó phím media của máy đi vào bản thử. `HAMUSIC_MEDIA=dung` thử lúc đang tạm dừng: giây thứ 7 app giả như được bấm vào để lấy lại phím. `HAMUSIC_MEDIA=trong` thử lúc app vừa mở, hàng đợi trống: phải nhận được phím, lệnh phát phải ra nhạc; chỉ dùng loa câm và tự gỡ loa. Thêm `HAMUSIC_TAKE=1` khi máy đang phát nhạc; HA Music đang phát sẽ lấy lại phím sau khoảng một giây, nên gửi lệnh ngay khi có thông báo `com.apple.MediaRemote.activePlayerPathDidChange`. Gửi lệnh thử phải từ một tiến trình khác app giành phím, nếu không macOS trả lệnh về chính nó. `HAMUSIC_SAMPLE=1` chụp màn Đang phát với tiêu đề rất dài bằng dữ liệu mẫu, không cần server. Thêm `HAMUSIC_HOLD=15` để giữ app lại đo RAM (`footprint -p <pid>`), lúc mở và sau khi đóng cửa sổ.

## Cập nhật trong app

`HAMUSIC_PREVIEW=/tmp/anh HAMUSIC_INSTALL="<app giả bản cũ>" .build/debug/HAMusic` đi hết đường cập nhật trong giao diện (tải, báo phần trăm, thay app giả, tự thoát), chỉ không mở lại. Treo quá 10 giây là hỏng.

`HAMUSIC_TEST_UPDATE=1 swift test --filter installsPublishedRelease` tải Release mới nhất trên GitHub, kiểm tra rồi thay một app giả bản cũ trong thư mục tạm.
