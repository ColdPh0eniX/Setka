import SwiftUI

/// Строка поиска: настоящее поле ввода. Печатать можно и «с ходу» —
/// фокус ставится при показе оверлея и по клику.
struct SearchBarView: View {
    @ObservedObject private var state = AppState.shared
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textDim)

            TextField("Поиск", text: $state.searchQuery)
                .textFieldStyle(.plain)
                .font(.ui(14))
                .foregroundStyle(Theme.text)
                .tint(Theme.accent)
                .focused($focused)
                .frame(width: 210)

            Button {
                state.searchQuery = ""
                focused = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textDim)
            }
            .buttonStyle(.plain)
            .opacity(state.searchQuery.isEmpty ? 0 : 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill(Theme.surface.opacity(0.82)))
        .overlay(
            // Грань стекла: тонкая линия, при активном поиске — шампань.
            Capsule().strokeBorder(
                state.searchQuery.isEmpty ? Theme.line : Theme.accent.opacity(0.6),
                lineWidth: 1
            )
        )
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onAppear { focused = true }
        .onChange(of: state.overlayIsVisible) {
            if state.overlayIsVisible { focused = true }
        }
    }
}
