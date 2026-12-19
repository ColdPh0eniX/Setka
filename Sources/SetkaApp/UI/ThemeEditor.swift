import SwiftUI
import SetkaCore

/// Reuses the settings panel. Only a valid palette reaches the visible grid,
/// and only an explicit save reaches the settings store and undo history.
struct ThemeEditor: View {
    @Environment(\.setkaPalette) private var theme
    @ObservedObject var state: AppState
    let close: () -> Void
    @State private var draft: ThemeStyle
    @State private var role = Role.accent
    @State private var tone: Tone
    @State private var saveFailed = false
    @FocusState private var editingHex: Bool

    init(state: AppState, close: @escaping () -> Void) {
        self.state = state
        self.close = close
        let initial = state.settings.themeStyle
        _draft = State(initialValue: initial)
        _tone = State(initialValue: Tone(initial.accent))
    }

    private enum Role: String, CaseIterable {
        case accent = "Акцент", background = "Фон", panel = "Панели", text = "Текст"

        var key: WritableKeyPath<ThemeStyle, String> {
            switch self {
            case .accent: \.accent
            case .background: \.background
            case .panel: \.surface
            case .text: \.text
            }
        }
    }

    private var preset: ThemeStyle { .preset(state.settings.appearance) }
    private var error: String? {
        draft.validationError ?? (saveFailed ? state.persistenceError ?? "Не удалось сохранить тему." : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Цвета и тени").font(.ui(17, .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Отменить", action: close)
                    .help("Вернуться к настройкам без сохранения темы")
            }
            .padding(18)
            Divider()
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 8) {
                            ForEach(Role.allCases, id: \.self) { swatch($0) }
                        }
                        hexField
                        if case .image = state.settings.background, role == .background {
                            Text("На сетке выбрано изображение. Цвет фона будет виден в градиенте.")
                                .foregroundStyle(theme.textDim).font(.ui(12))
                        }
                        slider("Оттенок", value: component(\.hue), maximum: 360, unit: "°", spectrum: true)
                        slider("Насыщенность", value: component(\.saturation))
                        slider("Яркость", value: component(\.brightness))
                        Divider()
                        slider("Тени панелей", value: Binding(
                            get: { Double(draft.shadow) },
                            set: { draft.shadow = Int($0.rounded()) }
                        ))
                        sample
                            .frame(height: min(140, max(66, area.size.height - 410)))
                    }
                    .padding(20)
                }
            }
            Divider()
            footer
        }
        .onChange(of: draft) {
            saveFailed = false
            if draft.validationError == nil { state.previewTheme(draft) }
        }
    }

    private var sample: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [theme.background, theme.glow],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            HStack(spacing: 10) {
                Image(systemName: "square.grid.3x3.fill").foregroundStyle(theme.accent)
                Text("Предпросмотр").font(.ui(13, .semibold)).foregroundStyle(theme.text)
            }
            .padding(.horizontal, 18)
            .frame(height: 40)
            .background(theme.panel, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line))
            .shadow(color: theme.shadow(0.45), radius: 7, y: 4)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func swatch(_ item: Role) -> some View {
        let hex = draft[keyPath: item.key]
        let color = Theme.swatch(hex)
        let selected = role == item
        return Button {
            editingHex = false
            role = item
            tone = Tone(hex)
        } label: {
            VStack(spacing: 7) {
                Circle()
                    .fill(color ?? theme.panel)
                    .overlay(Circle().strokeBorder(theme.text.opacity(0.3)))
                    .frame(width: 32, height: 32)
                    .overlay {
                        if color == nil { Image(systemName: "exclamationmark.triangle") }
                    }
                    .padding(3)
                    .overlay(Circle().strokeBorder(selected ? theme.accent : .clear, lineWidth: 2))
                Text(item.rawValue)
                    .font(.ui(12, selected ? .semibold : .regular))
                    .foregroundStyle(selected ? theme.text : theme.textDim)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityValue(color == nil ? "Проверь код цвета" : hex)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(item.rawValue)  \(hex)")
    }

    private var hexField: some View {
        HStack {
            Text(role.rawValue).font(.ui(14, .semibold))
            Spacer()
            Text("HEX").font(.ui(11, .medium)).foregroundStyle(theme.textDim)
            TextField("#RRGGBB", text: Binding(
                get: { draft[keyPath: role.key] },
                set: { input in
                    let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hex = raw.isEmpty || raw.hasPrefix("#") ? raw : "#" + raw
                    // Preserve incomplete input, but never trim a long paste to a valid code.
                    draft[keyPath: role.key] = String(hex.prefix(8))
                    if Theme.swatch(hex) != nil { tone = Tone(hex) }
                }
            ))
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .frame(width: 98)
            .focused($editingHex)
            .onSubmit { editingHex = false }
            .accessibilityLabel("Цвет «\(role.rawValue)» в формате HEX")
        }
    }

    private func component(_ key: WritableKeyPath<Tone, Double>) -> Binding<Double> {
        Binding(get: { tone[keyPath: key] }, set: { value in
            tone[keyPath: key] = value.rounded()
            draft[keyPath: role.key] = tone.hex
        })
    }

    private func slider(_ label: String, value: Binding<Double>, maximum: Double = 100,
                        unit: String = "%", spectrum: Bool = false) -> some View {
        let number = "\(Int(value.wrappedValue.rounded()))\(unit)"
        return VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text(number).monospacedDigit().foregroundStyle(theme.textDim)
            }
            .font(.ui(13, .medium))
            .accessibilityHidden(true)
            if spectrum {
                Capsule()
                    .fill(LinearGradient(colors: Self.hues, startPoint: .leading, endPoint: .trailing))
                    .frame(height: 4)
                    .padding(.horizontal, 8)
                    .accessibilityHidden(true)
            }
            Slider(value: value, in: 0...maximum)
                .labelsHidden()
                .accessibilityLabel(label)
                .accessibilityValue(number)
        }
    }

    private static let hues = (0...6).map { Color(hue: Double($0) / 6, saturation: 0.75, brightness: 1) }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .font(.ui(12))
            }
            HStack {
                Button("Сбросить") {
                    editingHex = false
                    draft = preset
                    tone = Tone(preset[keyPath: role.key])
                }
                .help("Показать исходные цвета и тени выбранной темы")
                Spacer()
                Button {
                    if state.saveTheme(draft.normalized == preset ? nil : draft) {
                        close()
                    } else {
                        saveFailed = true
                    }
                } label: {
                    Text("Сохранить").font(.ui(13, .semibold))
                        .padding(.horizontal, 16).frame(height: 32)
                        .foregroundStyle(theme.onAccent)
                        .background(theme.accent, in: Capsule())
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(draft.validationError != nil)
                .opacity(draft.validationError == nil ? 1 : 0.45)
            }
        }
        .padding(18)
    }
}

/// Keep unrounded HSB values between slider events. In particular a hue
/// selected while saturation is zero must survive the next saturation edit.
private struct Tone {
    var hue: Double = 0
    var saturation: Double = 0
    var brightness: Double = 0

    init(_ hex: String) {
        guard let value = UInt32(hex.dropFirst(), radix: 16) else { return }
        let color = NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                            green: CGFloat((value >> 8) & 255) / 255,
                            blue: CGFloat(value & 255) / 255, alpha: 1)
        hue = color.saturationComponent > 0 ? color.hueComponent * 360 : 0
        saturation = color.saturationComponent * 100
        brightness = color.brightnessComponent * 100
    }

    var hex: String {
        let color = NSColor(hue: hue / 360, saturation: saturation / 100,
                            brightness: brightness / 100, alpha: 1)
        func byte(_ value: CGFloat) -> Int { Int((value * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(color.redComponent),
                      byte(color.greenComponent), byte(color.blueComponent))
    }
}
