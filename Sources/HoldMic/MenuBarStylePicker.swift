import SwiftUI
import HoldMicCore
import HoldMicMac

struct MenuBarStylePicker: View {
    @Binding var selection: MenuBarStyle
    @Environment(\.colorScheme) private var scheme
    private let states: [Indicator] = [.muted, .live, .blocked, .error]

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Text("Style")
                Spacer(minLength: 0)
                ForEach(states, id: \.self) { state in
                    Text(state.rawValue).frame(width: 61)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.bottom, 2)

            ForEach(MenuBarStyle.allCases, id: \.self) { style in
                let selected = style == selection
                Button {
                    selection = style
                } label: {
                    HStack(spacing: 0) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : .secondary.opacity(0.6))
                            .padding(.trailing, 8)
                        Text(style.title).fontWeight(selected ? .semibold : .regular)
                        Spacer(minLength: 0)
                        ForEach(states, id: \.self) { state in
                            Image(nsImage: state.statusImage(style: style, dark: scheme == .dark))
                                .frame(width: 61)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 34)
                    .background(selected ? Color.accentColor.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(selected ? Color.accentColor.opacity(0.65) : .clear)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}
