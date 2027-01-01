import AppKit
import HAMusicCore
import SwiftUI

extension Store {
    // MARK: YouTube

    /// Mở đúng video gốc của bài; bài không có link thì mở trang tìm theo tên.
    func openOnYouTube(_ track: MediaItem) {
        if let id = track.videoId { open(YouTube.page(id)); return }
        perform { [weak self] in
            // bản rút gọn trong hàng đợi và playlist không kèm link
            if let id = try? await $0.item(uri: track.uri).videoId { self?.open(YouTube.page(id)); return }
            self?.show("Bài này không có link gốc, đang tìm theo tên.")
            self?.open(Client.youTubePage("\(track.artistLine) \(track.title)".trimmingCharacters(in: .whitespaces)))
        }
    }

    private func open(_ page: URL) {
        #if DEBUG
        if Preview.isRequested { Preview.opened = page; return }
        #endif
        NSWorkspace.shared.open(page)
    }

    // MARK: Ổ nhạc trên mạng

    /// Mở thư mục đã nối. macOS tự nối lại ổ mạng nếu đang rời, nên việc này có thể chờ lâu.
    private nonisolated static func open(_ bookmark: Data) async -> URL? {
        await Task.detached {
            var stale = false
            return try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        }.value
    }

    func folder(of source: String) async -> URL? {
        guard let bookmark = folders[source] else { return nil }
        return await Self.open(bookmark)
    }

    /// Các file của bài đang có thật trong những thư mục đã nối.
    func located(_ track: MediaItem) async -> [URL] {
        var found: [URL] = []
        for (source, files) in Dictionary(grouping: track.files, by: \.source) {
            guard let root = await folder(of: source) else { continue }
            found += await Task.detached { files.compactMap { MusicFolder.locate($0.path, in: root) } }.value
        }
        return found
    }

    /// Kiểm tra thư mục đúng là của nguồn nhạc rồi mới lưu, để không bao giờ xoá nhầm ở chỗ khác.
    func connect(_ chosen: URL, to source: FileSource, remember: Bool = true) async throws {
        guard let client else { throw URLError(.notConnectedToInternet) }
        let paths = try await client.samplePaths(of: source)
        guard let example = paths.first else { throw FolderError(text: "Nguồn này chưa có bài nào trong thư viện nên chưa nối được.") }
        guard let root = await Task.detached(operation: { MusicFolder.root(from: chosen, holding: paths) }).value else {
            throw FolderError(text: "Thư mục này không khớp với nguồn nhạc. Hãy chọn thư mục có “\(example)” bên trong.")
        }
        folders[source.id] = try root.bookmarkData()
        if remember { Saved.folders = folders }
    }

    func disconnect(_ source: FileSource) {
        folders[source.id] = nil
        Saved.folders = folders
    }
}

struct FolderError: LocalizedError {
    let text: String
    var errorDescription: String? { text }
}

private extension View {
    func panel(width: CGFloat) -> some View {
        padding(22).frame(width: width)
            .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 30, y: 14)
            .accessibilityAddTraits(.isModal)
    }
}

/// Khung bo góc gom các dòng trong hộp thoại, có vạch mảnh giữa các dòng.
private struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1).padding(.leading, 50) }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
    }
}

private struct PanelRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let detail: String
    var highlighted = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(highlighted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14).frame(minHeight: 52)
    }
}

extension PanelRow where Trailing == EmptyView {
    init(symbol: String, title: String, detail: String) { self.init(symbol: symbol, title: title, detail: detail) { EmptyView() } }
}

/// Hỏi trước khi xoá bài: chỉ ẩn, hay xoá cả file trên ổ mạng.
struct ErasePanel: View {
    @Environment(Store.self) private var store
    let track: MediaItem
    /// Bản đầy đủ lấy từ server: bản trong playlist và hàng đợi có thể thiếu file và link.
    @State private var full: MediaItem?
    @State private var files: [URL]?

    private var item: MediaItem { full ?? track }
    private var connected: Bool { item.files.contains { store.folders[$0.source] != nil } }

    private var hasFiles: Bool { files?.isEmpty == false }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Xoá “\(track.title)”?").font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                Text(detail).note()
            }
            card {
                if let files {
                    ForEach(files, id: \.self) { file in
                        PanelRow(symbol: "music.note", title: file.lastPathComponent, detail: file.deletingLastPathComponent().path(percentEncoded: false))
                            .help(file.path(percentEncoded: false))
                    }
                    if files.isEmpty, connected { PanelRow(symbol: "externaldrive.badge.questionmark", title: "Không thấy file trong ổ đã nối", detail: "Kiểm tra ổ mạng có đang mở được không") }
                    if files.isEmpty, !connected, !item.files.isEmpty {
                        link("externaldrive.badge.plus", "Nối ổ nhạc", "Để xoá được cả file trên ổ mạng", "chevron.right") { store.dialog = .folders }
                    }
                } else {
                    HStack(spacing: 12) { Spinner().frame(width: 24); Text("Đang tìm file…").foregroundStyle(.secondary) }.padding(.horizontal, 14).frame(height: 52)
                }
                if item.videoId != nil {
                    link("play.rectangle", "Mở trên YouTube", "Bỏ thích ở đó để bài không bị tải lại", "arrow.up.right") { store.openOnYouTube(item) }
                }
            }
            HStack(spacing: 10) {
                Button { store.dialog = nil } label: { Text("Huỷ").frame(maxWidth: .infinity) }
                Button(role: hasFiles ? nil : .destructive) { erase([]) } label: { Text(hasFiles ? "Chỉ ẩn" : "Xoá").frame(maxWidth: .infinity) }
                if let files, hasFiles { Button(role: .destructive) { erase(files) } label: { Text("Xoá cả file").frame(maxWidth: .infinity) } }
            }
            .buttonStyle(.pill)
        }
        .panel(width: 400)
        .task {
            full = try? await store.client?.item(uri: track.uri)
            files = await store.located(item)
        }
        .onKeys { event in
            // Return không xoá gì cả: phải bấm chuột
            if event.keyCode == 53 { store.dialog = nil; return true }
            return [36, 76, 49].contains(event.keyCode)
        }
    }

    private var detail: String {
        hasFiles ? "Chỉ ẩn: bài rời thư viện và playlist, khôi phục được trong mục Đã xoá.\nXoá cả file: mất hẳn file, ảnh bìa và lời, không lấy lại được."
            : "Bài rời thư viện, playlist của bạn và radio. File gốc vẫn còn, khôi phục được trong mục Đã xoá ở menu lọc của trang Bài hát."
    }

    /// Khung chứa các dòng; không có dòng nào thì không chiếm chỗ.
    @ViewBuilder private func card(@ViewBuilder _ rows: () -> some View) -> some View {
        if files == nil || !item.files.isEmpty || item.videoId != nil { PanelCard(content: rows) }
    }

    private func link(_ symbol: String, _ title: String, _ detail: String, _ arrow: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PanelRow(symbol: symbol, title: title, detail: detail) { Image(systemName: arrow).font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func erase(_ files: [URL]) {
        store.dialog = nil
        store.erase(item, files: files)
    }
}

/// Nối thư mục của từng nguồn nhạc trên server với thư mục máy này mở được qua mạng.
struct FoldersPanel: View {
    @Environment(Store.self) private var store
    @State private var sources: [FileSource]?
    @State private var paths: [String: String] = [:]
    @State private var busy: String?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Ổ nhạc trên mạng").font(.title3.bold())
                Text("Chọn đúng thư mục mà Music Assistant đang đọc, để khi xoá bài app xoá luôn được file.").note()
            }
            PanelCard {
                if let sources {
                    if sources.isEmpty { PanelRow(symbol: "externaldrive", title: "Chưa có nguồn nhạc dạng thư mục", detail: "Thêm trong Music Assistant trước") }
                    ForEach(sources) { source in row(source) }
                } else {
                    Spinner().frame(maxWidth: .infinity).frame(height: 52)
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Button { store.dialog = nil } label: { Text("Xong").frame(maxWidth: .infinity) }.buttonStyle(.pillProminent)
        }
        .panel(width: 400)
        .task {
            do { sources = try await store.client?.fileSources() ?? [] } catch { sources = []; problem = error.localizedDescription }
            for source in sources ?? [] { await refresh(source) }
        }
        .onKeys { event in
            if event.keyCode == 53 { store.dialog = nil; return true }
            return false
        }
    }

    private func row(_ source: FileSource) -> some View {
        let on = store.folders[source.id] != nil
        return PanelRow(symbol: on ? "externaldrive.fill.badge.checkmark" : "externaldrive", title: source.name,
                        detail: on ? paths[source.id] ?? "Chưa mở được, kiểm tra ổ mạng" : "Chưa nối", highlighted: on) {
            if busy == source.id {
                Spinner()
            } else if on {
                Button("Ngắt") { store.disconnect(source) }.buttonStyle(PillStyle(height: 28))
            } else {
                Button("Chọn…") { choose(source) }.buttonStyle(PillStyle(height: 28)).disabled(busy != nil)
            }
        }
    }

    private func refresh(_ source: FileSource) async {
        paths[source.id] = await store.folder(of: source.id)?.path(percentEncoded: false)
    }

    /// Hộp chọn thư mục của hệ thống: chỉ nó mới duyệt được ổ mạng và xin quyền truy cập.
    private func choose(_ source: FileSource) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.prompt = "Nối"
        picker.message = "Chọn thư mục của nguồn “\(source.name)”"
        picker.directoryURL = URL(filePath: "/Volumes")
        problem = nil
        picker.begin { answer in
            guard answer == .OK, let chosen = picker.url else { return }
            Task { @MainActor in
                busy = source.id
                do { try await store.connect(chosen, to: source) } catch { problem = error.localizedDescription }
                await refresh(source)
                busy = nil
            }
        }
    }
}

private extension Text {
    func note() -> some View { foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
