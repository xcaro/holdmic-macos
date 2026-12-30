import SwiftUI
import HoldMicMac

struct HUDPositionPicker: View {
    @Binding var layout: HUDLayout

    var body: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(HUDLayout.Vertical.allCases, id: \.self) { vertical in
                GridRow {
                    ForEach(HUDLayout.Horizontal.allCases, id: \.self) { horizontal in
                        positionButton(HUDLayout(vertical: vertical, horizontal: horizontal))
                    }
                }
            }
        }
        .padding(3)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.quaternary)
                .allowsHitTesting(false)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("HUD position")
    }

    private func positionButton(_ position: HUDLayout) -> some View {
        let selected = layout == position
        return Button {
            layout = position
        } label: {
            Image(systemName: selected ? "circle.inset.filled" : "circle.fill")
                .font(.system(size: selected ? 11 : 5, weight: .semibold))
                .foregroundStyle(selected ? Color.accentColor : .secondary)
                .frame(width: 27, height: 20)
                .background(.background.opacity(selected ? 0.8 : 0), in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(position.positionName)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(position.positionName)
    }
}

extension HUDLayout {
    var positionName: String {
        "\(vertical.rawValue.capitalized) \(horizontal.rawValue)"
    }
}
