# HA Music

App macOS native (Swift, SwiftUI + AppKit, macOS 26+) điều khiển Music Assistant. Mục tiêu: nhẹ nhất có thể, sửa giao diện tự do. Không dùng thư viện ngoài.

| Phần | Vị trí |
| --- | --- |
| WebSocket, model, địa chỉ server, nội suy vị trí phát | `Sources/HAMusicCore/` |
| Trạng thái app và mọi thao tác | `Sources/HAMusic/Store.swift` |
| Playlist, radio, gợi ý, hộp thoại và menu chuột phải | `Sources/HAMusic/Playlists.swift` |
| Menu lọc, gắn thể loại, radio theo thể loại | `Sources/HAMusic/Genres.swift` |
| Trang Radio: các bộ phát nhanh, radio vừa tạo | `Sources/HAMusicCore/Mixes.swift` (chọn bài), `Sources/HAMusic/Radio.swift` |
| Mở YouTube, nối ổ nhạc, hộp xoá bài | `Sources/HAMusic/Folders.swift` |
| Tìm và xoá file nhạc, đọc mã video | `Sources/HAMusicCore/MusicFolder.swift` |
| Phím media và Control Center | `Sources/HAMusic/MediaKeys.swift` |
| Phím Play khi app đã thoát, chặn Apple Music | `Sources/HAMusic/PlayKey.swift` |
| Phát nhạc trên máy này (giao thức Sendspin) | `Sources/HAMusicCore/LocalPlayer.swift` |
| Cập nhật trong app từ GitHub Releases | `Sources/HAMusicCore/Updater.swift`, `Sources/HAMusic/Updates.swift` |
| Thông số giao diện, đọc `theme.json` | `Sources/HAMusic/Theme.swift` |
| Quét LAN (Bonjour), đăng nhập Home Assistant qua trình duyệt | `Sources/HAMusicCore/Discovery.swift`, `SignIn.swift` |
| Nút, thẻ, thanh trượt, menu tự vẽ | `Sources/HAMusic/Controls.swift` |
| Hiệu ứng chuyển động, khung giữ chỗ, trái tim | `Sources/HAMusic/Motion.swift` |
| Màu, nền kính và quầng sáng từ bìa | `Sources/HAMusic/Glow.swift` |
| Màn hình | `RootView.swift`, `SignInView.swift`, `ContentPane.swift`, `PlayerBar.swift` |
| Mini player nổi | `Sources/HAMusic/CoverPlayer.swift` (`MiniPlayer` trong `PlayerBar.swift` là popover menu bar) |
| Cửa sổ, menu, icon menu bar | `AppDelegate.swift` |
| Chế độ thử tự chụp ảnh (chỉ bản debug) | `Preview.swift` |

## Lệnh

```shell
source scripts/env.sh          # chọn SDK 26 khi máy không có Xcode
swift build
swift test
swift scripts/make-icon.swift  # vẽ lại Resources/AppIcon.icns
./scripts/build-app.sh         # ra "build/HA Music.app"; --install chép vào /Applications
./scripts/package.sh           # đóng gói bản vừa build thành DMG và ZIP trong build/dist
```

Thử với server và chụp giao diện: xem `docs/testing.md`.

## Phát hành

**Push lên `main` là phát hành.** `.github/workflows/release.yml` chạy test, build, đóng gói; mọi lượt đều lưu DMG và ZIP trong Artifacts. Phiên bản chưa có trên GitHub thì tạo luôn Release `v<phiên bản>`, và app của người dùng sẽ mời cập nhật.

- Thay đổi người dùng thấy được: tăng `version=` trong `scripts/build-app.sh` và thêm mục `## <phiên bản>` vào `CHANGELOG.md` trong cùng lượt push. Thiếu mục đó thì Action báo lỗi. Nội dung mục này hiện trong hộp thoại cập nhật.
- Chỉ sửa tài liệu hay test thì giữ nguyên phiên bản, không có Release mới.
- App cần file ZIP có `digest` SHA-256 do GitHub tính, đúng bundle ID, đúng phiên bản và chữ ký nguyên vẹn thì mới thay. Đừng đổi file của Release đã phát hành.
- **Chứng chỉ ký** tự tạo, tên `HA Music`, nằm trong secret `CODESIGN_P12` (base64) và `CODESIGN_PASSWORD`; bản gốc ở Enpass, mục `ha-music/codesign-private-key` và `ha-music/codesign-password`. Dấu vân tay ghim trong `Updater.signature`: đổi chứng chỉ thì app đã cài không cập nhật được nữa.
- Bản build trên máy ký bằng chứng chỉ khác, nên cài đè qua lại với bản GitHub sẽ bị hỏi quyền Keychain. Máy dùng hằng ngày thì cập nhật trong app.

## Điều phải biết

- **Tên cũ là Nhịp:** chỉ còn ở bundle ID `studio.naai.nhip` (kéo theo Keychain, file LaunchAgent) và `Application Support/Nhip`. Đừng đổi: bản đã cài chỉ nhận cập nhật đúng bundle ID cũ, và người dùng sẽ mất đăng nhập, cài đặt.
- **SDK:** từ SDK 27, `@State` là macro chỉ có trong Xcode. Command Line Tools phải build bằng SDK 26 (`scripts/env.sh`).
- **So sánh bài hát:** dùng `MediaItem.isSame` hoặc `aliases`, không so `uri`. Playlist trả mã nguồn nhạc, hàng đợi trả mã thư viện cho cùng một bài.
- **Bỏ thích** cần mã trong thư viện, nên item từ nguồn ngoài phải tra `music/item_by_uri` trước.
- **Lỗi đăng nhập:** mã 20, 21, 23. Các mã khác là lỗi kết nối hoặc lỗi lệnh, app sẽ thử lại chứ không bắt đăng nhập lại.
- **Keychain hỏi lại sau cập nhật:** chứng chỉ tự tạo không có Team ID nên macOS ghi quyền theo mã băm từng bản (`partition_id` là `cdhash:…`), chữ ký cố định không đủ. `Credentials.handOver` cho bản mới chạy ngầm với `--adopt-token` để tự lưu token; đừng bỏ hay đổi tên cờ này, bản đã cài đang gọi nó.
- **Danh sách dài** trả từng trang 500 mục; server có thể gửi thêm nhiều phần (`partial`).
- **Đăng nhập Home Assistant:** `auth/authorization_url` với `return_url` là cổng loopback; server trả token trong tham số `code`. `auth/exchange` (PKCE) chỉ dùng được qua Remote Access.
- **Quầng sáng** tính một lần trên ảnh 96px rồi phóng to. Đừng thay bằng `.blur()` động, tốn GPU liên tục.
- **Màu theo bìa** (`CoverColors`) phải gắn ở gốc mỗi cửa sổ: mini player và popover chạy cả khi cửa sổ chính đã đóng.
- **Giao diện tự vẽ:** không dùng menu, hộp thoại, Picker, Slider, sidebar hay toolbar mặc định của macOS. Dùng `Controls.swift`: `.pill`, `Segments`, `LevelSlider`, `KnobTrack` (thanh có núm kéo), `inputBox()`, `MenuButton`, `rightClickMenu`; hộp thoại qua `Store.dialog`. Ngoại lệ: thanh menu của hệ thống, ba nút cửa sổ, popover menu bar, hộp chọn thư mục (`NSOpenPanel`).
- **Hiệu ứng** dùng `Motion.swift`, luôn xét `Motion.reduced`. Không để hiệu ứng lặp mãi ngoài lúc đang tải, vì tốn CPU khi rảnh.
- **Dòng của `List`** được tạo muộn hơn view cha, nên hiệu ứng lúc hiện phải do từng dòng tự giữ trạng thái (`reveal`). `.animation(value:)` đặt ngoài `List` làm các dòng cũ và mới bay đè lên nhau; chỉ cần đổi độ mờ thì dùng `.animation(_:) { $0.opacity(…) }`.
- **View đang mờ đi trong `ZStack`** bị đẩy xuống dưới cùng; có lớp đục như `WindowGlass` thì phải đặt `zIndex`, nếu không nó mất ngay.
- **Rê chuột ở cửa sổ nổi** dùng `HoverArea`, vì `.onHover` không bảo đảm chạy khi đang dùng app khác.
- **Menu** cần `MenuHost` ở gốc mỗi cửa sổ. `onKeys` nhận phím trước mọi nơi khác nên chỉ gắn vào thứ đang mở.
- **Ô nhập trong `List`** bị macOS tự bật nền trắng khi bấm vào; `MainWindow.makeFirstResponder` tắt nền đó.
- **`music/search` chung** chỉ lấy vài bài của YouTube Music và bỏ qua nó khi thư viện có bài trùng tên. Muốn đủ thì gửi riêng `media_types: ["track"]` và `providers: ["ytmusic"]` (`Client.searchTracks`).
- **Nhiều `ForEach` trong một `List`** phải có mã dòng khác nhau giữa các nhóm, trùng thì dòng cũ bị giữ lại.
- **Phát một bài trong danh sách** phải gửi kèm `start_item`. Khi đang trộn bài, server xáo cả danh sách nên thiếu nó sẽ phát bài khác.
- **Header** (`RootView.Header`) nằm trong vùng tiêu đề cửa sổ. `NSToolbar` rỗng chỉ để ba nút cửa sổ ngang hàng với nó. Nội dung tan dần bằng mask, không có nền hay vạch kẻ. Không dùng `Section` trong `List` kiểu plain vì nó tự vẽ vạch.
- **`Backdrop`** ở cửa sổ chính phải là lớp dưới trong `ZStack`; đặt bằng `.background` thì mất màu bìa.
- **Popover menu bar** cần `hasFullSizeContent`, nếu không sẽ lộ dải nền ở mép, và phải đặt sẵn `contentSize` trước khi mở, nếu không sẽ lệch xa icon.
- **Loại playlist** (`MediaItem.origin`): nguồn `builtin` và `is_editable = false` là playlist mặc định; `is_editable = true` là của người dùng. Không đoán theo tên.
- **Sửa playlist** chạy nền trên server, có khi chờ vài giây: dùng `Client.runTask` để đợi xong và bắt lỗi. Vị trí bài tính từ 1; luôn gửi kèm `uri` để server từ chối khi danh sách trên màn hình đã cũ.
- **Đổi tên playlist** phải gửi lại nguyên bản ghi với `overwrite`, thiếu trường nào là mất trường đó.
- **Xoá** (`Client.erase`): `music/library/remove_item` chỉ xoá bản ghi, lần quét sau thêm lại từ file hay dịch vụ nhạc. Chỉ playlist `builtin` và radio đã lưu mới dùng lệnh đó; còn lại đánh dấu `favorite = false` và ẩn bằng `Store.isErased`. Đừng gọi `remove_item` trên mục đã đánh dấu: dấu sẽ mất theo. Server cũ trả `false` cho mọi mục chưa thích, nên phải qua `canErase`.
- **Xoá file** (`MusicFolder`): server không có lệnh xoá file, app tự xoá qua ổ mạng đã gắn trên Mac. Mã bài của nguồn `filesystem_local` là đường dẫn tính từ gốc nguồn. Chỉ lưu thư mục khi ít nhất nửa số bài mẫu có thật trong đó; đừng bỏ bước này, nó chặn xoá nhầm chỗ. Chỉ khi mọi file của bài đã mất mới gọi `remove_item`.
- **Link YouTube gốc** nằm ở `metadata.description` (server chép từ thẻ comment), chỉ có trong bản đầy đủ. Chỉ nhận khi cả mô tả là một link, vì mô tả dài hay chứa link của bài khác.
- **Quét bài mới** (`Client.scan`): server tự quét file mỗi 12 giờ, dịch vụ trực tuyến mỗi 24 giờ. Lúc quét server không bắn `media_item_added`, chỉ bắn một `music_sync_completed` khi xong hết. Ngày thêm và lần nghe gần nhất chỉ có khi gọi `library_items` với `summary = false`; bài trong playlist không có hai ngày này.
- **Radio** là phát `radio_playlist://playlist/<uri gốc>`; `replace_next` giữ nguyên bài đang nghe. Bài mà nguồn không có gợi ý thì server chèn bài ngẫu nhiên, nên luôn lấy gốc qua `Client.radioSeed`: bài đó, thể loại hẹp nhất, nghệ sĩ có từ hai bài, rồi mới tới nhãn chung chung. Radio nghệ sĩ của server có chèn nghệ sĩ cùng kiểu; nghệ sĩ một bài thì nó chỉ trả đúng bài đó.
- **Trang Radio** không phải đài phát thanh: app cố ý bỏ loại `radio` của server (`MediaKind` không có nó). Các bộ do `Mix.build` dựng từ thư viện, xáo theo ngày. Thẻ thể loại của bài tải bằng yt-dlp thường là chuyên mục YouTube ("Music", "People & Blogs"), nên phải lọc bằng `Mix.notGenres`.
- **Radio đã lưu** là playlist có nguồn `radio_playlist` (`isSavedRadio`), server đặt tên thêm " Endless Mix". App chỉ hiện nó ở mục Radio.
- **Thể loại** gắn bằng `music/genres/add_media_mapping` (nhãn tay, quét lại không mất), cần mã thư viện của bài. Gỡ phải dùng `exclude_genre_from_media_item`, nếu không nhãn của nguồn nhạc sẽ quay lại.
- **Thoát app từ `Task`** phải qua `quitFromTask()`; gọi thẳng `NSApp.terminate` thì treo, vì `applicationShouldTerminate` trả `.terminateLater`.
- **Phím media** chỉ tới app khi đã đặt `MPNowPlayingInfoCenter.playbackState`, kể cả khi nhạc ra loa khác. Chế độ thử không khai báo để không cướp phím, trừ `HAMUSIC_MEDIA=1`.
- **Mất phím media:** macOS đưa phím cho app *bắt đầu* phát gần nhất và không trả lại khi app đó dừng. `MediaKeys.claim` khai báo lại để lấy về, dựa vào thông báo `com.apple.MediaRemote.nowPlayingActivePlayersIsPlayingDidChange` (không kèm trạng thái). Đừng dò bằng CoreAudio: trình duyệt dừng video vẫn giữ loa mở. Xem ai đang giữ phím: `/usr/bin/log show --last 10m --info --predicate 'process == "mediaremoted" AND eventMessage CONTAINS "ActiveNowPlayingClient changed"'`.
- **Phím Play mở Apple Music** khi không app nào giữ phím; đích này gắn cứng trong macOS. Khai báo "đang dừng" chưa đủ để giữ phím, phải từng khai báo "đang phát", nên `MediaKeys.fillVacancy` khai báo "phát" rồi "dừng" lúc mở app và mỗi khi phím đổi chủ (`activePlayerPathDidChange`), trừ khi app khác đang ra tiếng. App không đọc được ai đang giữ phím: API của MediaRemote trả rỗng.
- **Phím Play khi app đã thoát** (`PlayKey.swift`): tiến trình ngầm chạy chính file của app với cờ `--play-key`, launchd giữ qua file app tự ghi ở `~/Library/LaunchAgents/studio.naai.nhip.playkey.plist`. Đừng đổi sang `SMAppService.agent`: chứng chỉ tự tạo không có Team ID nên cập nhật app xong là macOS chặn tiến trình (`OS_REASON_CODESIGNING`), đăng ký lại cũng không được. Nó tắt Apple Music ngay khi vừa bật rồi mở app với `--play`. Không được tạo `NSApplication` trong tiến trình này, nếu không macOS tưởng app đang mở. Apple Music do app khác mở có app cha (`lsappinfo … parentasn`) nên được để yên; do phím mở thì không có, nhưng mở từ Dock hay Spotlight có thể cũng không có, vì vậy mở lại trong 15 giây thì cho qua.
- **Hàng đợi radio** (`is_dynamic`) không trộn hay lặp được. Đang lặp thì server không cho bật tự phát tiếp.
- **Chất lượng nhạc** (`AudioFormat.swift`): Hi-Res là lossless trên 16-bit hoặc trên 48 kHz. Bài đang phát lấy theo `streamdetails` vì server có thể phát từ nguồn khác bản tốt nhất.
- **Tên loa lặp "(AirPlay)":** lỗi của server với loa có tên chỉ một ký tự, ví dụ 💻; `Player.cleanName` xử lý khi hiển thị.
- **Loa "Máy này"** nối cổng `/sendspin` bằng token của app, kiểu client cũ không mã hoá. Server cho phép theo mặc định (tuỳ chọn "legacy clients" của provider Sendspin); tắt đi thì loa này không nối được.
- **Đo vị trí phát** bằng đồng hồ của `engine.outputNode`. `playerTime` của node sai 0,34% khi thiết bị chạy khác tần số của bài.
- **`LocalPlayer(silent: true)`** chạy đủ đường tiếng nhưng không ra loa; test và chế độ thử luôn dùng nó.
- **ScrollView tràn lên vùng an toàn** và che cú bấm của nút đặt phía trên nó; hàng nút trên đầu phải có `zIndex` cao hơn hoặc nằm trong `overlay`.
- **Cỡ cửa sổ tối thiểu** khai báo bằng `frame(minWidth:)` trong `RootView`; đặt `window.minSize` sẽ bị SwiftUI ghi đè.
- **Ảnh bìa** chỉ có cỡ 80, 160, 256, 512, 1024.

## Không được làm

- Repo công khai: không đưa tên miền, IP nhà, tên thật của loa hay playlist vào mã, test, tài liệu, ảnh. Ảnh README chụp bằng `HAMUSIC_README=1` với nhạc giả, xoá metadata trước khi commit.
- Không dựng Music Assistant trên máy Mac để thử; dùng server trong LAN (`docs/testing.md`).
- Thử với server trong LAN thì không phát ra loa thật (chỉ dùng loa câm `LocalPlayer(silent: true)`), không xoá file nhạc thật, và phải trả lại mọi thứ đã đổi. Chế độ thử nào của `Preview.swift` chưa làm được vậy (ví dụ `HAMUSIC_FOLDER`, `HAMUSIC_ERASE`) thì không chạy với server đó.
- Cửa sổ thử không được nhận bàn phím (`MainWindow.isPreview`).
- Không ghi token ra log, file hay repo. Token của app nằm trong Keychain, service `studio.naai.nhip`.
