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

    static func pageSize(viewport: CGSize, text: String, title: String, style: ReadingStyle) -> CGSize {
        let safe = ReaderViewport.safeInsets
        let side = max(safe.left, safe.right)
        let heading = style.showChapterTitle && !text.hasPrefix(title)
        return CGSize(width: max(40, min(760, viewport.width) - (style.horizontalMargin + side) * 2),
                      height: max(40, viewport.height - style.verticalMargin * 2 - safe.top - safe.bottom - 26 - (heading ? 28 : 0)))
    }

    private func key(text: String, size: CGSize, style: ReadingStyle) -> Key {
        Key(text: TextPagination.readingText(text), settings: "\(size.width)-\(size.height)-\(style.uiFont.fontName)-\(style.fontSize)-\(style.lineSpacing)-\(style.paragraphSpacing)-\(style.indent)-\(style.letterSpacing)-\(style.paperName)")
    }
    func cached(text: String, size: CGSize, style: ReadingStyle) -> Layout? {
        values[key(text: text, size: size, style: style)]
    }

    func layout(text: String, size: CGSize, style: ReadingStyle) async throws -> Layout {
        let key = key(text: text, size: size, style: style)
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
            if result.text.length <= 150_000 {
                values[key] = result; touch(key)
                while order.count > 8 || values.values.reduce(0, { $0 + $1.text.length * 8 + $1.ranges.count * 16 }) > 8 * 1024 * 1024 {
                    values.removeValue(forKey: order.removeFirst())
                }
            }
            try Task.checkCancellation()
            return result
        } catch { running[key] = nil; throw error }
    }

    private func touch(_ key: Key) { order.removeAll { $0 == key }; order.append(key) }
}
