import SwiftUI
import SetkaCore

/// Менеджер страниц: порядок, имена, выбор главной.
struct PageManagerView: View {
    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 16) {
            Text("Страницы")
                .font(.display(20, .semibold))
                .foregroundStyle(Theme.text)

            VStack(spacing: 6) {
                ForEach(state.layout.pages.indices, id: \.self) { index in
                    PageRow(index: index)
                }
            }

            Text("Главная страница (★) открывается при показе Сетки")
                .font(.ui(11))
                .foregroundStyle(Theme.textDim)

            Button("Закрыть") { state.showPageManager = false }
                .buttonStyle(.plain)
                .font(.ui(12.5))
                .foregroundStyle(Theme.textDim)
        }
        .padding(24)
        .frame(width: 460)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Theme.surface.opacity(0.96))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.line],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 36, y: 10)
    }
}

private struct PageRow: View {
    let index: Int

    @ObservedObject private var state = AppState.shared
    @State private var draftName = ""
    @FocusState private var nameFocused: Bool

    private var page: Page? {
        state.layout.pages.indices.contains(index) ? state.layout.pages[index] : nil
    }

    private var isHome: Bool { state.settings.homePage == index }
    private var isCurrent: Bool { state.currentPage == index }

    var body: some View {
        if let page {
            HStack(spacing: 10) {
                Text("\(index + 1)")
                    .font(.ui(13, .semibold))
                    .foregroundStyle(isCurrent ? Theme.accent : Theme.textDim)
                    .frame(width: 22)

                TextField("Без имени", text: $draftName)
                    .textFieldStyle(.plain)
                    .font(.ui(13))
                    .foregroundStyle(Theme.text)
                    .focused($nameFocused)
                    .onSubmit { state.renamePage(index, to: draftName); nameFocused = false; state.textEditingIsActive = false }
                    .onExitCommand { nameFocused = false; state.textEditingIsActive = false }
                    .onDisappear { if nameFocused { state.textEditingIsActive = false } }
                    .onChange(of: nameFocused) {
                        state.textEditingIsActive = nameFocused
                        if !nameFocused { state.renamePage(index, to: draftName) }
                    }
                    .onAppear { draftName = page.name ?? "" }

                Text(page.nodes.isEmpty ? "пусто" : "\(page.nodes.count) эл.")
                    .font(.ui(11))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 46, alignment: .trailing)

                arrowButton("chevron.up", disabled: index == 0) {
                    state.movePage(from: index, to: index - 1)
                }
                arrowButton("chevron.down",
                            disabled: index == state.layout.pages.count - 1) {
                    state.movePage(from: index, to: index + 1)
                }

                Button {
                    state.setHomePage(index)
                } label: {
                    Image(systemName: isHome ? "star.fill" : "star")
                        .font(.system(size: 13))
                        .foregroundStyle(isHome ? Theme.accent : Theme.textDim)
                }
                .buttonStyle(.plain)
                .help("Сделать главной")
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.raised.opacity(isCurrent ? 0.55 : 0.3))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isCurrent ? Theme.accent.opacity(0.4) : Theme.line,
                                  lineWidth: 1)
            )
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                state.goToPage(index)
                state.showPageManager = false
            }
        }
    }

    private func arrowButton(_ symbol: String, disabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(disabled ? Theme.textDim.opacity(0.4) : Theme.textDim)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.raised.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
