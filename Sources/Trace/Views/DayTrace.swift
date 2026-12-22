import SwiftUI
import TraceCore

/// The day as one ribbon: each stretch of work in the colour of its tag,
/// the hours under it and, today, a red mark at the present moment.
struct DayTrace: View {
    let scale: DayScale
    let blocks: [Block]
    /// Where to draw the present moment; nil for a day that is over.
    var now: Date?
    var height: CGFloat = 36
    var showsHours = true
    /// A stretch to single out; the others fade.
    var highlighted: Date?
    var onInspect: ((Block?) -> Void)?
    var onSelect: ((Block) -> Void)?

    @State private var hovered: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill)
                    ForEach(blocks) { block in
                        let x = width * scale.fraction(block.start)
                        let w = max(2, width * scale.length(block.duration) - 1.5)
                        RoundedRectangle(cornerRadius: min(4, w / 2), style: .continuous)
                            .fill(Palette.color(block.tag))
                            .opacity(opacity(block))
                            .frame(width: w, height: height)
                            .offset(x: x)
                            .onHover { inside in
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                    if inside {
                                        hovered = block.start
                                        onInspect?(block)
                                    } else if hovered == block.start {
                                        hovered = nil
                                        onInspect?(nil)
                                    }
                                }
                            }
                            .onTapGesture { onSelect?(block) }
                            .help("\(tagName(block.tag)) · \(Fmt.time(block.start)) – \(Fmt.time(block.end)) · \(block.title)")
                            .accessibilityElement()
                            .accessibilityLabel("\(tagName(block.tag)), \(Fmt.time(block.start)) – \(Fmt.time(block.end))")
                            .accessibilityValue(block.title)
                            .accessibilityAddTraits(onSelect == nil ? [] : .isButton)
                            .accessibilityAction { onSelect?(block) }
                    }
                    if let now, scale.fraction(now) >= 0, scale.fraction(now) <= 1 {
                        let x = width * scale.fraction(now)
                        Capsule().fill(Theme.live)
                            .frame(width: 2, height: height + 10)
                            .offset(x: x - 1, y: -5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        Circle().fill(Theme.live)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 1.5))
                            .offset(x: x - 4, y: -9)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
            .frame(height: height)
            .clipShape(Rectangle().inset(by: -12))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Timeline of the day by tag"))

            if showsHours { hours }
        }
    }

    private func opacity(_ block: Block) -> Double {
        if let hovered { return hovered == block.start ? 1 : 0.45 }
        if let highlighted { return highlighted == block.start ? 1 : 0.35 }
        return 1
    }

    private var hours: some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(max(1, scale.hours.count - 1)) < 34 ? 3 : 2
            ForEach(scale.labels(step: step), id: \.self) { hour in
                let fraction = CGFloat(hour - scale.hours.lowerBound) / CGFloat(max(1, scale.hours.count - 1))
                Text(String(format: "%02d", hour))
                    .font(TypeScale.micro)
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                    .position(x: min(max(geo.size.width * fraction, 8), geo.size.width - 8), y: 7)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}
