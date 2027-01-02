import SwiftUI
import HoldMicCore
import HoldMicMac

struct MenuBarStylePicker: View {
    @Binding var selection: MenuBarStyle
    @Binding var symbol: MenuBarSymbol
    @Binding var motion: MenuBarMotion
    @Environment(\.colorScheme) private var scheme
    @State private var sample: Indicator = .live

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsPreview(sample: $sample) {
                MenuBarPreview(state: sample, icon: MenuBarIcon(style: selection, symbol: symbol, motion: motion))
            }

            HStack(spacing: 6) {
                ForEach(MenuBarStyle.allCases, id: \.self) { style in
                    option(style)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Menu bar icon style")

            HStack(spacing: 16) {
                Picker("Symbol", selection: $symbol) {
                    ForEach(MenuBarSymbol.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                Spacer(minLength: 0)
                Picker("Hands-free Unmuted", selection: $motion) {
                    ForEach(MenuBarMotion.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .help("Choose how the menu bar icon moves when the microphone stays unmuted.")
                .onChange(of: motion) { _, _ in sample = .live }
            }
            .pickerStyle(.menu)
        }
    }

    private func option(_ style: MenuBarStyle) -> some View {
        let selected = selection == style
        let shape = RoundedRectangle(cornerRadius: 9)

        return Button {
            selection = style
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(nsImage: Indicator.live.statusImage(style: style, dark: scheme == .dark, symbol: symbol))
                    Image(nsImage: Indicator.muted.statusImage(style: style, dark: scheme == .dark, symbol: symbol))
                }
                .accessibilityHidden(true)
                Text(style.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 55)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor),
                in: shape
            )
            .overlay {
                shape.strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
