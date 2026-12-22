import SwiftUI
import TraceCore

/// Hover to inspect a column without leaving the day. Activating one opens
/// that hour for the rest of the page, including partial records at its edges.
struct HourlyChart: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Int?
    let highlightedTag: Int64?

    private let height: CGFloat = 108
    private var hours: Range<Int> {
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        return scale.hours.lowerBound..<scale.hours.upperBound
    }

    var body: some View {
        let grouped = Dictionary(grouping: model.summary.hourly, by: \.hour)
        let maximum = grouped.values.map { $0.reduce(0) { $0 + $1.seconds } }.max() ?? 0
        let ceiling = max(3600, ceil(maximum / 1800) * 1800)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(L("By hour")).font(.system(size: 13, weight: .semibold))
                if let hovered {
                    Text(String(format: "%02d:00", hovered))
                    Text(Fmt.duration(grouped[hovered, default: []].reduce(0) { $0 + $1.seconds }))
                        .foregroundStyle(Theme.ink).fontWeight(.medium)
                }
            }
            .font(TypeScale.caption)
            .foregroundStyle(Theme.muted)
            .lineLimit(1)
            HStack(alignment: .top, spacing: 6) {
                GeometryReader { geo in
                    let step = geo.size.width / CGFloat(hours.count)
                    ZStack(alignment: .topLeading) {
                        Path { path in
                            for y in [CGFloat.zero, height / 2, height] {
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                        }
                        .stroke(Theme.faint, style: StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
                        HStack(spacing: 0) {
                            ForEach(hours, id: \.self) { hour in
                                column(hour, grouped[hour] ?? [], ceiling: ceiling, width: step)
                            }
                        }
                    }
                }
                .frame(height: height + 22)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Fmt.duration(ceiling))
                    Spacer()
                    Text(Fmt.duration(ceiling / 2))
                    Spacer()
                    Text("0")
                }
                .font(TypeScale.micro)
                .foregroundStyle(Theme.muted)
                .frame(height: height + 14)
                .offset(y: -7)
                .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Tracked time per hour, stacked by tag"))
    }

    private func column(_ hour: Int, _ slices: [HourSlice], ceiling: Double, width: CGFloat) -> some View {
        let active = hovered == hour
        let breakdown = Accessible.breakdown(slices.map { ($0.tag, $0.seconds) })
        let time = String(format: "%02d:00", hour)
        let stride = width < 20 ? 3 : (width < 32 ? 2 : 1)
        return Button {
            guard let start = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: model.day),
                  let end = Calendar.current.date(byAdding: .hour, value: 1, to: start) else { return }
            let picked = DateInterval(start: start, end: end)
            model.selection = model.selection == picked ? nil : picked
        } label: {
            VStack(spacing: 5) {
                VStack(spacing: 0) {
                    ForEach(slices.reversed()) { slice in
                        Rectangle().fill(Palette.color(slice.tag))
                            .opacity(highlightedTag == nil || highlightedTag == (slice.tag?.id ?? 0) ? 1 : 0.2)
                            .frame(height: height * slice.seconds / ceiling)
                    }
                }
                .frame(width: max(2, min(34, width * 0.68)))
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .frame(width: width, height: height, alignment: .bottom)
                .opacity(hovered == nil || active ? 1 : 0.58)
                Text(String(format: "%02d", hour))
                    .font(TypeScale.micro)
                    .foregroundStyle(active ? Theme.accent : Theme.muted)
                    .opacity((hour - hours.lowerBound).isMultiple(of: stride) ? 1 : 0)
            }
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(slices.isEmpty)
        .onHover { inside in
            if inside { hovered = hour } else if active { hovered = nil }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .help("\(time) · \(breakdown)")
        .accessibilityLabel(time)
        .accessibilityValue(breakdown)
    }
}
