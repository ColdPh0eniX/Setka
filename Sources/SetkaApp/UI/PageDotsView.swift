import SwiftUI
import SetkaCore

struct PageDotsView: View {
    @Environment(\.setkaPalette) private var theme
    let count: Int
    let page: Int
    let reduceMotion: Bool
    let choose: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0 ..< count, id: \.self) { index in
                Button { choose(index) } label: {
                    Circle()
                        .fill(index == page ? theme.accent : theme.textDim.opacity(0.45))
                        .frame(width: 7, height: 7)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Страница \(index + 1) из \(count)",
                                              "Page \(index + 1) of \(count)"))
                .accessibilityAddTraits(index == page ? .isSelected : [])
            }
        }
        .frame(height: 20)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: page)
        .opacity(count > 1 ? 1 : 0)
        .allowsHitTesting(count > 1)
        .accessibilityHidden(count <= 1)
    }
}
