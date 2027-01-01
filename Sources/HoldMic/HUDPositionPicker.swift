import SwiftUI
import HoldMicMac

struct HUDPositionPicker: View {
    @Binding var layout: HUDLayout

    var body: some View {
        HStack(spacing: 10) {
            Toggle("Menu Bar", systemImage: "menubar.rectangle", isOn: $layout.followsMenuBarIcon)
                .toggleStyle(.button)
                .help("Show the HUD below the HoldMic menu bar icon")
            grid
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("HUD position")
    }

    private var grid: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            ForEach(HUDLayout.Vertical.allCases, id: \.self) { vertical in
                GridRow {
                    ForEach(HUDLayout.Horizontal.allCases, id: \.self) { horizontal in
                        positionButton(vertical, horizontal)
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
    }

    private func positionButton(_ vertical: HUDLayout.Vertical, _ horizontal: HUDLayout.Horizontal) -> some View {
        var position = layout
        position.followsMenuBarIcon = false
        position.vertical = vertical
        position.horizontal = horizontal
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
        followsMenuBarIcon ? "Below menu bar icon" : "\(vertical.rawValue.capitalized) \(horizontal.rawValue)"
    }
}
