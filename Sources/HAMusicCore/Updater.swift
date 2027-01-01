import CryptoKit
import Foundation
import Security

/// Bản mới trên GitHub Releases.
public struct Release: Equatable, Sendable {
    public let version: String
    public let notes: String
    public let zip: URL
    /// SHA-256 do GitHub tính khi nhận file.
    public let sha256: String

    public init(version: String, notes: String, zip: URL, sha256: String) {
        self.version = version; self.notes = notes; self.zip = zip; self.sha256 = sha256
    }
}

public enum UpdateError: LocalizedError {
    case server(Int), damaged, wrongApp, notWritable, failed(String)

    public var errorDescription: String? {
        switch self {
        case .server(let code): "GitHub trả lỗi \(code), thử lại sau."
        case .damaged: "File cập nhật bị hỏng hoặc sai chữ ký, đã bỏ qua."
        case .wrongApp: "File cập nhật không phải HA Music, đã bỏ qua."
        case .notWritable: "Không ghi được vào thư mục chứa app. Chuyển HA Music vào Applications rồi thử lại."
        case .failed(let text): "Không cập nhật được: \(text)"
        }
    }
}

public enum Updater {
    static let latest = URL(string: "https://api.github.com/repos/leolionart/ha-music/releases/latest")!

    /// Chỉ nhận bản ký bằng chứng chỉ của HA Music, để file lạ trên GitHub cũng không cài được.
    static let signature = #"identifier "studio.naai.nhip" and certificate leaf = H"a5194bd6319335d552363bc4d7dcd71d1d57d04e""#

    public static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    /// Bản mới nhất, hoặc nil khi chưa phát hành bản nào có file zip kèm mã SHA-256.
    public static func check() async throws -> Release? {
        var request = URLRequest(url: latest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { return nil }
        guard code == 200 else { throw UpdateError.server(code) }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> Release? {
        struct Body: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL; let digest: String? }
            let tag_name: String; let body: String?; let assets: [Asset]
        }
        let body = try JSONDecoder().decode(Body.self, from: data)
        guard let asset = body.assets.first(where: { $0.name.hasSuffix(".zip") }), asset.browser_download_url.scheme == "https",
              let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
        let version = body.tag_name.hasPrefix("v") ? String(body.tag_name.dropFirst()) : body.tag_name
        return Release(version: version, notes: body.body ?? "", zip: asset.browser_download_url, sha256: String(digest.dropFirst(7)))
    }

    /// Tải, kiểm tra rồi thay app tại `bundle`. App cũ chỉ bị thay khi bản mới đã sẵn sàng.
    /// `progress` nhận phần đã tải, từ 0 đến 1; tới 1 là đang kiểm tra và thay app.
    public static func install(_ release: Release, over bundle: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let watcher = DownloadWatcher(progress)
        let (file, response) = try await URLSession.shared.download(from: release.zip, delegate: watcher)
        defer { try? FileManager.default.removeItem(at: file) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw UpdateError.server(code) }
        progress(1)
        try install(zip: file, release, over: bundle)
    }

    static func install(zip: URL, _ release: Release, over bundle: URL, signature: String = signature) throws {
        let files = FileManager.default
        guard files.isWritableFile(atPath: bundle.deletingLastPathComponent().path), !bundle.path.contains("/AppTranslocation/") else { throw UpdateError.notWritable }
        let digest = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard digest == release.sha256.lowercased() else { throw UpdateError.damaged }

        // cùng ổ đĩa với app để bước thay cuối là đổi tên, không phải chép dở dang
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        defer { try? files.removeItem(at: folder) }
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              let app = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" })
        else { throw UpdateError.damaged }

        guard let old = info(bundle), let new = info(app), new.id == old.id, new.version == release.version else { throw UpdateError.wrongApp }
        guard isSigned(app, signature) else { throw UpdateError.damaged }
        _ = try files.replaceItemAt(bundle, withItemAt: app)
    }

    /// Đọc thẳng Info.plist, vì `Bundle` nhớ nội dung cũ.
    static func info(_ app: URL) -> (id: String, version: String)? {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String, let version = plist["CFBundleShortVersionString"] as? String else { return nil }
        return (id, version)
    }

    private static func isSigned(_ app: URL, _ signature: String) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(signature as CFString, [], &requirement) == errSecSuccess else { return false }
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }

    /// Chờ tiến trình `pid` thoát rồi mở app; quá 10 giây chưa thoát thì buộc dừng, để không kẹt giữa hai bản. Đường dẫn đi qua tham số nên ký tự lạ không chạy thành lệnh.
    public static func reopen(_ bundle: URL, after pid: Int32) throws {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "n=0; while kill -0 \"$1\" 2>/dev/null; do n=$((n+1)); [ $n -eq 50 ] && kill -9 \"$1\"; sleep 0.2; done; exec /usr/bin/open \"$2\"", "sh", String(pid), bundle.path]
        try shell.run()
    }
}

/// Bản async của `download` không báo số byte qua delegate, nên theo dõi `progress` của tác vụ.
private final class DownloadWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(min(progress.fractionCompleted, 0.99)) }
    }
}
