import NhipCore
import SwiftUI

// MARK: Lọc và sắp xếp

extension LibraryFilter {
    /// Mỗi loại mục nhớ lựa chọn riêng, mở lại app vẫn còn.
    static func saved(_ kind: MediaKind) -> LibraryFilter {
        UserDefaults.standard.data(forKey: "filter.\(kind.rawValue)").flatMap { try? JSONDecoder().decode(LibraryFilter.self, from: $0) } ?? LibraryFilter()
    }

    func save(_ kind: MediaKind) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "filter.\(kind.rawValue)")
    }
}

extension LibraryFilter.Sort {
    var label: String {
        switch self {
        case .name: "Tên A–Z"
        case .artist: "Nghệ sĩ A–Z"
        case .added: "Mới thêm"
        case .recent: "Mới nghe"
        case .most: "Nghe nhiều"
        }
    }

    var symbol: String {
        switch self {
        case .name: "textformat"
        case .artist: "music.microphone"
        case .added: "clock.badge.checkmark"
        case .recent: "clock.arrow.circlepath"
        case .most: "chart.bar"
        }
    }
}

struct FilterButton: View {
    @Environment(Store.self) private var store
    let kind: MediaKind
    @Binding var filter: LibraryFilter
    /// Xem các mục đã xoá; nil thì trang này không có.
    var erased: Binding<Bool>?

    private var hasGenre: Bool { [.track, .album, .artist].contains(kind) }
    private var genre: MediaItem? { store.genres.first { $0.itemId == filter.genre } }

    var body: some View {
        MenuButton(entries: entries) {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal.decrease")
                Text(summary).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.pill).fixedSize().help("Lọc và sắp xếp").accessibilityLabel("Lọc và sắp xếp: \(summary)")
    }

    private var summary: String {
        [erased?.wrappedValue == true ? "Đã xoá" : nil, genre?.name ?? (filter.genre == nil ? nil : "Thể loại"), filter.playedOnly ? "Đã nghe" : nil, filter.sort.label].compactMap(\.self).joined(separator: " · ")
    }

    private func entries() -> [MenuEntry] {
        var list = LibraryFilter.Sort.allCases.filter { $0 != .artist || kind == .track || kind == .album }.map { sort in
            MenuEntry.action(sort.label, sort.symbol, checked: filter.sort == sort) { filter.sort = sort }
        }
        if hasGenre {
            list += [.divider, .submenu("Thể loại", "tag", [.action("Tất cả", checked: filter.genre == nil) { filter.genre = nil }]
                + store.genres.map { genre in .action(genre.name, checked: filter.genre == genre.itemId) { filter.genre = genre.itemId } })]
        }
        if kind != .radio { list += [.action("Chỉ mục đã nghe", "headphones", checked: filter.playedOnly) { filter.playedOnly.toggle() }] }
        if let erased { list += [.divider, .action("Đã xoá", "trash", checked: erased.wrappedValue) { erased.wrappedValue.toggle() }] }
        if filter != LibraryFilter() { list += [.divider, .action("Về mặc định", "arrow.counterclockwise") { filter = LibraryFilter() }] }
        return list
    }
}

// MARK: Gắn thể loại

extension Store {
    func newRadioMenu() -> [MenuEntry] {
        if genres.isEmpty { return [.action("Chưa có bài nào được gắn thể loại", "tag", disabled: true) {}] }
        return genres.map { genre in .action(genre.name, "dot.radiowaves.left.and.right") { self.saveRadio(genre) } }
    }

    func tag(_ items: [MediaItem], add: [String], remove: [MediaItem]) {
        guard !add.isEmpty || !remove.isEmpty else { return }
        show("Đang gắn thể loại…", seconds: 600)
        perform { [weak self] client in
            defer { self?.tagEdits += 1; self?.reloadGenres() }
            var genres: [MediaItem] = []
            for name in add { genres.append(try await client.genre(named: name)) }
            var songs: [MediaItem] = []
            for item in items {
                if item.kind == .track { songs.append(item); continue }
                var offset = 0
                while true {
                    let page = try await client.tracks(in: item, offset: offset)
                    songs += page
                    offset += page.count
                    if page.count < Client.pageSize { break }
                }
            }
            var failed = 0
            for (index, song) in songs.enumerated() {
                do { try await client.tag(song, add: genres, remove: remove) } catch {
                    failed += 1
                    // hỏng hết thì báo đúng lỗi của server, ví dụ tài khoản không có quyền
                    if failed == songs.count { throw error }
                }
                if songs.count > 1, index % 5 == 4 { self?.show("Đang gắn thể loại \(index + 1)/\(songs.count)…", seconds: 600) }
            }
            self?.show(failed > 0 ? "Đã gắn \(songs.count - failed) bài, \(failed) bài bị lỗi." : songs.count == 1 ? "Đã lưu thể loại." : "Đã gắn thể loại cho \(songs.count) bài.")
        }
    }
}

struct TagPanel: View {
    @Environment(Store.self) private var store
    let items: [MediaItem]
    @State private var before: [MediaItem] = []
    @State private var picked: [String] = []
    @State private var name = ""
    @State private var loading = false
    @FocusState private var typing: Bool

    private var single: MediaItem? { items.count == 1 && items[0].kind == .track ? items[0] : nil }
    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var suggestions: [String] {
        let names = store.genres.map(\.name).filter { genre in !picked.contains { same($0, genre) } }
        return Array(names.filter { clean.isEmpty || $0.localizedStandardContains(clean) }.prefix(14))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Gắn thể loại").font(.title3.bold())
            Text(single.map(\.title) ?? "Mọi bài trong \(items.map(\.title).joined(separator: ", "))").foregroundStyle(.secondary).lineLimit(2)
            if !picked.isEmpty {
                Flow { ForEach(picked, id: \.self) { genre in chip(genre, on: true) { picked.removeAll { $0 == genre } } } }
            }
            TextField("Thể loại, ví dụ Drill", text: $name).focused($typing).inputBox().onSubmit { clean.isEmpty ? save() : pick(clean) }
            if !suggestions.isEmpty { Flow { ForEach(suggestions, id: \.self) { genre in chip(genre, on: false) { pick(genre) } } } }
            Text("Nhãn lưu trên Music Assistant. Bài chưa có trong thư viện sẽ được lưu vào thư viện.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("Huỷ") { store.dialog = nil }.buttonStyle(.pill)
                Button("Lưu", action: save).buttonStyle(.pillProminent).disabled(loading || !changed)
            }
        }
        .padding(22).frame(width: 400)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 30, y: 14)
        .task {
            typing = true
            guard let single, let client = store.client else { return }
            loading = true
            before = (try? await client.genres(of: single)) ?? []
            picked = before.map(\.name) + picked.filter { name in !before.contains { same($0.name, name) } }
            loading = false
        }
        .onKeys { event in
            if event.keyCode == 53 { store.dialog = nil; return true }
            return false
        }
        .accessibilityAddTraits(.isModal)
    }

    private func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: .caseInsensitive) == .orderedSame }
    private var added: [String] { (clean.isEmpty || picked.contains { same($0, clean) } ? picked : picked + [clean]).filter { name in !before.contains { same($0.name, name) } } }
    private var removed: [MediaItem] { before.filter { genre in !picked.contains { same($0, genre.name) } } }
    private var changed: Bool { !added.isEmpty || !removed.isEmpty }

    private func pick(_ genre: String) {
        if !picked.contains(where: { same($0, genre) }) { picked.append(store.genres.first { same($0.name, genre) }?.name ?? genre) }
        name = ""
        typing = true
    }

    private func save() {
        guard !loading, changed else { return }
        let (add, remove) = (added, removed)
        store.dialog = nil
        store.tag(items, add: add, remove: remove)
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).lineLimit(1)
                Image(systemName: on ? "xmark" : "plus").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 12, weight: .medium)).padding(.horizontal, 11).frame(height: 26)
            .background(on ? AnyShapeStyle(.tint.opacity(0.25)) : AnyShapeStyle(.primary.opacity(0.08)), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityLabel(on ? "Gỡ \(title)" : "Thêm \(title)")
    }
}

/// Xếp các nhãn thành hàng, hết chỗ thì xuống dòng.
private struct Flow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: place(subviews, width).last.map { $0.maxY } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, _ width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0
        return subviews.map { view in
            var size = view.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width { x = 0; y += size.height + spacing }
            defer { x += size.width + spacing }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}
