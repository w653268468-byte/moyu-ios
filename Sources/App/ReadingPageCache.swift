import SwiftUI
import UIKit
import CoreText

/// Foreground reading and look-ahead use the exact same typography and viewport.
/// A downloaded chapter is not ready to display until its pagination is ready too.
@MainActor final class ReadingPageCache {
    static let shared = ReadingPageCache()
    struct Layout {
        let text: NSAttributedString
        let ranges: [NSRange]
        var reused = false
    }
    private struct Key: Hashable {
        let text: String
        let settings: String
    }
    private var values: [Key: Layout] = [:]
    private var order: [Key] = []
    private var running: [Key: Task<Layout, Error>] = [:]
    private var generation = UUID()
    private var memoryObserver: NSObjectProtocol?
    init() {
        memoryObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clear() }
        }
    }
    deinit { if let memoryObserver { NotificationCenter.default.removeObserver(memoryObserver) } }
    func clear() { generation = UUID(); values.removeAll(); order.removeAll(); ReadingTextCache.shared.clear() }

    static func pageSize(viewport: CGSize, text: String, title: String, style: ReadingStyle) -> CGSize {
        let safe = ReaderViewport.safeInsets
        let side = max(safe.left, safe.right)
        let heading = style.showChapterTitle && !text.hasPrefix(title)
        let horizontal = CGFloat(style.horizontalMargin)
        let vertical = CGFloat(style.verticalMargin)
        let headingHeight: CGFloat = heading ? 28 : 0
        let width = max(CGFloat(40), min(CGFloat(760), viewport.width) - (horizontal + side) * 2)
        let height = max(CGFloat(40), viewport.height - vertical * 2 - safe.top - safe.bottom - 26 - headingHeight)
        return CGSize(width: width, height: height)
    }

    private func key(text: String, size: CGSize, style: ReadingStyle) -> Key {
        Key(text: TextPagination.readingText(text), settings: "\(size.width)-\(size.height)-\(style.uiFont.fontName)-\(style.fontSize)-\(style.lineSpacing)-\(style.paragraphSpacing)-\(style.indent)-\(style.letterSpacing)-\(style.paperName)")
    }
    func cached(text: String, size: CGSize, style: ReadingStyle) -> Layout? {
        values[key(text: text, size: size, style: style)]
    }

    func layout(text: String, size: CGSize, style: ReadingStyle) async throws -> Layout {
        let key = key(text: text, size: size, style: style), revision = generation
        if var value = values[key] { touch(key); value.reused = true; return value }
        let task: Task<Layout, Error>
        if let existing = running[key] { task = existing }
        else {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = style.lineSpacing
            paragraph.paragraphSpacing = style.paragraphSpacing
            paragraph.firstLineHeadIndent = style.indent ? style.fontSize * 2 : 0
            paragraph.lineBreakMode = .byWordWrapping
            let font = CTFontCreateWithName(style.uiFont.fontName as CFString, style.fontSize, nil)
            let value = NSAttributedString(string: TextPagination.readingText(text), attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor(style.paper.ink).cgColor,
                .paragraphStyle: paragraph, .kern: style.letterSpacing
            ])
            task = Task.detached(priority: .userInitiated) {
                Layout(text: value, ranges: try TextPagination.ranges(value, size: size))
            }
            running[key] = task
        }
        do {
            let result = try await task.value
            running[key] = nil
            // Keep long chapters on disk; bound the additional, fully laid-out memory.
            if result.text.length <= 150_000, revision == generation {
                values[key] = result; touch(key)
                while order.count > 8 || memoryCost > 8 * 1024 * 1024 {
                    values.removeValue(forKey: order.removeFirst())
                }
            }
            try Task.checkCancellation()
            return result
        } catch { running[key] = nil; throw error }
    }

    private var memoryCost: Int {
        var total = 0
        for value in values.values { total += value.text.length * 8; total += value.ranges.count * 16 }
        return total
    }
    private func touch(_ key: Key) { order.removeAll { $0 == key }; order.append(key) }
}
