// Danh sách link đang chờ. Không biết gì về Model, để thử riêng được.
import Foundation

struct Job: Codable, Identifiable, Equatable {
    enum State: String, Codable { case waiting, running, failed, choose }
    var id = UUID()
    /// Link bài đăng / video / ảnh, hoặc file:// của file được thả vào.
    var link: String
    var state = State.waiting
    var note = ""
    /// Bài có nhiều video: lấy hết, khỏi hỏi.
    var all = false

    var title: String {
        guard let u = URL(string: link), u.scheme != nil else { return link }
        return u.isFileURL ? u.lastPathComponent : (u.host() ?? "") + u.path
    }
}

enum JobResult { case done, choose(Int) }

@MainActor
final class JobList: ObservableObject {
    @Published private(set) var jobs: [Job] = [] { didSet { save() } }
    private(set) var running = false
    private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        let old = store.data(forKey: "jobs").flatMap { try? JSONDecoder().decode([Job].self, from: $0) } ?? []
        // App tắt khi đang tải dở thì làm lại từ đầu
        jobs = old.map { var j = $0; if j.state == .running { j.state = .waiting }; return j }
    }

    private func save() { store.set(try? JSONEncoder().encode(jobs), forKey: "jobs") }

    var left: Int { jobs.filter { $0.state == .waiting || $0.state == .running }.count }

    /// Link đang có trong hàng thì không xếp thêm; link từng lỗi thì chạy lại.
    @discardableResult
    func add(_ link: String) -> Bool {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        if let i = jobs.firstIndex(where: { $0.link == text }) {
            guard jobs[i].state == .failed else { return false }
            retry(jobs[i].id)
            return true
        }
        jobs.append(Job(link: text))
        return true
    }

    func remove(_ id: UUID) { jobs.removeAll { $0.id == id && $0.state != .running } }
    func retry(_ id: UUID) { change(id) { $0.state = .waiting; $0.note = "" } }
    func takeAll(_ id: UUID) { change(id) { $0.state = .waiting; $0.all = true; $0.note = "" } }

    private func change(_ id: UUID, _ edit: (inout Job) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        var j = jobs[i]
        edit(&j)
        jobs[i] = j
    }

    /// Làm lần lượt đến khi hết việc chờ; một việc lỗi không chặn việc sau. Trả về số xong và số lỗi.
    func run(_ work: (Job) async throws -> JobResult) async -> (done: Int, failed: Int)? {
        guard !running else { return nil }
        running = true
        defer { running = false }
        var done = 0, failed = 0
        while let next = jobs.first(where: { $0.state == .waiting }) {
            change(next.id) { $0.state = .running }
            do {
                switch try await work(next) {
                case .done:
                    done += 1
                    jobs.removeAll { $0.id == next.id }
                case .choose(let n):
                    change(next.id) { $0.state = .choose; $0.note = "\(n)" }
                }
            } catch {
                failed += 1
                change(next.id) { $0.state = .failed; $0.note = error.localizedDescription }
            }
        }
        return (done, failed)
    }
}
