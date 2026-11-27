import SwiftUI
import UIKit

enum ReaderViewport {
    static var safeInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }?.safeAreaInsets ?? .zero
    }
}

/// Controls float above the paper. Showing them must never resize or repaginate it.
private struct ReaderChrome<Top: View, Bottom: View>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hidden: Bool
    let paper: Paper
    let dismissControls: () -> Void
    @ViewBuilder let top: () -> Top
    @ViewBuilder let bottom: () -> Bottom

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(.container)
            .overlay {
                GeometryReader { geometry in
                    let safe = ReaderViewport.safeInsets
                    VStack(spacing: 0) {
                      if !hidden {
                        top()
                            .padding(.leading, max(geometry.safeAreaInsets.leading, safe.left))
                            .padding(.trailing, max(geometry.safeAreaInsets.trailing, safe.right))
                            .padding(.top, max(geometry.safeAreaInsets.top, safe.top))
                            .background(paper.background.opacity(0.98))
                            .overlay(alignment: .bottom) { Rectangle().fill(paper.ink.opacity(0.08)).frame(height: 0.5) }
                            .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                      }
                        Spacer(minLength: 0)
                      if !hidden {
                        VStack(spacing: 0) {
                            bottom()
                            Button(action: dismissControls) {
                                Label("收起控制栏", systemImage: "chevron.down")
                                    .font(.caption).padding(.horizontal, 16).frame(minHeight: 44)
                            }.accessibilityIdentifier("reader.hideControls")
                        }
                        .padding(.leading, max(geometry.safeAreaInsets.leading, safe.left))
                        .padding(.trailing, max(geometry.safeAreaInsets.trailing, safe.right))
                        .padding(.bottom, max(geometry.safeAreaInsets.bottom, safe.bottom))
                        .background(paper.background.opacity(0.98))
                        .overlay(alignment: .top) { Rectangle().fill(paper.ink.opacity(0.08)).frame(height: 0.5) }
                        .transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                      }
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .foregroundStyle(paper.ink)
                    .allowsHitTesting(!hidden)
                    .accessibilityHidden(hidden)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: hidden)
                }.ignoresSafeArea(.container)
            }
            .toolbar(.hidden, for: .navigationBar)
            .statusBarHidden(true)
    }
}

extension View {
    func readerChrome<Top: View, Bottom: View>(hidden: Bool, paper: Paper,
        dismissControls: @escaping () -> Void,
        @ViewBuilder top: @escaping () -> Top, @ViewBuilder bottom: @escaping () -> Bottom) -> some View {
        modifier(ReaderChrome(hidden: hidden, paper: paper, dismissControls: dismissControls, top: top, bottom: bottom))
    }
}
