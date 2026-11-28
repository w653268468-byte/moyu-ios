import SwiftUI

/// Must live below searchable so the environment action ends its search session.
struct CatalogCurrentButton: View {
    @Environment(\.dismissSearch) private var dismissSearch
    let locate: () -> Void
    var body: some View {
        Button("定位当前章") {
            dismissSearch()
            locate()
        }.accessibilityIdentifier("catalog.current")
    }
}

struct ChapterOrderPicker: View {
    @Binding var descending: Bool
    var body: some View {
        Picker("目录顺序", selection: $descending) {
            Text("正序").tag(false)
            Text("倒序").tag(true)
        }.pickerStyle(.segmented).accessibilityIdentifier("catalog.order")
    }
}
