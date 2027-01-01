import AppKit
import SwiftUI

// Bộ điều khiển riêng của app, thay cho nút, thẻ, thanh trượt, ô nhập và menu mặc định của macOS.

/// Nút kính bo tròn. Không mờ đi khi cửa sổ mất tiêu điểm như nút hệ thống.
struct PillStyle: ButtonStyle {
    var prominent = false
    var circle = false
    var height: CGFloat = 34
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
            // màu nhấn ở nền tối rất sáng nên chữ phải tối
            .foregroundStyle(prominent ? (scheme == .dark ? Color.black.opacity(0.85) : .white) : configuration.role == .destructive ? .red : .primary)
            .padding(.horizontal, circle ? 0 : 15)
            .frame(minWidth: circle ? height : nil, minHeight: height)
            .background { if prominent { Capsule().fill(.tint) } }
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(.capsule)
            .opacity(enabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PillStyle {
    static var pill: PillStyle { PillStyle() }
    static var pillProminent: PillStyle { PillStyle(prominent: true) }
    static var pillCircle: PillStyle { PillStyle(circle: true) }
}

/// Dải thẻ chọn một, ô sáng trượt theo lựa chọn.
struct Segments<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var fills = false
    @Namespace private var space

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let on = value == selection
                Button { withAnimation(.snappy(duration: 0.25)) { selection = value } } label: {
                    Text(label).font(.system(size: 12.5, weight: on ? .semibold : .medium)).lineLimit(1)
                        .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, 12).frame(height: 26).frame(maxWidth: fills ? .infinity : nil)
                        .background { if on { Capsule().fill(.primary.opacity(0.13)).matchedGeometryEffect(id: "on", in: space) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3).background(.primary.opacity(0.055), in: .capsule)
    }
}

/// Thanh kéo dùng chung cho âm lượng và tua bài. Rê chuột vào thì dày lên và hiện núm; vùng bắt chuột rộng hơn phần nhìn thấy.
struct KnobTrack: View {
    let fraction: Double
    var thickness: CGFloat = 5
    var knob: CGFloat = 14
    /// Nới vùng bắt chuột ra ngoài khung, không làm đổi bố cục.
    var reach = EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
    let changed: (Double) -> Void
    var ended: () -> Void = {}
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var dragging = false

    private struct Reach: Shape {
        let edges: EdgeInsets
        func path(in rect: CGRect) -> Path {
            Path(CGRect(x: rect.minX - edges.leading, y: rect.minY - edges.top,
                        width: rect.width + edges.leading + edges.trailing, height: rect.height + edges.top + edges.bottom))
        }
    }

    var body: some View {
        let active = enabled && (hovering || dragging)
        GeometryReader { geo in
            let x = geo.size.width * min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(active ? 0.2 : 0.14))
                Capsule().fill(.tint).frame(width: x)
            }
            .frame(height: thickness + (active ? 2 : 0))
            .overlay(alignment: .leading) {
                Circle().fill(.white).overlay { Circle().strokeBorder(.black.opacity(0.1), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.3), radius: 2.5, y: 1)
                    .frame(width: knob, height: knob)
                    .scaleEffect(dragging && !Motion.reduced ? 1.2 : active || Motion.reduced ? 1 : 0.3)
                    .opacity(active ? 1 : 0)
                    .offset(x: x - knob / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Reach(edges: reach))
            .onHover { over in withAnimation(.snappy(duration: 0.18)) { hovering = over } }
            .pointerStyle(!enabled ? nil : dragging ? .grabActive : .grabIdle)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    if !dragging { withAnimation(.snappy(duration: 0.18)) { dragging = true } }
                    changed(min(max($0.location.x / max(geo.size.width, 1), 0), 1))
                }
                .onEnded { _ in
                    withAnimation(.snappy(duration: 0.18)) { dragging = false }
                    ended()
                })
        }
    }
}

struct LevelSlider: View {
    @Binding var value: Double

    var body: some View {
        KnobTrack(fraction: value / 100) { value = $0 * 100 }
            .frame(height: 18)
            .accessibilityElement().accessibilityValue("\(Int(value)) phần trăm")
            .accessibilityAdjustableAction { value = min(max(value + ($0 == .increment ? 5 : -5), 0), 100) }
    }
}

struct Spinner: View {
    @State private var turning = false
    var body: some View {
        Circle().trim(from: 0, to: 0.7).stroke(.secondary, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .frame(width: 17, height: 17)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityLabel("Đang tải")
    }
}

extension View {
    func inputBox() -> some View {
        textFieldStyle(.plain).padding(.horizontal, 12).frame(height: 34)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 11, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
    }

    /// Nhận phím khi view đang hiện, trước mọi thứ khác trong app. Trả về true là đã xử lý.
    func onKeys(_ handle: @escaping (NSEvent) -> Bool) -> some View { modifier(KeyCatcher(handle: handle)) }

    /// Biết mọi cú bấm chuột trong cửa sổ khi view đang hiện, theo toạ độ `.global`; không giữ lại cú bấm.
    func onClicks(_ handle: @escaping (CGPoint) -> Void) -> some View { modifier(ClickWatcher(handle: handle)) }

    /// Menu riêng của app khi bấm chuột phải.
    func rightClickMenu(_ entries: @escaping () -> [MenuEntry]) -> some View { modifier(RightClickMenu(entries: entries)) }
}

private struct KeyCatcher: ViewModifier {
    let handle: (NSEvent) -> Bool
    @State private var box = Box()

    @MainActor final class Box { var monitor: Any?; var handle: ((NSEvent) -> Bool)? }

    func body(content: Content) -> some View {
        box.handle = handle
        return content
            .onAppear {
                let box = box
                box.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    MainActor.assumeIsolated { box.handle?(event) == true } ? nil : event
                }
            }
            .onDisappear { if let monitor = box.monitor { NSEvent.removeMonitor(monitor) }; box.monitor = nil }
    }
}

private struct ClickWatcher: ViewModifier {
    let handle: (CGPoint) -> Void
    @State private var box = Box()

    @MainActor final class Box { var monitor: Any?; var handle: ((CGPoint) -> Void)? }

    func body(content: Content) -> some View {
        box.handle = handle
        return content
            .onAppear {
                let box = box
                box.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                    MainActor.assumeIsolated {
                        let height = event.window?.contentView?.bounds.height ?? 0
                        box.handle?(CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y))
                    }
                    return event
                }
            }
            .onDisappear { if let monitor = box.monitor { NSEvent.removeMonitor(monitor) }; box.monitor = nil }
    }
}

// MARK: Menu

struct MenuEntry: Identifiable {
    enum Kind { case action(() -> Void), submenu([MenuEntry]), divider }
    let id = UUID()
    var title = ""
    var symbol: String?
    var kind = Kind.divider
    var checked = false
    var destructive = false
    var disabled = false

    static var divider: MenuEntry { MenuEntry() }
    static func action(_ title: String, _ symbol: String? = nil, checked: Bool = false, destructive: Bool = false, disabled: Bool = false, _ run: @escaping () -> Void) -> MenuEntry {
        MenuEntry(title: title, symbol: symbol, kind: .action(run), checked: checked, destructive: destructive, disabled: disabled)
    }
    static func submenu(_ title: String, _ symbol: String? = nil, _ entries: [MenuEntry]) -> MenuEntry {
        MenuEntry(title: title, symbol: symbol, kind: .submenu(entries), disabled: entries.isEmpty)
    }

    var isDivider: Bool { if case .divider = kind { true } else { false } }
    var height: CGFloat { isDivider ? 11 : 30 }
}

/// Mỗi cửa sổ có một menu mở tại một thời điểm.
@MainActor @Observable
final class MenuCenter {
    struct Opened { let id = UUID(); let anchor: CGRect; let entries: [MenuEntry] }
    var opened: Opened?
    func open(_ entries: [MenuEntry], at anchor: CGRect) { if !entries.isEmpty { opened = Opened(anchor: anchor, entries: entries) } }
}

struct MenuHost: ViewModifier {
    @State private var center = MenuCenter()

    func body(content: Content) -> some View {
        content
            .environment(center)
            .overlay {
                GeometryReader { geo in
                    if let opened = center.opened {
                        ZStack(alignment: .topLeading) {
                            Color.clear.contentShape(.rect)
                                .onTapGesture { center.opened = nil }
                                .overlay { RightClickCatcher { _ in center.opened = nil } }
                            MenuPanel(entries: opened.entries, anchor: opened.anchor, bounds: geo.frame(in: .global)) { center.opened = nil }
                                .id(opened.id)
                        }
                        .transition(.opacity)
                    }
                }
                .ignoresSafeArea()
                .animation(.snappy(duration: 0.14), value: center.opened?.id)
            }
    }
}

private struct MenuPanel: View {
    let entries: [MenuEntry]
    let anchor: CGRect
    let bounds: CGRect
    let close: () -> Void
    @State private var path: [MenuEntry] = []
    @State private var active: UUID?
    private let width: CGFloat = 246

    private var shown: [MenuEntry] {
        if case .submenu(let inner) = path.last?.kind { inner } else { entries }
    }
    private var height: CGFloat {
        min(shown.reduce(0) { $0 + $1.height } + (path.isEmpty ? 0 : 36) + 12, bounds.height - 24)
    }
    private var origin: CGPoint {
        let x = min(max(anchor.minX - bounds.minX, 12), max(bounds.width - width - 12, 12))
        let below = anchor.maxY - bounds.minY + 5
        let above = anchor.minY - bounds.minY - height - 5
        let y = below + height <= bounds.height - 12 ? below : above >= 12 ? above : bounds.height - height - 12
        return CGPoint(x: x, y: max(y, 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let parent = path.last {
                Button { back() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold)).frame(width: 18)
                        Text(parent.title).fontWeight(.semibold).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).frame(height: 30).contentShape(.rect)
                }
                .buttonStyle(.plain)
                Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5).padding(.horizontal, 9).padding(.bottom, 5)
            }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 0) { ForEach(shown) { row($0).id($0.id) } }
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: active) { if let active { scroll.scrollTo(active) } }
            }
        }
        .font(.system(size: 13))
        .padding(6).frame(width: width, height: height)
        .glassEffect(.regular, in: .rect(cornerRadius: 17, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
        .offset(x: origin.x, y: origin.y)
        .animation(.snappy(duration: 0.2), value: path.count)
        .onKeys(key)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    @ViewBuilder private func row(_ entry: MenuEntry) -> some View {
        if entry.isDivider {
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 0.5).padding(.horizontal, 9).frame(height: entry.height)
        } else {
            let on = active == entry.id && !entry.disabled
            Button { run(entry) } label: {
                HStack(spacing: 8) {
                    Image(systemName: entry.symbol ?? "circle").font(.system(size: 12.5)).opacity(entry.symbol == nil ? 0 : 0.8).frame(width: 18)
                    Text(entry.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if entry.checked { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.tint) }
                    if case .submenu = entry.kind { Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary) }
                }
                .foregroundStyle(entry.destructive ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                .padding(.horizontal, 9).frame(height: entry.height)
                .background(on ? AnyShapeStyle(entry.destructive ? Color.red.opacity(0.14) : Color.primary.opacity(0.1)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(entry.disabled).opacity(entry.disabled ? 0.4 : 1)
            .onHover { if $0 { active = entry.id } else if active == entry.id { active = nil } }
            .accessibilityAddTraits(entry.checked ? .isSelected : [])
        }
    }

    private func run(_ entry: MenuEntry) {
        guard !entry.disabled else { return }
        switch entry.kind {
        case .action(let work): close(); work()
        case .submenu: path.append(entry); active = nil
        case .divider: break
        }
    }

    private func back() { active = path.popLast()?.id }

    private func key(_ event: NSEvent) -> Bool {
        let usable = shown.filter { !$0.isDivider && !$0.disabled }
        let index = usable.firstIndex { $0.id == active }
        switch event.keyCode {
        case 53: close()
        case 125: if !usable.isEmpty { active = usable[((index ?? -1) + 1) % usable.count].id }
        case 126: if !usable.isEmpty { active = usable[((index ?? 0) + usable.count - 1) % usable.count].id }
        case 123: if path.isEmpty { close() } else { back() }
        case 124: if let index, case .submenu = usable[index].kind { run(usable[index]) }
        case 36, 76, 49: if let index { run(usable[index]) }
        default: return false
        }
        return true
    }
}

/// Nút mở menu ngay dưới (hoặc trên) nó.
struct MenuButton<Label: View>: View {
    @Environment(MenuCenter.self) private var center
    let entries: () -> [MenuEntry]
    @ViewBuilder let label: Label
    @State private var frame = CGRect.zero

    var body: some View {
        Button { center.open(entries(), at: frame) } label: { label }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
    }
}

private struct RightClickMenu: ViewModifier {
    @Environment(MenuCenter.self) private var center
    let entries: () -> [MenuEntry]

    func body(content: Content) -> some View {
        content
            .overlay { RightClickCatcher { center.open(entries(), at: CGRect(origin: $0, size: .zero)) } }
            .accessibilityAction(named: "Mở menu") { center.open(entries(), at: CGRect(x: 300, y: 200, width: 0, height: 0)) }
    }
}

/// Chỉ nhận chuột phải (hoặc Control + bấm); mọi thao tác khác đi xuyên xuống view bên dưới.
private struct RightClickCatcher: NSViewRepresentable {
    let action: (CGPoint) -> Void

    final class Catcher: NSView {
        var action: ((CGPoint) -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent,
                  event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) else { return nil }
            return super.hitTest(point)
        }
        override func rightMouseDown(with event: NSEvent) { fire(event) }
        override func mouseDown(with event: NSEvent) { fire(event) }
        private func fire(_ event: NSEvent) {
            guard let root = event.window?.contentViewController?.view else { return }
            let p = root.convert(event.locationInWindow, from: nil)
            action?(CGPoint(x: p.x, y: root.isFlipped ? p.y : root.bounds.height - p.y))
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }
}
