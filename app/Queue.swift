import SwiftUI
import AppKit
import UserNotifications

extension Model {
    /// Xếp link (hoặc file) vào hàng rồi chạy nếu đang rảnh.
    func enqueueLinks(_ links: [String]) {
        let added = links.filter { jobs.add($0) }.count
        if added == 0 { status = String(localized: "Link này đang ở trong hàng đợi rồi.") }
        else if busy { status = String(localized: "Đã xếp hàng, còn \(jobs.left) mục chờ tải.") }
        pumpJobs()
    }

    func retryJob(_ id: UUID) { jobs.retry(id); pumpJobs() }
    func takeAllOfJob(_ id: UUID) { jobs.takeAll(id); pumpJobs() }

    /// Mở bảng chọn video của một bài trong hàng.
    func chooseJob(_ job: Job) {
        guard !busy else { return }
        jobs.remove(job.id)
        openMain?()
        link = job.link
        download()
    }

    func pumpJobs() {
        guard !jobs.running, jobs.jobs.contains(where: { $0.state == .waiting }) else { return }
        Task {
            guard let result = await jobs.run({ try await self.work($0) }) else { return }
            var text = String(localized: "Hàng đợi xong: \(result.done) mục.")
            if result.failed > 0 { text += String(localized: " \(result.failed) mục lỗi.") }
            let asks = jobs.jobs.filter { $0.state == .choose }.count
            if asks > 0 { text += String(localized: " \(asks) bài chờ bạn chọn video.") }
            status = text
            notify(text)
        }
    }

    private func idle() async { while busy { try? await Task.sleep(for: .milliseconds(200)) } }

    private func work(_ job: Job) async throws -> JobResult {
        await idle()
        // Chạy ngầm thì không tự nhảy màn hay đổi các ảnh đang chọn
        quiet = true
        defer { quiet = false }
        if let u = URL(string: job.link), u.isFileURL {
            guard FileManager.default.fileExists(atPath: u.path) else { throw AppError(String(localized: "Không còn thấy file này.")) }
            progress = Progress4()
            add([u])
            await idle()
            if progress.failed { throw AppError(status) }
            // Thả video thì chuyển GIF luôn, vì người dùng không ở cửa sổ chính để bấm
            if videoExts.contains(u.pathExtension.lowercased()), waiting > 0 {
                convert()
                await idle()
                if progress.failed { throw AppError(status) }
            }
            return .done
        }
        busy = true // giữ chỗ trong lúc đọc link
        status = String(localized: "Đang đọc link…")
        let found: [XDownload.Media]
        do { found = try await XDownload.list(job.link) } catch { busy = false; throw error }
        busy = false
        let new = found.filter { !known.contains($0.name) }
        if new.isEmpty { return .done }
        if new.count > 1 && !job.all { return .choose(new.count) }
        fetch(new)
        await idle()
        if !new.allSatisfy({ hasGif($0.name) }) { throw AppError(status) }
        return .done
    }

    /// Chỉ báo khi người dùng đang ở app khác.
    private func notify(_ text: String) {
        guard !NSApp.isActive, UserDefaults.standard.object(forKey: "notify") as? Bool ?? true else { return }
        let center = UNUserNotificationCenter.current()
        Task {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            let c = UNMutableNotificationContent()
            c.title = "GifCat"
            c.body = text
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
    }
}

/// Các link đang chờ, lỗi, hoặc cần chọn.
struct JobRows: View {
    @ObservedObject var m: Model
    @ObservedObject var list: JobList
    var limit = 4

    var body: some View {
        if !list.jobs.isEmpty {
            VStack(spacing: 6) {
                ForEach(list.jobs.prefix(limit)) { row($0).transition(Motion.slide(.leading)) }
                if list.jobs.count > limit {
                    Text("và \(list.jobs.count - limit) mục nữa").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.callout)
            .animation(Motion.smooth, value: list.jobs.map(\.id))
        }
    }

    private func row(_ job: Job) -> some View {
        HStack(spacing: 8) {
            switch job.state {
            case .running: ProgressView().controlSize(.small)
            case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
            case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
            case .choose: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
            }
            Text(job.title).lineLimit(1).truncationMode(.middle)
            if job.state == .failed { Text(job.note).foregroundStyle(.secondary).lineLimit(1).help(job.note) }
            Spacer(minLength: 4)
            if job.state == .choose {
                Button("Lấy cả \(job.note)") { m.takeAllOfJob(job.id) }
                Button("Chọn…") { m.chooseJob(job) }.disabled(m.busy)
            }
            if job.state == .failed { Button("Thử lại") { m.retryJob(job.id) } }
            if job.state != .running {
                Button { list.remove(job.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Bỏ khỏi hàng đợi")
            }
        }
        .controlSize(.small)
    }
}
