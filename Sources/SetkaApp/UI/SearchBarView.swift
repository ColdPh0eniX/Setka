import SwiftUI
import SetkaCore

/// Строка поиска: настоящее поле ввода. Печатать можно и «с ходу» —
/// фокус ставится при показе оверлея и по клику.
struct SearchBarView: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject private var state = AppState.shared
    @FocusState private var focused: Bool

    var body: some View {
        let prompt = L10n.text("Поиск", "Search")
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textDim)

            TextField(prompt, text: $state.searchQuery, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.ui(14))
                .foregroundStyle(theme.text)
                .tint(theme.accent)
                .accessibilityLabel(prompt)
                .focused($focused)
                .frame(width: 210, height: 22)
                .overlay(alignment: .leading) {
                    if state.searchQuery.isEmpty {
                        Text(prompt)
                            .font(.ui(14))
                            .foregroundStyle(theme.textDim)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }

            Button {
                state.searchQuery = ""
                focused = true
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textDim)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text("Очистить поиск", "Clear search"))
            .accessibilityHidden(state.searchQuery.isEmpty)
            .opacity(state.searchQuery.isEmpty ? 0 : 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule(style: .circular).fill(theme.surface.opacity(0.82)))
        .overlay(
            // Грань стекла: тонкая линия, при активном поиске — шампань.
            Capsule(style: .circular).strokeBorder(
                state.searchQuery.isEmpty ? theme.line : theme.accent.opacity(0.6),
                lineWidth: 1
            )
        )
        .contentShape(Capsule(style: .circular))
        .onTapGesture { focused = true }
        .onChange(of: state.overlayIsVisible && !state.showingWelcome && !state.showingInfo &&
                  !state.showPageManager && state.settingsPreview == nil, initial: true) { _, available in
            focused = available
        }
    }
}
