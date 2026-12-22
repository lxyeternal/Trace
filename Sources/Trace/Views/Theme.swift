import AppKit
import SwiftUI
import TraceCore

/// Colours and metrics of the design, each with a light and a dark value.
enum Theme {
    private static func dyn(_ light: UInt32, _ dark: UInt32, alpha: (CGFloat, CGFloat) = (1, 1)) -> Color {
        func make(_ hex: UInt32, _ a: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: a)
        }
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? make(dark, alpha.1) : make(light, alpha.0)
        })
    }

    // Follow the Mac’s accent for actions and selection. Tag colours stay stable.
    static let bg = dyn(0xF5F5F7, 0x19191C)
    static let panel = dyn(0xFFFFFF, 0x262629)
    static let side = dyn(0xE9E9EC, 0x202023)
    static let ink = Color(nsColor: .labelColor)
    static let muted = dyn(0x5E5E63, 0xA3A3A9)
    /// For marks that are not text: axis ticks, empty cells.
    static let faint = dyn(0x000000, 0xFFFFFF, alpha: (0.16, 0.18))
    static let line = dyn(0x000000, 0xFFFFFF, alpha: (0.08, 0.10))
    static let hover = dyn(0x000000, 0xFFFFFF, alpha: (0.05, 0.08))
    static let accent = Color.accentColor
    static let onAccent = Color.white
    static let soft = accent.opacity(0.11)
    /// The present moment: the line across today, today's date, recording.
    static let live = dyn(0xE5484D, 0xFF6369)
    static let liveSoft = dyn(0xE5484D, 0xFF6369, alpha: (0.12, 0.18))
    /// The colour of the app icon, for the app's own mark.
    static let brand = dyn(0x0A6CE0, 0x3B8CFF)
    static let ok = dyn(0x2DA44E, 0x30D158)
    static let shadow = dyn(0x000000, 0x000000, alpha: (0.035, 0.21))
    /// The quiet fill of a control that is not the main action.
    static let fill = dyn(0x000000, 0xFFFFFF, alpha: (0.05, 0.09))
    /// The edge of a raised surface: barely there in light, a lit rim in dark.
    static let rim = dyn(0x000000, 0xFFFFFF, alpha: (0.05, 0.07))

    /// Colours of tags: indigo, orchid, green, amber, red, slate, teal and
    /// brown. None is the blue of buttons and links. Hue and lightness were
    /// chosen together so that any two can be told apart with red-green
    /// colour blindness too; `paletteNames` says them in words.
    static let palette: [Color] = [
        dyn(0x4F36CD, 0x7863F2), dyn(0xC15DD8, 0xDE78E8), dyn(0x51A477, 0x5FD789), dyn(0xCC8111, 0xDCA02A),
        dyn(0x9C0A1E, 0xEF667C), dyn(0x485462, 0xB4BFCE), dyn(0x13829C, 0x219BBB), dyn(0x91664D, 0xA3653D),
    ]
    static var paletteNames: [String] {
        [L("Indigo"), L("Orchid"), L("Green"), L("Amber"), L("Red"), L("Slate"), L("Teal"), L("Brown")]
    }
    /// Something is wrong or used up.
    static let warning = dyn(0xB3261E, 0xFF7B72)

    static let mono = Font.system(size: 12, design: .monospaced)
}

/// The sizes of type. Few, and far enough apart to tell what matters.
enum TypeScale {
    /// The one number a page is about.
    static func display(_ size: CGFloat = 46) -> Font { .system(size: size, weight: .semibold, design: .rounded).monospacedDigit() }
    /// A number that stands out, but less.
    static let figure = Font.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit()
    static let title = Font.system(size: 22, weight: .bold)
    static let heading = Font.system(size: 16, weight: .semibold)
    static let body = Font.system(size: 13)
    static let caption = Font.system(size: 12)
    /// Axis labels and the like.
    static let micro = Font.system(size: 11).monospacedDigit()
}

enum Palette {
    static var colors: [Color] { Theme.palette }

    static func color(_ index: Int) -> Color {
        colors[((index % colors.count) + colors.count) % colors.count]
    }

    /// Untagged activity is drawn in a quiet neutral.
    static func color(_ tag: Tag?) -> Color {
        tag.map { color($0.colorIndex) } ?? Theme.muted.opacity(0.45)
    }
}

extension Color {
    /// A color given as 0xRRGGBB.
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255)
    }
}

// MARK: Surfaces

/// A system material behind a view: the translucent sidebar of a window, or
/// the near-white sheet of a menu.
struct MaterialBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = material
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// A raised surface, for what a page is about. Used sparingly: everything
/// else sits on the page itself, so that being raised still means something.
struct Card<Content: View>: View {
    var padding: EdgeInsets = EdgeInsets(top: 20, leading: 22, bottom: 20, trailing: 22)
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .raised()
    }
}

extension View {
    /// The look of a raised surface: a close shadow for the edge and a wide,
    /// soft one for the lift.
    func raised(radius: CGFloat = 19) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(Theme.panel)
                .shadow(color: Theme.shadow, radius: 1, y: 1)
                .shadow(color: Theme.shadow, radius: 9, y: 4)
        }
        .overlay(shape.strokeBorder(Theme.rim).allowsHitTesting(false))
    }
}

/// A section that sits on the page without a box: a heading, an optional
/// line under it, a control on the right, and the content.
struct Shelf<Content: View, Trailing: View>: View {
    let title: String
    var note: String = ""
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(TypeScale.heading)
                    if !note.isEmpty {
                        Text(note).font(TypeScale.caption).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                trailing
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

extension Shelf where Trailing == EmptyView {
    init(title: String, note: String = "", @ViewBuilder content: () -> Content) {
        self.init(title: title, note: note, trailing: { EmptyView() }, content: content)
    }
}

/// A quiet sunken area that groups a few things on the page.
struct Well<Content: View>: View {
    var padding: EdgeInsets = .hv(16, 14)
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A figure with its name over it, standing on the page.
struct Stat: View {
    let title: String
    let value: String
    var detail: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1)
            Text(value).font(TypeScale.figure).lineLimit(1).minimumScaleFactor(0.7)
            if !detail.isEmpty {
                Text(detail).font(TypeScale.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

extension EdgeInsets {
    static func all(_ v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: v, bottom: v, trailing: v) }
    static func hv(_ h: CGFloat, _ v: CGFloat) -> EdgeInsets { EdgeInsets(top: v, leading: h, bottom: v, trailing: h) }
}

/// The way through time, the same on every page that has a date: back, today
/// and forward at the left edge, then what is on screen.
struct PeriodSteps: View {
    let isCurrent: Bool
    var canGoForward: Bool
    var backLabel = L("Previous")
    var forwardLabel = L("Next")
    let back: () -> Void
    let today: () -> Void
    let forward: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            step("chevron.left", backLabel, back)
            Button(action: today) {
                Text(L("Today")).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isCurrent ? Theme.muted : Theme.ink)
                    .padding(.horizontal, 6).frame(height: 28)
            }
            .buttonStyle(RowFeedback(radius: 8))
            .disabled(isCurrent)
            .help(L("Go to Today"))
            step("chevron.right", forwardLabel, forward).disabled(!canGoForward).opacity(canGoForward ? 1 : 0.35)
        }
        .background(Theme.fill, in: Capsule())
        .fixedSize()
    }

    private func step(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 28)
        }
        .buttonStyle(RowFeedback(radius: 14))
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A tag to pick from several, as a capsule.
struct TagChoice: View {
    let tag: Tag
    let isOn: Bool
    /// Not chosen, but what the thing in front counts as, and by whose word.
    var counts: Tagger.Counting.Source?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if counts == .rules {
                    Image(systemName: "wand.and.stars").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.color(tag)).frame(width: 8)
                } else {
                    Swatch(tag, size: 8, round: true)
                }
                Text(tag.displayName).fontWeight(isOn || counts != nil ? .semibold : .regular)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(isOn ? Palette.color(tag).opacity(0.16) : Theme.fill, in: Capsule())
            .overlay(Capsule(style: .circular).strokeBorder(isOn || counts != nil ? Palette.color(tag) : .clear, lineWidth: isOn ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityValue(counts == nil ? "" : L("Now"))
    }
}

/// What the thing in front counts as, and the tag's time today with it.
struct CountingRow: View {
    let counting: Tagger.Counting
    let summary: DaySummary

    var body: some View {
        HStack(spacing: 6) {
            Text(tagName(counting.tag)).lineLimit(1)
            if counting.source != .rules { Text(L("By hand")).foregroundStyle(.secondary).fixedSize() }
            Spacer(minLength: 8)
            Text(String(format: L("Today %@"), Fmt.duration(summary.byTag.first { $0.id == counting.tag?.id ?? 0 }?.seconds ?? 0)))
                .foregroundStyle(.secondary).fixedSize()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Title row at the top of each page.
struct PageHeader<Leading: View, Trailing: View>: View {
    let title: String
    var subtitle: String = ""
    /// What the page is for; shown when the pointer rests on the title.
    var hint: String = ""
    /// A short highlighted note after the title, e.g. "Today".
    var pill: String = ""
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // One row when everything fits; otherwise the controls move to a
        // row of their own instead of squeezing the title.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                heading
                Spacer(minLength: 12)
                trailing
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) { heading }
                HStack(spacing: 12) { trailing }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 30)
    }

    @ViewBuilder private var heading: some View {
        // With the sidebar folded away, this is the way back to it.
        if model.sidebarHidden { SidebarToggle().padding(.trailing, -6) }
        leading
        if !title.isEmpty { Text(title).font(TypeScale.title).tracking(-0.5).lineLimit(1).help(hint) }
        if !pill.isEmpty {
            Text(pill)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.live)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Theme.liveSoft, in: Capsule())
        }
        if !subtitle.isEmpty {
            Text(subtitle).foregroundStyle(Theme.muted).lineLimit(1)
        }
    }
}

extension PageHeader where Leading == EmptyView {
    init(title: String, subtitle: String = "", hint: String = "", pill: String = "",
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, hint: hint, pill: pill, leading: { EmptyView() }, trailing: trailing)
    }
}

struct SectionTitle: View {
    let title: String
    var note: String = ""

    var body: some View {
        // The note explains the section; it shows when the pointer rests on
        // the title rather than taking up a line of its own.
        Text(title).font(TypeScale.heading)
            .help(note)
    }
}

// MARK: Controls

/// Use the system control for keyboard navigation and selection feedback.
struct Segmented<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options.indices, id: \.self) { index in
                Text(options[index].title).tag(options[index].value)
            }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.large)
        .fixedSize()
    }
}

struct SearchField: View {
    @Binding var text: String
    let placeholder: String
    var width: CGFloat = 170
    /// Set to true from outside to move the keyboard here, e.g. for Command-F.
    var wantsFocus: Binding<Bool>?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onExitCommand {
                    if text.isEmpty { focused = false } else { text = "" }
                }
                .onChange(of: wantsFocus?.wrappedValue ?? false, initial: true) { _, wanted in
                    guard wanted else { return }
                    // A field that has only just appeared cannot take focus yet.
                    DispatchQueue.main.async {
                        focused = true
                        wantsFocus?.wrappedValue = false
                    }
                }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
                    .accessibilityLabel(L("Clear search"))
            }
        }
        .padding(.horizontal, 10)
        .frame(width: width + 44, height: 32)
        .background(Theme.fill, in: Capsule())
        .overlay(Capsule(style: .circular).strokeBorder(focused ? Theme.accent : Theme.line, lineWidth: focused ? 2 : 0.5)
            .allowsHitTesting(false))
        .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// Accent-filled, outlined, or text-only buttons at the design's sizes.
struct TRButtonStyle: ButtonStyle {
    enum Kind { case prominent, bordered, link }
    var kind: Kind = .bordered
    var height: CGFloat = 30
    fileprivate var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    fileprivate func with(hovering: Bool) -> TRButtonStyle {
        var copy = self
        copy.hovering = hovering
        return copy
    }

    func makeBody(configuration: Configuration) -> some View {
        Hoverable(style: self, configuration: configuration)
    }

    /// Brightens slightly under the pointer, as system buttons do.
    private struct Hoverable: View {
        let style: TRButtonStyle
        let configuration: Configuration
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            style.with(hovering: hovering).label(configuration)
                .brightness(hovering && style.kind != .link ? (style.kind == .prominent ? 0.06 : -0.03) : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
                .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }

    fileprivate func label(_ configuration: Configuration) -> some View {
        let shape = Capsule()
        return configuration.label
            .fontWeight(kind == .bordered ? .medium : .semibold)
            .underline(kind == .link && hovering)
            .lineLimit(1)
            .padding(.horizontal, kind == .link ? 0 : 12)
            .frame(minHeight: height)
            .foregroundStyle(foreground)
            .background(background, in: shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(shape)
    }

    private var foreground: Color {
        guard isEnabled else { return Theme.muted }
        switch kind {
        case .prominent: return Theme.onAccent
        case .bordered: return Theme.ink
        case .link: return Theme.accent
        }
    }

    private var background: Color {
        switch kind {
        case .prominent: return isEnabled ? Theme.accent : Theme.fill
        case .bordered: return Theme.fill
        case .link: return .clear
        }
    }
}

extension ButtonStyle where Self == TRButtonStyle {
    static var trProminent: TRButtonStyle { TRButtonStyle(kind: .prominent) }
    static var trBordered: TRButtonStyle { TRButtonStyle(kind: .bordered) }
    static var trLink: TRButtonStyle { TRButtonStyle(kind: .link, height: 20) }
}

/// A 28-point square button holding one symbol.
struct IconButton: View {
    let symbol: String
    let label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(Theme.fill, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(RowFeedback(radius: 14))
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Give the whole row a hit target, including the space between its labels.
struct RowFeedback: ButtonStyle {
    var radius: CGFloat = 9
    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, radius: radius)
    }

    private struct Row: View {
        let configuration: ButtonStyle.Configuration
        let radius: CGFloat
        @State private var inside = false
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(configuration.isPressed ? Theme.line : inside && enabled ? Theme.hover : .clear,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .animation(.easeOut(duration: 0.1), value: inside)
                .onHover { inside = $0 }
        }
    }
}

// MARK: Small pieces

/// A tag's colour as a dot or a rounded square.
struct Swatch: View {
    let color: Color
    var size: CGFloat = 10
    var radius: CGFloat? = 3

    init(_ tag: Tag?, size: CGFloat = 10, round: Bool = false) {
        color = Palette.color(tag)
        self.size = size
        radius = round ? nil : max(2, size * 0.3)
    }

    init(color: Color, size: CGFloat = 10, round: Bool = false) {
        self.color = color
        self.size = size
        radius = round ? nil : max(2, size * 0.3)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: radius ?? size / 2, style: .continuous)
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A tag as a capsule tinted with its colour.
struct TagChip: View {
    let tag: Tag?
    var round = false

    var body: some View {
        HStack(spacing: 5) {
            Swatch(tag, size: 7, round: round)
            Text(tagName(tag)).font(.system(size: 12)).lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(Palette.color(tag).opacity(0.14), in: Capsule())
        .fixedSize()
    }
}

/// A thin proportion bar.
struct Meter: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.fill)
                Capsule().fill(color).frame(width: max(height, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A vertical capsule filled from the bottom with stacked segments.
struct PillColumn: View {
    /// Fractions of the full height, bottom first.
    let segments: [(fraction: Double, color: Color)]
    var width: CGFloat = 18
    var height: CGFloat = 150

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(Array(segments.enumerated().reversed()), id: \.offset) { _, segment in
                Rectangle().fill(segment.color)
                    .frame(height: height * min(max(segment.fraction, 0), 1))
            }
        }
        .frame(width: width, height: height)
        .background(Theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: width / 2, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Words for what a chart shows, for people who cannot see it.
enum Accessible {
    /// "Development 45m; Study 15m", or the zero duration when there is nothing.
    static func breakdown(_ parts: [(tag: Tag?, seconds: TimeInterval)]) -> String {
        let shown = parts.filter { $0.seconds >= 1 }.sorted { $0.seconds > $1.seconds }
        guard !shown.isEmpty else { return Fmt.duration(0) }
        return shown.map { "\(tagName($0.tag)) \(Fmt.duration($0.seconds))" }.joined(separator: "; ")
    }
}

/// One horizontal lane of a day: blocks placed by start and length.
struct Lane: View {
    struct Piece: Identifiable {
        let id: Int
        let start: Double
        let length: Double
        let color: Color
        let tip: String
        var opacity: Double = 1
    }

    let pieces: [Piece]
    var height: CGFloat = 26
    var radius: CGFloat = 6
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            Canvas { context, size in
                for piece in pieces {
                    let rect = CGRect(x: size.width * piece.start, y: 0, width: max(2, size.width * piece.length - 1.5), height: size.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: min(radius, 4), style: .continuous),
                                 with: .color(piece.color.opacity(piece.opacity)))
                }
            }
            .onContinuousHover { phase in
                var found: Int?
                if case .active(let point) = phase {
                    found = pieces.last { point.x >= width * $0.start && point.x <= width * $0.start + max(2, width * $0.length) }?.id
                }
                if found != hovered { hovered = found }
            }
        }
        .frame(height: height)
        .background(Theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: radius + 1, style: .continuous))
        .help(pieces.first { $0.id == hovered }?.tip ?? "")
        .accessibilityChildren { ForEach(pieces) { Rectangle().accessibilityLabel($0.tip) } }
    }
}

/// Many small cells in one drawing. Each still has its tooltip, can be
/// clicked, and is read out on its own.
struct CellCanvas: View {
    let cells: [Int]
    let rect: (Int, CGSize) -> CGRect
    let draw: (GraphicsContext, Int, CGRect) -> Void
    let tip: (Int) -> String
    var isSpoken: (Int) -> Bool = { _ in true }
    var action: ((Int) -> Void)?
    @State private var hovered: Int?

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                for cell in cells { draw(context, cell, rect(cell, size)) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                var found: Int?
                if case .active(let point) = phase { found = cell(at: point, geo.size) }
                if found != hovered { hovered = found }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                if let cell = cell(at: tap.location, geo.size) { action?(cell) }
            }, including: action == nil ? .subviews : .all)
        }
        .help(hovered.map(tip) ?? "")
        .accessibilityChildren {
            ForEach(cells.filter(isSpoken), id: \.self) { cell in
                Rectangle()
                    .accessibilityLabel(tip(cell))
                    .accessibilityAddTraits(action == nil ? [] : .isButton)
                    .accessibilityAction { action?(cell) }
            }
        }
    }

    private func cell(at point: CGPoint, _ size: CGSize) -> Int? {
        cells.first { rect($0, size).insetBy(dx: -1, dy: -1).contains(point) }
    }
}

/// Gives its content the height that goes with the width there is.
struct HeightForWidth: Layout {
    let height: (CGFloat) -> CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: 700, height: 0)).width
        return CGSize(width: width, height: height(width))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

struct Legend: View {
    let tags: [Tag?]

    var body: some View {
        HStack(spacing: 12) {
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                HStack(spacing: 6) {
                    Swatch(tag, size: 8)
                    Text(tagName(tag)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

/// Small grey label, e.g. the kind of a record.
struct Badge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Theme.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .fixedSize()
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 1) }
}

struct EmptyState: View {
    let title: String
    let note: String
    var symbol = "waveform.path.ecg"

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.muted)
            Text(title).font(.system(size: 15, weight: .semibold))
            if !note.isEmpty {
                Text(note).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 380)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The pulse line of the app icon, on a 24-point grid.
struct PulseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(2, 12), (6, 12), (9, 4), (14, 20), (17, 12), (22, 12)]
        let unit = min(rect.width, rect.height) / 24
        var path = Path()
        for (index, p) in points.enumerated() {
            let point = CGPoint(x: rect.minX + p.0 * unit, y: rect.minY + p.1 * unit)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// The app's mark, drawn like the app icon.
struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(stops: [.init(color: Color(red: 0.29, green: 0.66, blue: 1), location: 0),
                                         .init(color: Color(red: 0.04, green: 0.42, blue: 0.88), location: 0.55),
                                         .init(color: Color(red: 0.03, green: 0.29, blue: 0.70), location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                PulseShape()
                    .stroke(Color.white, style: StrokeStyle(lineWidth: size * 0.078, lineCap: .round, lineJoin: .round))
                    .frame(width: size * 0.87, height: size * 0.87)
            )
            .accessibilityHidden(true)
    }
}

// MARK: Event helpers

extension ActivityEvent {
    /// Second line of a record: file path, URL without scheme, or nothing.
    var detail: String? {
        if let path, !path.isEmpty { return Analyzer.abbreviate(path) }
        if let url, !url.isEmpty {
            return url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        }
        return nil
    }

    var headline: String {
        title.isEmpty || title == appName ? appName : "\(appName) · \(title)"
    }

    var kindName: String {
        if isOffline { return L("Logged by hand") }
        if let path, !path.isEmpty { return L("File") }
        if let url, !url.isEmpty { return L("Web page") }
        return title.isEmpty ? L("App") : L("Window")
    }
}

extension Sample {
    var headline: String {
        title.isEmpty || title == appName ? appName : "\(appName) · \(title)"
    }
}

/// Position of a moment inside a span of hours, as a fraction from 0 to 1.
struct DayScale {
    let start: Date
    let hours: ClosedRange<Int>

    /// Covers 08:00 to 20:00, widened to include every record of the day.
    init(day: Date, first: Date?, last: Date?) {
        let calendar = Calendar.current
        let lower = min(8, first.map { calendar.component(.hour, from: $0) } ?? 8)
        var upper = 20
        if let last {
            let hour = calendar.component(.hour, from: last) + 1
            upper = calendar.isDate(last, inSameDayAs: day) ? max(20, hour) : 24
        }
        hours = lower...min(24, upper)
        start = calendar.date(byAdding: .hour, value: lower, to: day) ?? day
    }

    var seconds: Double { Double(hours.count - 1) * 3600 }
    func fraction(_ date: Date) -> Double { date.timeIntervalSince(start) / seconds }
    func length(_ duration: TimeInterval) -> Double { duration / seconds }
    func date(at fraction: Double) -> Date { start.addingTimeInterval(fraction * seconds) }
    /// Hour labels spread evenly, at most `count` of them.
    func labels(step: Int = 2) -> [Int] { Array(stride(from: hours.lowerBound, through: hours.upperBound, by: step)) }
}
