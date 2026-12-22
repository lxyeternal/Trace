import SwiftUI
import TraceCore

/// The day from top to bottom: an app strip and one titled block per stretch.
struct DayColumnCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var drag: ClosedRange<CGFloat>?

    private let hourHeight: CGFloat = 60

    /// A single block already has its own selected outline. Keep an arbitrary
    /// range visible too, including one opened from an hourly column.
    private func selectedBand(_ scale: DayScale, height: CGFloat) -> ClosedRange<CGFloat>? {
        if let drag { return drag }
        guard let selected = model.selection,
              !model.blocks.contains(where: { $0.start == selected.start && $0.end == selected.end }) else { return nil }
        let top = max(0, CGFloat(scale.fraction(selected.start)) * height)
        let bottom = min(height, CGFloat(scale.fraction(selected.end)) * height)
        return bottom > top ? top...bottom : nil
    }

    var body: some View {
        let scale = DayScale(day: model.day, first: model.summary.first, last: model.summary.last)
        let height = CGFloat(scale.hours.count - 1) * hourHeight
        Card(padding: EdgeInsets(top: 16, leading: 12, bottom: 16, trailing: 16)) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(title: L("Day timeline"), note: L("Click a block or drag to pick a period")).padding(.leading, 8)
                HStack(alignment: .top, spacing: 8) {
                    hours(scale, height: height)
                    apps(scale, height: height)
                    blocks(scale, height: height)
                }
            }
        }
    }

    private func hours(_ scale: DayScale, height: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            ForEach(Array(scale.hours), id: \.self) { hour in
                Text(String(format: "%02d:00", hour))
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .offset(y: CGFloat(hour - scale.hours.lowerBound) * hourHeight)
            }
        }
        .frame(width: 38, height: height + 16, alignment: .topTrailing)
        .accessibilityHidden(true)
    }

    private func apps(_ scale: DayScale, height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            ForEach(model.appRuns(in: model.dayInterval)) { run in
                Rectangle().fill(Palette.color(run.tag))
                    .frame(height: max(1, CGFloat(scale.length(run.end.timeIntervalSince(run.start))) * height - 1))
                    .offset(y: CGFloat(scale.fraction(run.start)) * height)
                    .help("\(run.appName) · \(Fmt.time(run.start)) – \(Fmt.time(run.end))")
            }
        }
        .frame(width: 10, height: height, alignment: .top)
        .background(Theme.bg)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .padding(.top, 8)
        .accessibilityLabel(L("Apps through the day, top to bottom"))
    }

    private func blocks(_ scale: DayScale, height: CGFloat) -> some View {
        GeometryReader { geo in
            // Stretches on two Macs at the same time sit side by side.
            let lanes = Lanes.assign(model.blocks.map { ($0.start, $0.end) })
            ZStack(alignment: .topLeading) {
                ForEach(Array(scale.hours), id: \.self) { hour in
                    Hairline().offset(y: CGFloat(hour - scale.hours.lowerBound) * hourHeight)
                }
                ForEach(Array(model.blocks.enumerated()), id: \.element.id) { index, block in
                    let blockHeight = max(4, CGFloat(scale.length(block.duration)) * height - 2)
                    let interval = DateInterval(start: block.start, end: block.end)
                    let width = (geo.size.width - 4) / CGFloat(lanes[index].of)
                    BlockTile(block: block, height: blockHeight, isSelected: model.selection == interval) {
                        model.selection = model.selection == interval ? nil : interval
                    }
                    .frame(width: max(8, width - (lanes[index].of > 1 ? 2 : 0)))
                    .offset(x: 4 + CGFloat(lanes[index].lane) * width, y: CGFloat(scale.fraction(block.start)) * height)
                }
                if let band = selectedBand(scale, height: height) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Theme.accent.opacity(drag == nil ? 0.09 : 0.18))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.accent))
                        .frame(height: band.upperBound - band.lowerBound)
                        .offset(y: band.lowerBound)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geo.size.width, height: height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    let a = min(max(0, value.startLocation.y), height), b = min(max(0, value.location.y), height)
                    drag = min(a, b)...max(a, b)
                }
                .onEnded { _ in
                    if let drag, drag.upperBound - drag.lowerBound > 4 {
                        model.selection = DateInterval(start: scale.date(at: drag.lowerBound / height),
                                                       end: scale.date(at: drag.upperBound / height))
                    }
                    drag = nil
                }
        )
        .padding(.top, 8)
    }
}

private struct BlockTile: View {
    @EnvironmentObject private var model: AppModel
    let block: Block
    let height: CGFloat
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(7, height / 2), style: .continuous)
        let span = DateInterval(start: block.start, end: block.end)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                if height >= 18 { Text(block.title).fontWeight(.semibold).lineLimit(1) }
                if height >= 36 {
                    Text((model.devices.isEmpty ? "" : model.deviceName(forDevice: block.device) + " · ")
                         + "\(Fmt.time(block.start)) – \(Fmt.time(block.end)) · \(Fmt.duration(block.duration))")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, height >= 36 ? 3 : 0)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: height >= 36 ? .topLeading : .leading)
            .background(Palette.color(block.tag).opacity(0.18))
            .overlay(alignment: .leading) { Rectangle().fill(Palette.color(block.tag)).frame(width: 4) }
            .background(Theme.panel)
            .clipShape(shape)
            .overlay(shape.strokeBorder(isSelected ? Theme.accent : Theme.line, lineWidth: isSelected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tagName(block.tag)) · \(block.title) · \(Fmt.time(block.start)) – \(Fmt.time(block.end))"
              + (model.devices.isEmpty ? "" : " · " + model.deviceName(forDevice: block.device)))
        .contextMenu {
            Button(L("Show records")) { model.openDay(.records, during: span) }
            if model.canEdit(span) {
                Menu(L("Change tag")) {
                    ForEach(model.tags.filter(\.enabled)) { tag in Button(tag.displayName) { model.retag(span, as: tag) } }
                }
            }
        }
    }
}

/// The apps of one stretch in the order they were used, each as wide as the
/// time spent in it.
struct AppStrip: View {
    @EnvironmentObject private var model: AppModel
    let interval: DateInterval
    @State private var width: CGFloat = 0

    var body: some View {
        let runs = model.appRuns(in: interval)
        let total = max(runs.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }, 1)
        let usable = max(0, width - CGFloat(max(runs.count - 1, 0)) * 3)
        HStack(spacing: 3) {
            ForEach(Array(runs.enumerated()), id: \.offset) { _, run in
                let width = usable * CGFloat(run.end.timeIntervalSince(run.start) / total)
                RoundedRectangle(cornerRadius: min(7, width / 2), style: .continuous)
                    .fill(Palette.color(run.tag).opacity(0.18))
                    .overlay(alignment: .leading) {
                        if width > 56 {
                            HStack(spacing: 6) {
                                AppIcon(bundleID: run.bundleID, size: 16)
                                Text(run.appName).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                        } else if width > 22 {
                            AppIcon(bundleID: run.bundleID, size: 16).frame(maxWidth: .infinity)
                        }
                    }
                    .frame(width: max(1, width))
                    .help("\(run.appName) · \(Fmt.time(run.start)) – \(Fmt.time(run.end))")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 34)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Apps in the selected session, in order"))
        .accessibilityValue(runs.map(\.appName).joined(separator: L(", ")))
    }
}
