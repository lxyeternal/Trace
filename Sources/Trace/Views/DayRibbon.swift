import SwiftUI
import TraceCore

/// The day as one ribbon: each stretch in the colour of its tag, dashes where
/// nothing was recorded, the hours under it and, today, a red mark at the
/// present moment. Dragging over it picks a stretch of the day.
struct DayRibbon: View {
    let scale: DayScale
    let blocks: [Block]
    /// Stretches in which nothing was recorded, to be written down.
    var gaps: [DateInterval] = []
    /// Where to draw the present moment; nil for a day that is over.
    var now: Date?
    var height: CGFloat = 40
    var showsHours = true
    /// The stretch picked; what lies outside of it fades.
    var selection: DateInterval?
    /// Only stretches of this tag keep their colour; 0 is untagged.
    var tagFilter: Int64?
    var onInspect: ((Block?) -> Void)?
    var onSelect: ((Block) -> Void)?
    var onGap: ((DateInterval) -> Void)?
    /// Given, the ribbon can be dragged over.
    var onPick: ((DateInterval?) -> Void)?

    @State private var hovered: Date?
    @State private var hoveredGap: Date?
    /// The edge that stays put while dragging, and where the pointer is.
    @State private var drag: (anchor: Date, head: Date)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var picked: DateInterval? {
        drag.map { DateInterval(start: min($0.anchor, $0.head), end: max($0.anchor, $0.head)) } ?? selection
    }

    var body: some View {
        VStack(spacing: 7) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.fill).frame(height: height)
                    stretches(width: width)
                    ForEach(gaps, id: \.start) { gap in gapMark(gap, width: width) }
                    if let picked { frame(around: picked, width: width) }
                    if let now, scale.fraction(now) >= 0, scale.fraction(now) <= 1 { present(at: width * scale.fraction(now)) }
                }
                .contentShape(Rectangle())
                .gesture(onPick == nil ? nil : DragGesture(minimumDistance: 4)
                    .onChanged { value in pull(from: value.startLocation.x, to: value.location.x, width: width) }
                    .onEnded { _ in
                        if let picked = drag.map({ DateInterval(start: min($0.anchor, $0.head), end: max($0.anchor, $0.head)) }),
                           picked.duration >= 60 { onPick?(picked) }
                        drag = nil
                    })
            }
            .frame(height: height)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L("Timeline of the day by tag"))

            if showsHours { hours }
        }
    }

    // MARK: Pieces

    /// All stretches in one drawing: a busy day has hundreds, too many for a
    /// view each.
    private func stretches(width: CGFloat) -> some View {
        Canvas { context, size in
            for block in blocks {
                let w = max(2, size.width * scale.length(block.duration) - 1.5)
                let rect = CGRect(x: size.width * scale.fraction(block.start), y: 0, width: w, height: size.height)
                context.fill(Path(roundedRect: rect, cornerRadius: min(5, w / 2), style: .continuous),
                             with: .color(Palette.color(block.tag).opacity(opacity(block))))
            }
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            var block: Block?
            if case .active(let point) = phase { block = self.block(at: point.x, width: width) }
            guard block?.start != hovered else { return }
            hovered = block?.start
            onInspect?(block)
        }
        .gesture(SpatialTapGesture().onEnded { tap in
            if let block = block(at: tap.location.x, width: width) { onSelect?(block) }
        })
        .help(blocks.first { $0.start == hovered }.map {
            "\(tagName($0.tag)) · \(Fmt.time($0.start)) – \(Fmt.time($0.end)) · \($0.title)"
        } ?? "")
        .accessibilityChildren {
            ForEach(blocks) { block in
                Rectangle()
                    .accessibilityLabel("\(tagName(block.tag)), \(Fmt.time(block.start)) – \(Fmt.time(block.end))")
                    .accessibilityAddTraits(onSelect == nil ? [] : .isButton)
                    .accessibilityAction { onSelect?(block) }
            }
        }
    }

    /// The stretch under the pointer. Of short ones the last drawn is on top.
    private func block(at x: CGFloat, width: CGFloat) -> Block? {
        blocks.last { block in
            let start = width * scale.fraction(block.start)
            return x >= start && x <= start + max(2, width * scale.length(block.duration))
        }
    }

    private func opacity(_ block: Block) -> Double {
        if let tagFilter, (block.tag?.id ?? 0) != tagFilter { return 0.18 }
        if let picked { return block.start < picked.end && block.end > picked.start ? 1 : 0.28 }
        if let hovered { return hovered == block.start ? 1 : 0.55 }
        return 1
    }

    @ViewBuilder private func gapMark(_ gap: DateInterval, width: CGFloat) -> some View {
        let w = width * scale.length(gap.duration) - 3
        if w >= 10, onGap != nil {
            let isHovered = hoveredGap == gap.start
            Button { onGap?(gap) } label: {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isHovered ? Theme.accent : Theme.faint, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .background(isHovered ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay {
                        HStack(spacing: 3) {
                            if w >= 18 { Image(systemName: "plus").font(.system(size: 10, weight: .bold)) }
                            if w >= 62 { Text(L("Log")).font(.system(size: 11, weight: .medium)).lineLimit(1) }
                        }
                        .foregroundStyle(isHovered ? Theme.accent : Theme.muted)
                    }
                    .frame(width: w, height: height - 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .offset(x: width * scale.fraction(gap.start) + 1, y: 3)
            .onHover { hoveredGap = $0 ? gap.start : (hoveredGap == gap.start ? nil : hoveredGap) }
            .help(String(format: L("Nothing recorded from %1$@ to %2$@. Click to write down what you did."), Fmt.time(gap.start), Fmt.time(gap.end)))
            .accessibilityLabel(String(format: L("Log %1$@ – %2$@"), Fmt.time(gap.start), Fmt.time(gap.end)))
        }
    }

    /// The picked stretch: an outline with a grip at either end.
    private func frame(around stretch: DateInterval, width: CGFloat) -> some View {
        let x = width * scale.fraction(stretch.start), w = max(6, width * scale.length(stretch.duration))
        return RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 2)
            .overlay(alignment: .leading) { grip.offset(x: -3) }
            .overlay(alignment: .trailing) { grip.offset(x: 3) }
            .frame(width: w + 4, height: height + 8)
            .offset(x: x - 2, y: -4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var grip: some View {
        Capsule().fill(Theme.accent).frame(width: 8, height: 20)
            .overlay(Capsule(style: .circular).strokeBorder(Theme.panel, lineWidth: 1.5))
    }

    private func present(at x: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Capsule().fill(Theme.live).frame(width: 2, height: height + 10).offset(x: x - 1, y: -5)
            Circle().fill(Theme.live).frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 1.5))
                .offset(x: x - 4, y: -9)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

    // MARK: Dragging

    /// Starting at an edge of the picked stretch moves that edge; starting
    /// anywhere else picks a new one.
    private func pull(from start: CGFloat, to end: CGFloat, width: CGFloat) {
        if drag == nil {
            var anchor = moment(at: start, width: width)
            if let selection {
                if abs(start - width * scale.fraction(selection.start)) <= 9 { anchor = selection.end }
                else if abs(start - width * scale.fraction(selection.end)) <= 9 { anchor = selection.start }
            }
            drag = (anchor, anchor)
        }
        drag?.head = moment(at: end, width: width)
    }

    /// The moment under the pointer: the edge of a stretch when one is close,
    /// else the full minute.
    private func moment(at x: CGFloat, width: CGFloat) -> Date {
        let date = scale.date(at: min(max(0, x / max(width, 1)), 1))
        let reach = 5 / max(width, 1) * scale.seconds
        let edges = blocks.flatMap { [$0.start, $0.end] }
        if let near = edges.min(by: { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }),
           abs(near.timeIntervalSince(date)) <= reach { return near }
        return Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded() * 60)
    }
}
