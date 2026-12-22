import SwiftUI

/// Hộp hỏi đang mở: tạo loại mới (gắn luôn cho `tagging`), đổi tên, hoặc xoá.
enum CategoryDialog: Equatable {
    case new(tagging: [String])
    case rename(String)
    case delete(String)
}

extension Model {
    func reloadCategories() {
        let names = store.categories().sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if names != categories { categories = names }
        let tagged = Dictionary(uniqueKeysWithValues: names.map { ($0, store.members($0)) })
        if tagged != members { members = tagged }
    }

    /// Cả nhóm đã có loại này thì gỡ, còn không thì gắn cho đủ.
    func toggleCategory(_ category: String, for names: [String]) {
        let has = members[category] ?? []
        let remove = names.allSatisfy { has.contains($0) }
        for name in names { remove ? store.removeTag(name, category) : store.addTag(name, category) }
        reloadCategories()
        status = remove ? String(localized: "Đã gỡ loại “\(category)” khỏi \(names.count) ảnh.")
                        : String(localized: "Đã gắn loại “\(category)” cho \(names.count) ảnh.")
    }

    /// Tên trùng (không phân biệt hoa thường) thì dùng lại loại đã có.
    private func existing(_ name: String) -> String? {
        categories.first { $0.compare(name, options: .caseInsensitive) == .orderedSame }
    }

    func createCategory(_ raw: String, tagging names: [String]) {
        let typed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        let name = existing(typed) ?? typed
        store.addCategory(name)
        for n in names { store.addTag(n, name) }
        reloadCategories()
        if !names.isEmpty { status = String(localized: "Đã gắn loại “\(name)” cho \(names.count) ảnh.") }
    }

    func renameCategory(_ old: String, to raw: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return }
        if let other = existing(new), other != old { status = String(localized: "Đã có loại tên này."); return }
        store.renameCategory(old, to: new)
        reloadCategories()
        if section == .category(old) { section = .category(new) }
    }

    func removeCategory(_ name: String) {
        if section == .category(name) { section = .all }
        store.removeCategory(name)
        reloadCategories()
    }
}

/// Danh sách loại trong menu: dấu tích là cả nhóm đã có; mới một phần thì ghi số ảnh đã có.
struct CategoryMenu: View {
    @ObservedObject var m: Model
    let names: [String]

    var body: some View {
        ForEach(m.categories, id: \.self) { c in
            let has = m.members[c] ?? []
            let count = names.filter { has.contains($0) }.count
            // Menu của macOS giấu biểu tượng, nên dùng Toggle để có dấu tích
            Toggle(count > 0 && count < names.count ? "\(c)  (\(count)/\(names.count))" : c,
                   isOn: Binding(get: { !names.isEmpty && count == names.count }, set: { _ in m.toggleCategory(c, for: names) }))
        }
        if !m.categories.isEmpty { Divider() }
        Button { m.categoryDialog = .new(tagging: names) } label: { Label("Loại mới…", systemImage: "plus") }
    }
}

/// Sửa / xoá một loại (bấm chuột phải).
struct CategoryActions: View {
    @ObservedObject var m: Model
    let name: String

    var body: some View {
        Button { m.categoryDialog = .rename(name) } label: { Label("Đổi tên", systemImage: "pencil") }
        Button(role: .destructive) { m.categoryDialog = .delete(name) } label: { Label("Xoá loại…", systemImage: "trash") }
    }
}

struct CategoryDialogs: ViewModifier {
    @ObservedObject var m: Model
    @State private var text = ""

    private var naming: Bool {
        switch m.categoryDialog {
        case .new, .rename: true
        default: false
        }
    }
    private var deleting: String? {
        if case .delete(let name) = m.categoryDialog { name } else { nil }
    }

    func body(content: Content) -> some View {
        content
            .background {
                Color.clear.alert(title, isPresented: Binding(get: { naming }, set: { if !$0 && naming { m.categoryDialog = nil } })) {
                    TextField("Tên loại, ví dụ Mèo", text: $text)
                    Button("Lưu") {
                        switch m.categoryDialog {
                        case .new(let names): m.createCategory(text, tagging: names)
                        case .rename(let old): m.renameCategory(old, to: text)
                        default: break
                        }
                        m.categoryDialog = nil
                    }
                    Button("Huỷ", role: .cancel) { m.categoryDialog = nil }
                }
            }
            .background {
                Color.clear.alert(String(localized: "Xoá loại “\(deleting ?? "")”?"),
                                  isPresented: Binding(get: { deleting != nil }, set: { if !$0 && deleting != nil { m.categoryDialog = nil } })) {
                    Button("Xoá", role: .destructive) {
                        if let name = deleting { m.removeCategory(name) }
                        m.categoryDialog = nil
                    }
                    Button("Huỷ", role: .cancel) { m.categoryDialog = nil }
                } message: { Text("Ảnh vẫn giữ nguyên, chỉ bỏ nhãn loại.") }
            }
            .onChange(of: m.categoryDialog) {
                if case .rename(let old) = m.categoryDialog { text = old } else { text = "" }
            }
    }

    private var title: String {
        if case .rename = m.categoryDialog { String(localized: "Đổi tên loại") } else { String(localized: "Loại mới") }
    }
}
