import SwiftUI
import SetkaCore

/// Диалог при броске папки на папку: «Объединить» или «Вложить».
struct FolderDropDialog: View {
    @Environment(\.setkaPalette) private var theme
    let prompt: AppState.FolderDropPrompt

    @ObservedObject private var state = AppState.shared

    var body: some View {
        VStack(spacing: 18) {
            Text(L10n.text("Что сделать с папками?", "Merge or nest folders?"))
                .font(.display(20, .semibold))
                .foregroundStyle(theme.text)

            // Визуализация: папка → папка.
            HStack(spacing: 14) {
                folderBadge(prompt.draggedName)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.accent)
                folderBadge(prompt.targetName)
            }

            Rectangle()
                .fill(theme.accent.opacity(0.5))
                .frame(width: 36, height: 1)

            VStack(spacing: 10) {
                choiceButton(
                    title: L10n.text("Объединить", "Merge"),
                    subtitle: L10n.text(
                        "Содержимое «\(prompt.draggedName)» переедет в «\(prompt.targetName)»",
                        "Move the contents of “\(prompt.draggedName)” into “\(prompt.targetName)”."
                    ),
                    prominent: true
                ) {
                    state.resolveFolderDrop(merge: true)
                }

                choiceButton(
                    title: L10n.text("Вложить", "Nest"),
                    subtitle: prompt.canNest
                        ? L10n.text("«\(prompt.draggedName)» станет папкой внутри «\(prompt.targetName)»",
                                    "Move “\(prompt.draggedName)” inside “\(prompt.targetName)” as a subfolder.")
                        : L10n.text("Нельзя: глубже одного уровня папки не вкладываются",
                                    "Folders can only be nested one level deep."),
                    prominent: false,
                    disabled: !prompt.canNest
                ) {
                    state.resolveFolderDrop(merge: false)
                }

                Button(L10n.text("Отмена", "Cancel")) { state.cancelFolderDrop() }
                    .buttonStyle(.plain)
                    .font(.ui(12.5))
                    .foregroundStyle(theme.textDim)
                    .padding(.top, 2)
            }
        }
        .padding(26)
        .frame(width: 380)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(theme.surface.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [theme.accent.opacity(0.5), theme.line],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
        )
        .shadow(color: theme.shadow(0.45), radius: 36, y: 10)
    }

    private func folderBadge(_ name: String) -> some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.raised.opacity(0.8))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(theme.line, lineWidth: 1)
                )
                .overlay(
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(theme.accent.opacity(0.8))
                )
                .frame(width: 44, height: 44)
            Text(name)
                .font(.ui(12, .medium))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .frame(maxWidth: 110)
        }
    }

    private func choiceButton(title: String, subtitle: String,
                              prominent: Bool, disabled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title)
                    .font(.ui(14, .semibold))
                    .foregroundStyle(disabled ? theme.textDim : theme.text)
                Text(subtitle)
                    .font(.ui(11))
                    .foregroundStyle(theme.textDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.raised.opacity(prominent ? 0.7 : 0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(prominent && !disabled ? theme.accent.opacity(0.65) : theme.line,
                                  lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
