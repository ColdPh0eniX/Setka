import SwiftUI

/// Строка поиска: настоящее поле ввода. Печатать можно и «с ходу» —
/// фокус ставится при показе оверлея и по клику.
struct SearchBarView: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject private var state = AppState.shared
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(theme.textDim)

            TextField("Поиск", text: $state.searchQuery, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(.ui(14))
                .foregroundStyle(theme.text)
                .tint(theme.accent)
                .accessibilityLabel("Поиск")
                .focused($focused)
                .frame(width: 210, height: 22)
                .overlay(alignment: .leading) {
                    if state.searchQuery.isEmpty {
                        Text("Поиск")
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
            .opacity(state.searchQuery.isEmpty ? 0 : 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Capsule().fill(theme.surface.opacity(0.82)))
        .overlay(
            // Грань стекла: тонкая линия, при активном поиске — шампань.
            Capsule().strokeBorder(
                state.searchQuery.isEmpty ? theme.line : theme.accent.opacity(0.6),
                lineWidth: 1
            )
        )
        .contentShape(Capsule())
        .onTapGesture { focused = true }
        .onAppear { focused = !state.showPageManager && state.settingsPreview == nil }
        .onChange(of: state.showPageManager) {
            focused = state.overlayIsVisible && !state.showPageManager && state.settingsPreview == nil
        }
        .onChange(of: state.overlayIsVisible) {
            if state.overlayIsVisible && !state.showPageManager && state.settingsPreview == nil { focused = true }
        }
        .onChange(of: state.settingsPreview != nil) {
            focused = state.overlayIsVisible && !state.showPageManager && state.settingsPreview == nil
        }
    }
}
