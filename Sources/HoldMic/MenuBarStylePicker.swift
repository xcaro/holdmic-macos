import SwiftUI
import HoldMicCore
import HoldMicMac

struct MenuBarStylePicker: View {
    @Binding var selection: MenuBarStyle
    @Environment(\.colorScheme) private var scheme
    @State private var sample: Indicator = .muted

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsPreview(sample: $sample) {
                menuBarPreview
            }

            HStack(spacing: 6) {
                ForEach(MenuBarStyle.allCases, id: \.self) { style in
                    option(style)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Menu bar icon style")
        }
    }

    private var menuBarPreview: some View {
        HStack(spacing: 12) {
            Image(systemName: "apple.logo")
            Spacer(minLength: 8)
            Image(nsImage: sample.statusImage(style: selection, dark: true))
                .frame(width: 26, height: 20)
            Image(systemName: "wifi")
            Image(systemName: "magnifyingglass")
            Text("Thu 9:41 AM")
                .monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(.black.opacity(0.28))
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func option(_ style: MenuBarStyle) -> some View {
        let selected = selection == style
        let shape = RoundedRectangle(cornerRadius: 9)

        return Button {
            selection = style
        } label: {
            VStack(spacing: 5) {
                HStack(spacing: 4) {
                    Image(nsImage: Indicator.live.statusImage(style: style, dark: scheme == .dark))
                    Image(nsImage: Indicator.muted.statusImage(style: style, dark: scheme == .dark))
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
