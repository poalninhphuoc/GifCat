import AppKit
import Vision
import CoreImage

/// Đổi ảnh tĩnh (kéo thả, dán, tải từ link) thành GIF 2 giây để đi tiếp quy trình làm sticker.
/// GIF giữ được nền trong suốt, còn mp4 thì không.
enum ImageImport {
    static let exts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "tiff", "tif", "bmp", "gif"]

    static func isImage(_ url: URL) -> Bool { exts.contains(url.pathExtension.lowercased()) }

    /// Tên chưa bị file nào dùng trong thư mục (thêm -2, -3… nếu trùng).
    static func freeName(_ name: String, in folder: URL) -> String {
        var n = name, i = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(n + ".gif").path) { n = "\(name)-\(i)"; i += 1 }
        return n
    }

    /// Tên an toàn để làm tên file.
    static func cleanName(_ s: String) -> String {
        let t = s.components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters)).joined(separator: "-")
            .drop { $0 == "." }
        return t.isEmpty ? "anh" : String(t.prefix(80))
    }

    /// Ảnh gốc (chưa xoá nền) của GIF làm từ ảnh tĩnh, để xoá nền lại sau.
    static func original(_ name: String) -> URL { dir("img/\(name).png") }
    nonisolated(unsafe) private static var stillCache: [String: Bool] = [:]

    /// Xoá nền được: có ảnh gốc, hoặc GIF đứng yên (làm từ ảnh tĩnh ở bản cũ chưa lưu ảnh gốc).
    static func canCutout(_ name: String) -> Bool {
        if FileManager.default.fileExists(atPath: original(name).path) { return true }
        if let c = stillCache[name] { return c }
        let r = isStill(dir("gif/\(name).gif"))
        stillCache[name] = r
        return r
    }

    /// GIF mà mọi khung hình giống hệt nhau.
    static func isStill(_ url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        let n = CGImageSourceGetCount(src)
        guard n > 0 else { return false }
        func bytes(_ i: Int) -> Data? {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
            return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        }
        if n == 1 { return true }
        // Khung đầu có thể được lưu khác khung sau dù hình giống hệt, nên so các khung sau với nhau
        guard let second = bytes(1) else { return false }
        return Set([n / 2, n - 1]).allSatisfy { bytes($0) == second }
    }

    /// Lấy khung hình đầu của GIF đứng yên làm ảnh gốc.
    private static func extractFirstFrame(_ name: String) -> Data? {
        guard let src = CGImageSourceCreateWithURL(dir("gif/\(name).gif") as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    /// Ghi ảnh thành gif/<tên>.gif. `unique`: trùng tên thì đặt tên khác; không thì ghi đè luôn.
    @MainActor
    static func makeGif(_ image: NSImage, name: String, into folder: URL, unique: Bool = true) async throws -> URL {
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            throw AppError(String(localized: "Không đọc được ảnh này."))
        }
        let base = unique ? freeName(cleanName(name), in: folder) : cleanName(name)
        // Lưu ảnh gốc để còn xoá nền lại được
        try? FileManager.default.createDirectory(at: dir("img"), withIntermediateDirectories: true)
        try? png.write(to: original(base))
        let cutIt = UserDefaults.standard.object(forKey: "removeBG") as? Bool ?? true
        return try await makeGif(png: png, base: base, into: folder, cut: cutIt)
    }

    /// Xoá nền ảnh gốc của một GIF rồi làm lại GIF đó. false: không tách được nền.
    @MainActor
    static func recut(_ name: String) async throws -> Bool {
        var loaded = try? Data(contentsOf: original(name))
        if loaded == nil, let frame = extractFirstFrame(name) {
            try? FileManager.default.createDirectory(at: dir("img"), withIntermediateDirectories: true)
            try? frame.write(to: original(name))
            loaded = frame
        }
        guard let png = loaded else { throw AppError(String(localized: "Không đọc được ảnh này.")) }
        let cut = await Task.detached { cutout(png) }.value
        guard let cut else { return false }
        _ = try await makeGif(png: cut, base: name, into: dir("gif"), cut: false)
        return true
    }

    @MainActor
    private static func makeGif(png: Data, base: String, into folder: URL, cut: Bool) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let out = folder.appendingPathComponent(base + ".gif")
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let src = work.appendingPathComponent("in.png"), tmp = work.appendingPathComponent("out.gif")
        // Ảnh chưa trong suốt thì tách nền (nếu đang bật); tách không ra thì giữ ảnh gốc
        var data = png
        if cut { data = await Task.detached { cutout(png) ?? png }.value }
        try data.write(to: src)
        let vf = "scale='if(gte(iw,ih),min(512,iw),-2)':'if(gte(iw,ih),-2,min(512,ih))':flags=lanczos,split[a][b];"
            + "[a]palettegen=reserve_transparent=1[p];[b][p]paletteuse=alpha_threshold=128"
        let args = ["-y", "-v", "error", "-loop", "1", "-framerate", "10", "-t", "2", "-i", src.path, "-vf", vf, "-loop", "0", tmp.path]
        try await Task.detached { try ffmpeg(args) }.value
        _ = try? FileManager.default.removeItem(at: out)
        try FileManager.default.moveItem(at: tmp, to: out)
        return out
    }

    /// Giữ lại vật thể chính, xoá nền. Ảnh đã có phần trong suốt thì bỏ qua (nil).
    nonisolated static func cutout(_ png: Data) -> Data? {
        guard let rep = NSBitmapImageRep(data: png), rep.pixelsWide > 2, rep.pixelsHigh > 2 else { return nil }
        let w = rep.pixelsWide - 1, h = rep.pixelsHigh - 1
        for (x, y) in [(0, 0), (w, 0), (0, h), (w, h), (w / 2, 0), (w / 2, h), (0, h / 2), (w, h / 2)] {
            if let a = rep.colorAt(x: x, y: y)?.alphaComponent, a < 0.98 { return nil }
        }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(data: png)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        else { return nil }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let cg = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    /// Đổi video bất kỳ sang mp4 (H.264), xong hẳn mới đặt vào thư mục.
    static func toMP4(_ url: URL, into folder: URL) throws {
        let base = cleanName(url.baseName)
        var name = base, i = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".mp4").path) { name = "\(base)-\(i)"; i += 1 }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gifcat-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try ffmpeg(["-y", "-v", "error", "-i", url.path, "-map", "0:v:0", "-map", "0:a:0?", "-c:v", "libx264", "-crf", "20", "-pix_fmt", "yuv420p",
                        "-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2", "-c:a", "aac", "-movflags", "+faststart", tmp.path])
        } catch let e as AppError where e.message == String(localized: "Không đổi được ảnh này thành GIF.") {
            throw AppError(String(localized: "Không đọc được video \(url.lastPathComponent)."))
        }
        try FileManager.default.moveItem(at: tmp, to: folder.appendingPathComponent(name + ".mp4"))
    }

    private static func ffmpeg(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["ffmpeg"] + args
        var e = ProcessInfo.processInfo.environment
        e["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        p.environment = e
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus == 127 { throw AppError(String(localized: "Thiếu ffmpeg: brew install ffmpeg")) }
        if p.terminationStatus != 0 { throw AppError(String(localized: "Không đổi được ảnh này thành GIF.")) }
    }
}
