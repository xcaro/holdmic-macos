import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDStylePicker: View {
    @Binding var selection: HUDStyle
    @State private var sample: Indicator = .muted

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Preview")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Preview", selection: $sample) {
                    ForEach([Indicator.muted, .live, .blocked, .error], id: \.self) { state in
                        Text(state.rawValue).tag(state)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }

            Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                GridRow {
                    option(.flat)
                    option(.frostedGlass)
                }
                GridRow {
                    option(.liquidGlass)
                    option(.compactGlass)
                }
            }
            .padding(5)
            .background {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.32, green: 0.32, blue: 0.58),
                                            Color(red: 0.8, green: 0.5, blue: 0.63),
                                            Color(red: 0.16, green: 0.16, blue: 0.35)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(colors: [.clear, Color(red: 0.07, green: 0.1, blue: 0.23).opacity(0.87)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: 13))
            }
        }
        .padding(.vertical, 4)
    }

    private func option(_ style: HUDStyle) -> some View {
        let selected = selection == style
        return Button {
            selection = style
        } label: {
            VStack(spacing: 8) {
                HUDLabel(state: sample, style: style, preview: true)
                    .frame(height: 48)
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                HStack(spacing: 5) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color(red: 0.48, green: 1, blue: 0.86) : .white.opacity(0.65))
                    Text(style.title)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(.white.opacity(selected ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(selected ? 0.85 : 0), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
