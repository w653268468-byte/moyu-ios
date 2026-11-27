import SwiftUI
import CoreText
import UIKit

private struct PageDrawing: UIViewRepresentable {
    let text: NSAttributedString
    let range: NSRange
    let ink: UIColor
    func makeUIView(context: Context) -> CoreTextPage {
        let page = CoreTextPage()
        page.backgroundColor = .clear
        page.isOpaque = false
        return page
    }
    func updateUIView(_ view: CoreTextPage, context: Context) {
        view.text = text; view.range = range; view.setNeedsDisplay()
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "reader.pageText"
        view.accessibilityLabel = text.attributedSubstring(from: range).string
    }
}

final class CoreTextPage: UIView {
    private var framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: "") as CFAttributedString)
    var text = NSAttributedString(string: "") {
        didSet {
            if oldValue !== text { framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString) }
        }
    }
    var range = NSRange(location: 0, length: 0)
    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), text.length > 0 else { return }
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: bounds, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: range.location, length: range.length), path, nil)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

private struct PaginationInput: Equatable {
    let text: String
    let settings: String
}

struct PagedReadingView: View {
    let text: String
    let title: String
    let resumeOffset: Int
    let onOffset: (Int) -> Void
    let previousChapter: () -> Void
    let nextChapter: () -> Void
    let toggleChrome: () -> Void
    let viewportChanged: (CGSize) -> Void
    private var style = ReadingStyle()
    @State private var pages: [NSRange] = []
    @State private var attributed = NSAttributedString(string: "")
    @State private var page = 0
    @State private var failure: String?
    @State private var anchor: Int?
    @State private var forward = true
    @State private var layoutID = UUID()
    @State private var paginatedText: String?
    @State private var reusedLayout = false

    init(text: String, title: String, resumeOffset: Int, onOffset: @escaping (Int) -> Void,
         previousChapter: @escaping () -> Void, nextChapter: @escaping () -> Void, toggleChrome: @escaping () -> Void, viewportChanged: @escaping (CGSize) -> Void = { _ in }) {
        self.text = text; self.title = title; self.resumeOffset = resumeOffset; self.onOffset = onOffset
        self.previousChapter = previousChapter; self.nextChapter = nextChapter; self.toggleChrome = toggleChrome; self.viewportChanged = viewportChanged
    }

    var body: some View {
        GeometryReader { geometry in
            let showTitle = style.showChapterTitle && !text.hasPrefix(title)
            // Ignoring the container safe area makes the paper full screen. Some hosting
            // configurations then report zero local insets; keep text clear of the window's
            // island/home indicator as well, including the side inset after rotation.
            let windowInsets = ReaderViewport.safeInsets
            let safeSide = max(geometry.safeAreaInsets.leading, geometry.safeAreaInsets.trailing, windowInsets.left, windowInsets.right)
            let width = max(40, min(760, geometry.size.width) - (style.horizontalMargin + safeSide) * 2)
            let top = style.verticalMargin + max(geometry.safeAreaInsets.top, windowInsets.top)
            let bottom = style.verticalMargin + max(geometry.safeAreaInsets.bottom, windowInsets.bottom)
            let height = max(40, geometry.size.height - top - bottom - 26 - (showTitle ? 28 : 0))
            let side = (geometry.size.width - width) / 2
            let warm = pages.isEmpty ? ReadingPageCache.shared.cached(text: text, size: CGSize(width: width, height: height), style: style) : nil
            let displayedRanges = pages.isEmpty ? (warm?.ranges ?? []) : pages
            let displayedText = warm?.text ?? attributed
            let displayedPage = pages.isEmpty ? (displayedRanges.lastIndex(where: { $0.location <= max(0, resumeOffset) }) ?? 0) : page
            ZStack {
                    if let failure { Text(failure).font(.callout) }
                    else if style.pageAnimation == "curl", !displayedRanges.isEmpty {
                        CurlReadingView(text: displayedText, ranges: displayedRanges, page: displayedPage, paper: UIColor(style.paper.background),
                            onPage: selectPage, previousChapter: previousChapter, nextChapter: nextChapter,
                            toggleChrome: toggleChrome,
                            contentInsets: UIEdgeInsets(top: top + (showTitle ? 28 : 0), left: side, bottom: bottom + 26, right: side),
                            title: showTitle ? title : nil, ink: UIColor(style.paper.ink)).id(layoutID)
                    } else if displayedRanges.indices.contains(displayedPage) {
                        VStack(spacing: 0) {
                            if showTitle { Text(title).font(.caption).lineLimit(1).opacity(0.6).frame(height: 28, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .leading) }
                            PageDrawing(text: displayedText, range: displayedRanges[displayedPage], ink: UIColor(style.paper.ink)).frame(width: width, height: height)
                                .accessibilityAction(named: "下一页") { move(1) }
                                .accessibilityAction(named: "上一页") { move(-1) }
                                .accessibilityAction(named: "阅读菜单") { toggleChrome() }
                            Text("\(displayedPage + 1) / \(displayedRanges.count)").font(.caption2).monospacedDigit().opacity(0.6).frame(height: 26, alignment: .bottom)
                                .accessibilityIdentifier("reader.pageIndicator")
                        }.padding(.top, top).padding(.bottom, bottom).padding(.horizontal, side)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .background(style.paper.background)
                            .id(displayedPage)
                            .transition(.asymmetric(insertion: .move(edge: forward ? .trailing : .leading), removal: .move(edge: forward ? .leading : .trailing)))
                    } else { ProgressView("正在分页…") }
                }.frame(width: geometry.size.width, height: geometry.size.height).background(style.paper.background).clipped()
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("reader.pageCanvas")
                    .gesture(DragGesture(minimumDistance: 25).onEnded { value in
                        guard style.pageAnimation != "curl" else { return }
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        move(value.translation.width < 0 ? 1 : -1)
                    }, including: style.pageAnimation == "curl" ? .none : .all)
                .overlay(alignment: .topTrailing) {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("--ui-prefetch-reader") {
                        Text(reusedLayout || warm != nil ? "layout:cached" : "layout:cold").font(.caption2).accessibilityIdentifier("prefetch.layout").allowsHitTesting(false)
                    }
                    #endif
                }
                .contentShape(Rectangle())
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).exclusively(before: SpatialTapGesture()).onEnded { value in
                    switch value {
                    case .first: toggleChrome()
                    case .second(let tap):
                        switch style.tapMap.action(x: tap.location.x, y: tap.location.y, width: geometry.size.width, height: geometry.size.height) {
                        case .previous: move(-1)
                        case .next: move(1)
                        case .menu: toggleChrome()
                        case .none: break
                        }
                    }
                })
                .onAppear { viewportChanged(geometry.size) }
                .onChange(of: geometry.size) { _, size in viewportChanged(size) }
                .task(id: PaginationInput(text: text, settings: "\(width)-\(height)-\(title)-\(style.fontSize)-\(style.fontFamily)-\(style.bold)-\(style.letterSpacing)-\(style.lineSpacing)-\(style.paragraphSpacing)-\(style.indent)-\(style.paperName)")) {
                    await repaginate(size: CGSize(width: width, height: height))
                }
        }
    }

    @MainActor private func repaginate(size: CGSize) async {
        let offset = (paginatedText == text ? anchor : nil) ?? max(0, resumeOffset)
        do {
            let prepared = try await ReadingPageCache.shared.layout(text: text, size: size, style: style)
            let value = prepared.text, layout = prepared.ranges
            try Task.checkCancellation()
            reusedLayout = prepared.reused
            attributed = value; pages = layout; layoutID = UUID(); paginatedText = text
            page = layout.lastIndex(where: { $0.location <= offset }) ?? 0
            failure = nil
            anchor = layout[page].location
            onOffset(layout[page].location)
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func move(_ delta: Int) {
        guard !pages.isEmpty else { return }
        let target = page + delta
        if target < 0 { previousChapter(); return }
        if target >= pages.count { nextChapter(); return }
        forward = delta > 0
        withAnimation(.easeOut(duration: 0.18)) { page = target }
        anchor = pages[target].location
        onOffset(pages[target].location)
    }
    private func selectPage(_ target: Int) {
        guard pages.indices.contains(target) else { return }
        page = target; anchor = pages[target].location; onOffset(pages[target].location)
    }
}
