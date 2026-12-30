import SwiftUI
import HoldMicMac

struct HUDPositionPicker: View {
    @Binding var layout: HUDLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var alignment: Alignment {
        let x: HorizontalAlignment
        switch layout.horizontal {
        case .left: x = .leading
        case .center: x = .center
        case .right: x = .trailing
        }
        return Alignment(horizontal: x, vertical: layout.vertical == .top ? .top : .bottom)
    }

    var body: some View {
        HStack(spacing: 18) {
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [Color(red: 0.32, green: 0.32, blue: 0.58),
                                              Color(red: 0.72, green: 0.47, blue: 0.62),
                                              Color(red: 0.16, green: 0.16, blue: 0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 100, height: 62)
                .overlay(alignment: alignment) {
                    Capsule().fill(.white)
                        .frame(width: 24, height: 8)
                        .shadow(color: .black.opacity(0.36), radius: 2, y: 1)
                        .padding(7)
                }
                .environment(\.layoutDirection, .leftToRight)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: layout)
                .accessibilityHidden(true)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Vertical")
                    Picker("Vertical", selection: $layout.vertical) {
                        ForEach(HUDLayout.Vertical.allCases, id: \.self) { edge in
                            Text(edge.rawValue.capitalized).tag(edge)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
                GridRow {
                    Text("Horizontal")
                    Picker("Horizontal", selection: $layout.horizontal) {
                        ForEach(HUDLayout.Horizontal.allCases, id: \.self) { edge in
                            Text(edge.rawValue.capitalized).tag(edge)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
        .padding(.vertical, 4)
    }
}
