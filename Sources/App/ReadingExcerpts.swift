import SwiftUI
import UIKit

struct ReadingExcerpt: Codable, Identifiable, Equatable {
    var id = UUID()
    var bookKey: String
    var bookTitle: String
    var chapterID: String?
    var chapterIndex: Int
    var chapterTitle: String
    var origin: String
    var offset: Int
    var quote: String
    var note: String
    var createdAt = Date()
}

struct ReadingSelectionContext: Identifiable {
    let id = UUID()
    let bookKey: String, bookTitle: String, chapterTitle: String, origin: String, text: String
    let chapterID: String?
    let chapterIndex: Int, offset: Int
}

@MainActor final class ReadingExcerptStore: ObservableObject {
    static let shared = ReadingExcerptStore()
    @Published private(set) var entries: [ReadingExcerpt] = []
    @Published private(set) var failure: String?
    private let file: URL
    private let writer: DeferredSnapshotWriter
    private var locked = false
    init(directory: URL = URL.documentsDirectory.appendingPathComponent("MoyuOnline")) {
        file = directory.appendingPathComponent("reading-excerpts.json")
        writer = DeferredSnapshotWriter(destination: file, backup: directory.appendingPathComponent("reading-excerpts.backup.json"))
        reload()
    }
    static func validate(_ data: Data) throws -> [ReadingExcerpt] {
        let values = try JSONDecoder().decode([ReadingExcerpt].self, from: data)
        guard values.count <= 10_000, Set(values.map(\.id)).count == values.count,
              values.allSatisfy({ !$0.bookKey.isEmpty && $0.chapterIndex >= 0 && $0.offset >= 0 && !$0.quote.isEmpty && $0.quote.count <= 5000 && $0.note.count <= 4000 }) else {
            throw SourceError.message("摘录数据无效，已保留原文件。")
        }
        return values
    }
    func reload() {
        writer.discardPendingAndWait()
        do {
            entries = FileManager.default.fileExists(atPath: file.path) ? try Self.validate(Data(contentsOf: file)) : []
            locked = false; failure = nil
        } catch { locked = true; failure = "摘录无法读取，已保留原文件并暂停写入。" }
    }
    func save(_ entry: ReadingExcerpt) throws {
        guard !locked else { throw SourceError.message(failure ?? "摘录暂不可写入。") }
        var updated = entries
        if let index = updated.firstIndex(where: { $0.id == entry.id }) { updated[index] = entry }
        else { updated.insert(entry, at: 0) }
        let data = try JSONEncoder().encode(updated)
        _ = try Self.validate(data)
        try writer.writeNow { data }
        entries = updated
    }
    #if DEBUG
    static func check(directory: URL) throws {
        let original = "🌸中文摘录，保存和重开应保留原文位置。" + String(repeating: "测试段落。", count: 20)
        let range = ReadingSelectionRange.initial(in: original, offset: 1)
        guard range.location == 0, range.length > 0, (original as NSString).substring(with: range).hasPrefix("🌸") else { throw SourceError.message("选文截断了完整字符。") }
        let store = ReadingExcerptStore(directory: directory)
        var entry = ReadingExcerpt(bookKey: "local:test", bookTitle: "测试书", chapterID: nil, chapterIndex: 0, chapterTitle: "第一章", origin: "test", offset: range.location, quote: (original as NSString).substring(with: range), note: "初始想法")
        try store.save(entry)
        guard ReadingExcerptStore(directory: directory).entries == [entry] else { throw SourceError.message("摘录重开后丢失。") }
        entry.note = "更新后的想法"; try store.save(entry)
        guard ReadingExcerptStore(directory: directory).entries.first?.note == entry.note, store.entries.count == 1 else { throw SourceError.message("编辑摘录产生重复记录。") }
        try store.delete(entry.id)
        guard ReadingExcerptStore(directory: directory).entries.isEmpty else { throw SourceError.message("摘录删除后重新出现。") }
        let invalid = directory.appendingPathComponent("reading-excerpts.json")
        try Data("invalid".utf8).write(to: invalid, options: .atomic)
        let locked = ReadingExcerptStore(directory: directory)
        do { try locked.save(entry); throw SourceError.message("损坏的摘录文件被覆盖。") }
        catch { guard (try? Data(contentsOf: invalid)) == Data("invalid".utf8) else { throw error } }
    }
    #endif
    func delete(_ id: UUID) throws {
        guard !locked else { throw SourceError.message(failure ?? "摘录暂不可写入。") }
        let updated = entries.filter { $0.id != id }
        let data = try JSONEncoder().encode(updated)
        try writer.writeNow { data }; entries = updated
    }
}

struct ReadingSelectionSheet: View {
    let context: ReadingSelectionContext
    var body: some View {
        NavigationStack {
            ReadingTextPresentation(text: context.text, title: context.chapterTitle, book: context.bookTitle, origin: context.origin) { rendered in
                ReadingSelectionEditor(text: rendered.body.text, offset: rendered.body.displayOffset(context.offset), chapter: rendered.title) { range, quote, note in
                    try ReadingExcerptStore.shared.save(ReadingExcerpt(bookKey: context.bookKey, bookTitle: context.bookTitle,
                        chapterID: context.chapterID, chapterIndex: context.chapterIndex, chapterTitle: context.chapterTitle,
                        origin: context.origin, offset: rendered.body.originalOffset(range.location), quote: quote, note: note))
                }
            }
        }
    }
}

private struct ReadingSelectionEditor: View {
    @Environment(\.dismiss) private var dismiss
    let text: String, offset: Int, chapter: String
    let save: (NSRange, String, String) throws -> Void
    @State private var range = NSRange(location: 0, length: 0)
    @State private var note = ""
    @State private var message: String?
    @State private var copied = false
    private var quote: String {
        let ns = text as NSString
        guard range.location != NSNotFound, range.location >= 0, range.length > 0, range.location <= ns.length, range.length <= ns.length - range.location else { return "" }
        return ns.substring(with: range)
    }
    var body: some View {
        VStack(spacing: 0) {
            Text(chapter).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).padding(.horizontal).padding(.top, 8)
            SelectableReadingText(text: text, offset: offset, selection: $range)
            VStack(alignment: .leading, spacing: 10) {
                Text(quote.isEmpty ? "长按正文，拖动手柄选择要保存的文字" : "已选 \(quote.count) 字")
                    .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("excerpt.selectionCount")
                TextField("添加想法（可选）", text: $note).submitLabel(.done).textFieldStyle(.roundedBorder).accessibilityIdentifier("excerpt.note")
                HStack {
                    Button(copied ? "已复制" : "复制选文", systemImage: copied ? "checkmark" : "doc.on.doc") { UIPasteboard.general.string = quote; copied = true }
                        .disabled(quote.isEmpty).accessibilityIdentifier("excerpt.copy")
                    Spacer()
                    ShareLink(item: quote + (note.isEmpty ? "" : "\n\n" + note) + "\n——" + chapter) { Label("分享", systemImage: "square.and.arrow.up") }.disabled(quote.isEmpty)
                }
            }.padding().background(.bar)
        }
        .navigationTitle("选择正文与摘录").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("保存摘录") {
                    do { try save(range, String(quote.prefix(5000)), String(note.prefix(4000))); dismiss() }
                    catch { message = error.localizedDescription }
                }.disabled(quote.isEmpty || quote.count > 5000).accessibilityIdentifier("excerpt.save")
            }
        }
        .onChange(of: range) { _, _ in copied = false }
        .alert("摘录提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("知道了") { message = nil } } message: { Text(message ?? "") }
    }
}

enum ReadingSelectionRange {
    static func initial(in text: String, offset: Int) -> NSRange {
        let ns = text as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let start = ns.rangeOfComposedCharacterSequence(at: min(max(0, offset), ns.length - 1)).location
        return ns.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: min(60, ns.length - start)))
    }
}

private struct SelectableReadingText: UIViewRepresentable {
    let text: String, offset: Int
    @Binding var selection: NSRange
    private var style = ReadingStyle()
    init(text: String, offset: Int, selection: Binding<NSRange>) {
        self.text = text; self.offset = offset; self._selection = selection
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: SelectableReadingText
        init(_ parent: SelectableReadingText) { self.parent = parent }
        func textViewDidChangeSelection(_ textView: UITextView) {
            let range = textView.selectedRange
            DispatchQueue.main.async { [weak self] in self?.parent.selection = range }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false; view.isSelectable = true; view.delegate = context.coordinator
        view.accessibilityIdentifier = "excerpt.text"
        view.backgroundColor = UIColor(style.paper.background)
        view.textColor = UIColor(style.paper.ink); view.font = style.uiFont
        view.textContainerInset = UIEdgeInsets(top: 18, left: 18, bottom: 24, right: 18)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing; paragraph.paragraphSpacing = style.paragraphSpacing
        view.attributedText = NSAttributedString(string: text, attributes: [.font: style.uiFont, .foregroundColor: UIColor(style.paper.ink), .paragraphStyle: paragraph])
        let selected = ReadingSelectionRange.initial(in: text, offset: offset)
        view.selectedRange = selected
        DispatchQueue.main.async { context.coordinator.parent.selection = selected; view.scrollRangeToVisible(selected) }
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) { context.coordinator.parent = self }
}

struct ReadingExcerptList: View {
    @ObservedObject private var store = ReadingExcerptStore.shared
    let bookKey: String
    let open: (ReadingExcerpt) throws -> Void
    @State private var search = ""
    @State private var editing: ReadingExcerpt?
    @State private var message: String?
    private var entries: [ReadingExcerpt] {
        store.entries.filter { $0.bookKey == bookKey && (search.isEmpty || ($0.quote + $0.note + $0.chapterTitle).localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        List {
            if let failure = store.failure { Text(failure).foregroundStyle(.red) }
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 8) {
                    Text(entry.chapterTitle).font(.caption).foregroundStyle(.secondary)
                    Text(entry.quote).textSelection(.enabled)
                    if !entry.note.isEmpty { Text(entry.note).font(.callout).foregroundStyle(.secondary) }
                    HStack {
                        Button("回到原文") { do { try open(entry) } catch { message = error.localizedDescription } }.accessibilityIdentifier("excerpt.open")
                        Spacer()
                        Button("编辑想法") { editing = entry }
                        ShareLink(item: entry.quote + "\n" + entry.note + "\n——" + entry.bookTitle) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("分享摘录")
                    }.buttonStyle(.borderless).font(.caption)
                }.padding(.vertical, 4).accessibilityIdentifier("excerpt.row")
                .swipeActions { Button("删除", role: .destructive) { do { try store.delete(entry.id) } catch { message = error.localizedDescription } } }
            }
        }
        .overlay { if entries.isEmpty && store.failure == nil { ContentUnavailableView("暂无摘录", systemImage: "text.quote", description: Text(search.isEmpty ? "在阅读菜单中选择正文，保存喜欢的文字和想法。" : "换个关键词试试")) } }
        .searchable(text: $search, prompt: "搜索摘录、想法或章节")
        .navigationTitle("本书摘录").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { entry in ExcerptNoteEditor(entry: entry) }
        .alert("摘录提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("知道了") { message = nil } } message: { Text(message ?? "") }
    }
}

private struct ExcerptNoteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var entry: ReadingExcerpt
    @State private var message: String?
    var body: some View {
        NavigationStack {
            Form {
                Section(entry.chapterTitle) { Text(entry.quote).textSelection(.enabled) }
                Section("我的想法") { TextEditor(text: $entry.note).frame(minHeight: 140).accessibilityIdentifier("excerpt.editNote") }
            }.navigationTitle("编辑摘录")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { do { entry.note = String(entry.note.prefix(4000)); try ReadingExcerptStore.shared.save(entry); dismiss() } catch { message = error.localizedDescription } } }
                }
                .alert("摘录提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("知道了") { message = nil } } message: { Text(message ?? "") }
        }
    }
}
