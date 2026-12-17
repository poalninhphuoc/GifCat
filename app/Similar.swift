// Dò GIF "nghi trùng" bằng hình ảnh: cùng một clip nhưng khác cỡ, khác độ nén, hoặc bị cắt ngắn.
import Foundation
import ImageIO

enum Similar {
    /// Vân tay một khung hình: 256 bit, mỗi bit là "điểm này sáng hơn điểm bên phải".
    typealias Frame = [UInt64]

    /// Khác nhau tối đa bao nhiêu bit (trên 256) thì coi là nghi trùng, khoảng 28%.
    static let limit = 72

    /// Lấy vài chục khung rải đều trong GIF.
    static func fingerprint(_ url: URL, samples: Int = 24) -> [Frame] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let count = CGImageSourceGetCount(source)
        return stride(from: 0, to: count, by: max(1, count / samples)).compactMap {
            CGImageSourceCreateImageAtIndex(source, $0, nil).flatMap(hash)
        }
    }

    private static func hash(_ image: CGImage) -> Frame? {
        var pixels = [UInt8](repeating: 0, count: 17 * 16)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 17, height: 16, bitsPerComponent: 8,
                                          bytesPerRow: 17, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 17, height: 16))
            return true
        }
        guard drawn else { return nil }
        var bits = Frame(repeating: 0, count: 4)
        for y in 0..<16 {
            for x in 0..<16 where pixels[y * 17 + x] > pixels[y * 17 + x + 1] {
                let i = y * 16 + x
                bits[i / 64] |= 1 << (i % 64)
            }
        }
        return bits
    }

    /// Số bit khác nhau: mỗi khung của bản ngắn tìm khung giống nhất bên bản dài, rồi lấy trung vị.
    static func distance(_ a: [Frame], _ b: [Frame]) -> Int {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        guard !short.isEmpty else { return .max }
        let best = short.map { x in
            long.map { y in zip(x, y).reduce(0) { $0 + ($1.0 ^ $1.1).nonzeroBitCount } }.min()!
        }.sorted()
        return best[best.count / 2]
    }

    /// Gom các vân tay gần nhau thành nhóm, trả về chỉ số; chỉ giữ nhóm từ hai trở lên.
    static func groups(_ prints: [[Frame]], names: [String] = []) -> [[Int]] {
        // Đoạn do người dùng tự cắt (đuôi -cat + giờ) giống ảnh gốc là chuyện cố ý, không tính là trùng
        let origin = names.map { $0.replacingOccurrences(of: #"(-cat\d{6})+$"#, with: "", options: .regularExpression) }
        var parent = Array(prints.indices)
        func root(_ i: Int) -> Int { parent[i] == i ? i : root(parent[i]) }
        for i in prints.indices {
            for j in prints.indices.dropFirst(i + 1) where (origin.isEmpty || origin[i] != origin[j]) && distance(prints[i], prints[j]) <= limit {
                parent[root(j)] = root(i)
            }
        }
        return Dictionary(grouping: prints.indices, by: root).values.filter { $0.count > 1 }
            .sorted { $0[0] < $1[0] }
    }
}
