import AppKit
import EventKit
import TraceCore

/// Reads the calendars set up on this Mac, whatever account they come from.
/// Only reads, only when asked, and keeps nothing: Trace stores no events.
final class CalendarReader {
    /// Called on the main queue when calendars or events change.
    var onChange: (() -> Void)?

    // Made on first use, so the system is not asked about calendars at all
    // while the setting is off.
    private lazy var store: EKEventStore = {
        let store = EKEventStore()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.onChange?()
        }
        return store
    }()
    private var observer: NSObjectProtocol?

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Shows the system's question the first time; afterwards answers at once.
    func requestAccess() async -> Bool {
        if hasAccess { return true }
        return (try? await store.requestFullAccessToEvents()) ?? false
    }

    /// The events that touch `interval`, without cancelled and declined ones.
    func entries(in interval: DateInterval) -> [CalendarEntry] {
        guard hasAccess else { return [] }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true,
                  let start = event.startDate, let end = event.endDate else { return nil }
            var color: UInt32?
            if let rgb = event.calendar.color?.usingColorSpace(.sRGB) {
                color = UInt32(rgb.redComponent * 255) << 16 | UInt32(rgb.greenComponent * 255) << 8 | UInt32(rgb.blueComponent * 255)
            }
            return CalendarEntry(title: event.title ?? "", start: start, end: end,
                                 calendar: event.calendar.title, color: color, allDay: event.isAllDay)
        }
    }
}
