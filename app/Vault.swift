// Lõi của khu ẩn. Không biết gì về giao diện hay Model, để thử riêng được.
//
// vault/meta.json     khoá chính, đã bọc bằng mật khẩu / mã khôi phục / vân tay
// vault/index.bin     danh sách mục (tên, loại, dấu đã đẩy…), mã hoá
// vault/<mã>.bin      từng file, mã hoá
// .hidden/<loại>/     mục "chỉ ẩn", file để nguyên
import Foundation
import CommonCrypto
import CryptoKit
import LocalAuthentication
import Security

final class Vault: @unchecked Sendable {
    /// Thư mục trong thư viện và đuôi file của từng loại.
    enum Kind: String, Codable, CaseIterable {
        case gif, mp4, sticker, img
        var ext: String { switch self { case .gif: "gif"; case .mp4: "mp4"; case .sticker: "webm"; case .img: "png" } }
    }

    struct File: Codable, Equatable {
        var kind: Kind
        var stored: String // tên trong vault/ hoặc trong .hidden/<loại>/
        var size: Int
        var date: Date
    }

    struct Entry: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        var name: String
        var encrypted: Bool
        var files: [File]
        var categories: [String] = []
        var emoji: String?
        var marks: [Store.PushedMark] = []

        /// File để xem: GIF, không có thì video.
        var main: File? { files.first { $0.kind == .gif } ?? files.first { $0.kind == .mp4 } }
        var video: File? { files.first { $0.kind == .mp4 } }
        var size: Int { files.reduce(0) { $0 + $1.size } }
    }

    private struct Touch: Codable { var key, peer, sealed: Data }
    private struct Meta: Codable {
        var version = 1
        var id = UUID().uuidString
        var salt: Data
        var rounds: Int
        var byPassword: Data
        var recoverySalt: Data
        var byRecovery: Data
        var touch: Touch?
    }

    static let shortest = 8
    let root: URL
    private let rounds: Int
    private let guardian = NSRecursiveLock()
    private var master: SymmetricKey?
    private var list: [Entry] = []
    private let fm = FileManager.default
    /// Chỉ dùng khi thử: báo lỗi ngay trước khi ghi danh sách.
    var failBeforeIndex = false

    init(root: URL, rounds: Int = 600_000) {
        self.root = root
        self.rounds = rounds
    }

    private var folder: URL { root.appendingPathComponent("vault") }
    private var metaFile: URL { folder.appendingPathComponent("meta.json") }
    private var indexFile: URL { folder.appendingPathComponent("index.bin") }
    private func hidden(_ kind: Kind) -> URL { root.appendingPathComponent(".hidden/\(kind.rawValue)") }
    private func library(_ kind: Kind, _ name: String) -> URL { root.appendingPathComponent("\(kind.rawValue)/\(name).\(kind.ext)") }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        guardian.lock()
        defer { guardian.unlock() }
        return try work()
    }

    // MARK: Khoá

    var exists: Bool { fm.fileExists(atPath: metaFile.path) }
    var isOpen: Bool { locked { master != nil } }
    var entries: [Entry] { locked { list } }
    var hasTouch: Bool { (try? meta())?.touch != nil }

    private func meta() throws -> Meta {
        guard let d = try? Data(contentsOf: metaFile), let m = try? JSONDecoder().decode(Meta.self, from: d) else {
            throw AppError(String(localized: "Không đọc được khu ẩn."))
        }
        return m
    }
    private func write(_ m: Meta) throws {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(m).write(to: metaFile, options: .atomic)
    }

    private static func random(_ n: Int) -> Data { SymmetricKey(size: .init(bitCount: n * 8)).withUnsafeBytes { Data($0) } }

    private static func stretch(_ password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        // Gõ dấu kiểu nào cũng ra cùng một mật khẩu
        let text = Array(password.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }
        var out = [UInt8](repeating: 0, count: 32)
        let ok = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, text.count, s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count)
        }
        guard ok == kCCSuccess else { throw AppError(String(localized: "Không tạo được khoá.")) }
        return SymmetricKey(data: out)
    }

    private static func recoveryKey(_ code: String, salt: Data) -> SymmetricKey {
        let plain = code.uppercased().filter { $0.isLetter || $0.isNumber }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: Data(plain.utf8)), salt: salt, info: Data("recovery".utf8), outputByteCount: 32)
    }

    /// 32 ký tự (160 bit), bỏ các chữ dễ nhìn nhầm.
    private static func newCode() -> String {
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let all = random(32).map { letters[Int($0) % letters.count] }
        return stride(from: 0, to: 32, by: 4).map { String(all[$0..<$0 + 4]) }.joined(separator: "-")
    }

    private static func seal(_ data: Data, _ key: SymmetricKey, _ tag: String) throws -> Data {
        guard let d = try AES.GCM.seal(data, using: key, authenticating: Data(tag.utf8)).combined else { throw AppError(String(localized: "Không mã hoá được.")) }
        return d
    }
    private static func open(_ data: Data, _ key: SymmetricKey, _ tag: String) throws -> Data {
        try AES.GCM.open(.init(combined: data), using: key, authenticating: Data(tag.utf8))
    }

    private static func bytes(_ key: SymmetricKey) -> Data { key.withUnsafeBytes { Data($0) } }

    private func wrap(_ key: SymmetricKey, password: String) throws -> (Data, Data) {
        guard password.count >= Self.shortest else { throw AppError(String(localized: "Mật khẩu cần ít nhất \(Self.shortest) ký tự.")) }
        let salt = Self.random(16)
        return (salt, try Self.seal(Self.bytes(key), Self.stretch(password, salt: salt, rounds: rounds), "password"))
    }

    /// Tạo khu ẩn mới, mở luôn. Trả về mã khôi phục, chỉ có ở lần này.
    func create(password: String) throws -> String {
        try locked {
            guard !exists else { throw AppError(String(localized: "Đã có khu ẩn rồi.")) }
            let key = SymmetricKey(size: .bits256), code = Self.newCode(), recoverySalt = Self.random(16)
            let (salt, sealed) = try wrap(key, password: password)
            let m = Meta(salt: salt, rounds: rounds, byPassword: sealed, recoverySalt: recoverySalt,
                         byRecovery: try Self.seal(Self.bytes(key), Self.recoveryKey(code, salt: recoverySalt), "recovery"))
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // Danh sách trước, meta sau: có meta nghĩa là khu ẩn đã đủ
            try Self.seal(JSONEncoder().encode([Entry]()), key, "index").write(to: indexFile, options: .atomic)
            try write(m)
            try opened(key)
            return code
        }
    }

    func open(password: String) throws {
        let m = try meta()
        let key = try Self.stretch(password, salt: m.salt, rounds: m.rounds)
        guard let raw = try? Self.open(m.byPassword, key, "password") else { throw AppError(String(localized: "Sai mật khẩu.")) }
        try opened(SymmetricKey(data: raw))
    }

    func open(recovery code: String) throws {
        let m = try meta()
        guard let raw = try? Self.open(m.byRecovery, Self.recoveryKey(code, salt: m.recoverySalt), "recovery") else {
            throw AppError(String(localized: "Sai mã khôi phục."))
        }
        try opened(SymmetricKey(data: raw))
    }

    private func opened(_ key: SymmetricKey) throws {
        try locked {
            guard let d = try? Data(contentsOf: indexFile), let raw = try? Self.open(d, key, "index"),
                  let found = try? JSONDecoder().decode([Entry].self, from: raw) else {
                throw AppError(String(localized: "Danh sách của khu ẩn bị hỏng, chưa đụng gì tới file."))
            }
            master = key
            list = found
            try adopt()
        }
    }

    func lock() { locked { master = nil; list = [] } }

    func check(password: String) -> Bool {
        guard let m = try? meta(), let key = try? Self.stretch(password, salt: m.salt, rounds: m.rounds) else { return false }
        return (try? Self.open(m.byPassword, key, "password")) != nil
    }

    private func key() throws -> SymmetricKey {
        guard let master else { throw AppError(String(localized: "Khu ẩn đang khoá.")) }
        return master
    }

    func setPassword(_ password: String) throws {
        try locked {
            var m = try meta()
            (m.salt, m.byPassword) = try wrap(key(), password: password)
            m.rounds = rounds
            try write(m)
        }
    }

    /// Đổi mã khôi phục, mã cũ hết dùng được.
    func renewRecovery() throws -> String {
        try locked {
            var m = try meta()
            let code = Self.newCode()
            m.recoverySalt = Self.random(16)
            m.byRecovery = try Self.seal(Self.bytes(key()), Self.recoveryKey(code, salt: m.recoverySalt), "recovery")
            try write(m)
            return code
        }
    }

    // MARK: Touch ID

    static var canTouch: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    /// Khoá nằm trong chip bảo mật và chỉ chịu làm việc khi đúng vân tay hiện có trên máy.
    func enableTouch() throws {
        try locked {
            let master = try key()
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                               [.privateKeyUsage, .biometryCurrentSet], nil) else {
                throw AppError(String(localized: "Máy này không dùng được Touch ID."))
            }
            let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
            let once = P256.KeyAgreement.PrivateKey()
            let shared = try once.sharedSecretFromKeyAgreement(with: chip.publicKey)
            var m = try meta()
            m.touch = Touch(key: chip.dataRepresentation, peer: once.publicKey.x963Representation,
                            sealed: try Self.seal(Self.bytes(master), Self.touchKey(shared), "touch"))
            try write(m)
        }
    }

    func disableTouch() throws {
        var m = try meta()
        m.touch = nil
        try write(m)
    }

    private static func touchKey(_ s: SharedSecret) -> SymmetricKey {
        s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: Data("touch".utf8), outputByteCount: 32)
    }

    /// Hiện bảng Touch ID và đợi, nên gọi ở luồng nền.
    func openWithTouch(reason: String) throws {
        guard let t = try meta().touch else { throw AppError(String(localized: "Chưa bật Touch ID.")) }
        let context = LAContext()
        context.localizedReason = reason
        let chip = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: t.key, authenticationContext: context)
        let shared = try chip.sharedSecretFromKeyAgreement(with: P256.KeyAgreement.PublicKey(x963Representation: t.peer))
        try opened(SymmetricKey(data: Self.open(t.sealed, Self.touchKey(shared), "touch")))
    }

    // MARK: Cất vào, lấy ra

    private func save(_ next: [Entry]) throws {
        if failBeforeIndex { throw AppError("thử lỗi") }
        try Self.seal(JSONEncoder().encode(next), key(), "index").write(to: indexFile, options: .atomic)
        list = next
    }

    /// Cất mọi file cùng tên. Bản gốc chỉ bị xoá sau khi bản cất đã đọc lại đúng và danh sách đã ghi xong.
    @discardableResult
    func hide(_ name: String, encrypt: Bool, categories: [String] = [], emoji: String? = nil, marks: [Store.PushedMark] = []) throws -> Entry {
        try locked {
            let key = try key()
            let sources = Kind.allCases.map { ($0, library($0, name)) }.filter { fm.fileExists(atPath: $0.1.path) }
            guard !sources.isEmpty else { throw AppError(String(localized: "Không thấy file của \(name).")) }
            var entry = Entry(name: name, encrypted: encrypt, files: [], categories: categories, emoji: emoji, marks: marks)
            var undo: [() -> Void] = []
            do {
                var tail = ""
                if !encrypt {
                    var i = 2
                    while Kind.allCases.contains(where: { fm.fileExists(atPath: hidden($0).appendingPathComponent(name + tail + "." + $0.ext).path) }) { tail = "-\(i)"; i += 1 }
                }
                for (kind, url) in sources {
                    let info = try fm.attributesOfItem(atPath: url.path)
                    var file = File(kind: kind, stored: "", size: info[.size] as? Int ?? 0, date: info[.modificationDate] as? Date ?? .now)
                    if encrypt {
                        file.stored = UUID().uuidString + ".bin"
                        let to = folder.appendingPathComponent(file.stored)
                        let plain = try Data(contentsOf: url)
                        undo.append { try? self.fm.removeItem(at: to) }
                        try Self.seal(plain, key, file.stored).write(to: to, options: .atomic)
                        guard try Self.open(Data(contentsOf: to), key, file.stored) == plain else { throw AppError(String(localized: "Bản mã hoá không khớp, giữ nguyên file gốc.")) }
                    } else {
                        file.stored = name + tail + "." + kind.ext
                        let to = hidden(kind).appendingPathComponent(file.stored)
                        try fm.createDirectory(at: hidden(kind), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        try fm.moveItem(at: url, to: to)
                        undo.append { try? self.fm.moveItem(at: to, to: url) }
                    }
                    entry.files.append(file)
                }
                try save(list + [entry])
            } catch {
                undo.reversed().forEach { $0() }
                throw error
            }
            if encrypt {
                let left = sources.filter { (try? fm.removeItem(at: $0.1)) == nil }
                if !left.isEmpty { throw AppError(String(localized: "Đã mã hoá \(name) nhưng không xoá được bản gốc.")) }
            }
            return entry
        }
    }

    func data(_ entry: Entry, _ file: File) throws -> Data {
        guard entry.encrypted else { return try Data(contentsOf: hidden(file.kind).appendingPathComponent(file.stored)) }
        let key = try locked { try self.key() }
        guard let plain = try? Self.open(Data(contentsOf: folder.appendingPathComponent(file.stored)), key, file.stored) else {
            throw AppError(String(localized: "File đã mã hoá của \(entry.name) bị hỏng hoặc bị sửa."))
        }
        return plain
    }

    /// Trả về thư viện. Thư viện đã có tên đó thì thêm số vào sau; trả về tên thật sự dùng.
    func restore(_ entry: Entry) throws -> String {
        try locked {
            _ = try key()
            var name = entry.name, i = 2
            while Kind.allCases.contains(where: { fm.fileExists(atPath: library($0, name).path) }) { name = "\(entry.name)-\(i)"; i += 1 }
            var made: [URL] = []
            do {
                for file in entry.files {
                    let to = library(file.kind, name)
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    let plain = try data(entry, file)
                    made.append(to)
                    try plain.write(to: to, options: .atomic)
                    guard try Data(contentsOf: to) == plain else { throw AppError(String(localized: "Ghi ra không đúng, giữ nguyên trong khu ẩn.")) }
                    try fm.setAttributes([.modificationDate: file.date], ofItemAtPath: to.path)
                }
                try save(list.filter { $0.id != entry.id })
            } catch {
                made.forEach { try? fm.removeItem(at: $0) }
                throw error
            }
            erase(entry)
            return name
        }
    }

    func delete(_ entry: Entry) throws {
        try locked {
            try save(list.filter { $0.id != entry.id })
            erase(entry)
        }
    }

    private func erase(_ entry: Entry) {
        for f in entry.files { try? fm.removeItem(at: (entry.encrypted ? folder : hidden(f.kind)).appendingPathComponent(f.stored)) }
    }

    /// File nằm trong .hidden/ mà danh sách không có (app tắt giữa chừng) thì nhận lại, khỏi thất lạc.
    private func adopt() throws {
        var known = Set(list.filter { !$0.encrypted }.flatMap { $0.files.map { "\($0.kind.rawValue)/\($0.stored)" } })
        var lost: [String: [File]] = [:]
        for kind in Kind.allCases {
            for url in (try? fm.contentsOfDirectory(at: hidden(kind), includingPropertiesForKeys: nil)) ?? []
            where url.pathExtension == kind.ext && known.insert("\(kind.rawValue)/\(url.lastPathComponent)").inserted {
                let info = try? fm.attributesOfItem(atPath: url.path)
                lost[url.deletingPathExtension().lastPathComponent, default: []].append(
                    File(kind: kind, stored: url.lastPathComponent, size: info?[.size] as? Int ?? 0, date: info?[.modificationDate] as? Date ?? .now))
            }
        }
        if !lost.isEmpty { try save(list + lost.map { Entry(name: $0.key, encrypted: false, files: $0.value) }) }
    }

    // MARK: Chống dò

    /// Sai từ lần thứ 5 thì phải đợi: 30 giây, rồi gấp đôi mỗi lần, tối đa 15 phút.
    static func wait(after fails: Int) -> TimeInterval { fails < 5 ? 0 : min(900, 30 * pow(2, Double(min(fails - 5, 10)))) }
}
