import SwiftUI

/// A column of numbers that turns like a drum: scroll it or click a number,
/// and it settles on the one in the middle.
struct WheelPicker: View {
    let values: [Int]
    @Binding var selection: Int
    /// What the column holds, for VoiceOver: "hours", "minutes".
    let title: String
    var format: (Int) -> String = { String($0) }
    var rowHeight: CGFloat = 32
    var rows = 5

    @State private var position: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.28) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 0) {
                ForEach(values, id: \.self) { value in
                    Text(format(value))
                        .font(.system(size: 22, weight: value == selection ? .semibold : .regular, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(value == selection ? Theme.ink : Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight)
                        .scrollTransition(.interactive, axis: .vertical) { content, phase in
                            content
                                .opacity(1 - abs(phase.value) * 0.7)
                                .scaleEffect(1 - abs(phase.value) * 0.16)
                                .rotation3DEffect(.degrees(phase.value * -48), axis: (x: 1, y: 0, z: 0),
                                                  perspective: 0.6)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .safeAreaPadding(.vertical, rowHeight * CGFloat(rows / 2))
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $position, anchor: .center)
        .frame(height: rowHeight * CGFloat(rows))
        // A click lands on the wheel as a whole: the rows inside the scroll
        // view do not get it. It moves by as many rows as it is off centre.
        .contentShape(Rectangle())
        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
            let off = (tap.location.y - rowHeight * CGFloat(rows) / 2) / rowHeight
            step(Int(off.rounded()))
        })
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                     .init(color: .black, location: 0.3),
                                     .init(color: .black, location: 0.7),
                                     .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .onAppear { position = selection }
        .onChange(of: position) { _, new in
            if let new, new != selection { selection = new }
        }
        .onChange(of: selection) { _, new in
            if position != new { withAnimation(animation) { position = new } }
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(format(selection))
        .accessibilityAdjustableAction { direction in
            step(direction == .increment ? 1 : -1)
        }
    }

    private func select(_ value: Int) {
        withAnimation(animation) { position = value }
        selection = value
    }

    private func step(_ by: Int) {
        guard let index = values.firstIndex(of: selection) else { return }
        let next = min(max(index + by, 0), values.count - 1)
        select(values[next])
    }
}

/// Hours and minutes as two wheels side by side, over one band that marks
/// the chosen row.
struct DurationWheels: View {
    @Binding var minutes: Int
    var maxHours = 16
    var minuteStep = 5

    private var hours: Binding<Int> {
        Binding(get: { minutes / 60 },
                set: { minutes = min($0 * 60 + minutes % 60, maxHours * 60) })
    }

    private var rest: Binding<Int> {
        Binding(get: { minutes % 60 },
                set: { minutes = min(minutes / 60 * 60 + $0, maxHours * 60) })
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Theme.fill)
                .frame(height: 32)
            HStack(spacing: 0) {
                WheelPicker(values: Array(0...maxHours), selection: hours, title: L("Hours"))
                    .frame(width: 64)
                Text(L("hr")).font(TypeScale.body).foregroundStyle(Theme.muted).frame(width: 44, alignment: .leading)
                WheelPicker(values: Array(stride(from: 0, to: 60, by: minuteStep)), selection: rest,
                            title: L("Minutes"), format: { String(format: "%02d", $0) })
                    .frame(width: 64)
                Text(L("min")).font(TypeScale.body).foregroundStyle(Theme.muted).frame(width: 44, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
