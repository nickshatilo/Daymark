#if os(iOS)
    import EventKitUI
    import SwiftUI

    /// A separate, main-thread store keeps UIKit objects out of the background sync actor.
    @MainActor
    final class SystemOccurrence: Identifiable {
        let store: EKEventStore
        let event: EKEvent

        init(_ entry: Entry) throws {
            let store = EKEventStore()
            guard entry.remote, !entry.task,
                let calendar = store.calendar(withIdentifier: entry.calendar)
            else { throw CalendarFailure.unavailable }
            let query = store.predicateForEvents(
                withStart: entry.start.addingTimeInterval(-1), end: entry.start.addingTimeInterval(1),
                calendars: [calendar])
            guard
                let match = store.events(matching: query).first(where: {
                    $0.calendarItemIdentifier == entry.key && $0.startDate == entry.start
                })
            else { throw CalendarFailure.changed }
            self.store = store
            self.event = match
        }
    }

    struct SystemEventDetails: UIViewControllerRepresentable {
        let occurrence: SystemOccurrence
        let finish: () -> Void

        func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

        func makeUIViewController(context: Context) -> UINavigationController {
            let details = EKEventViewController()
            details.event = occurrence.event
            details.allowsEditing = true
            details.allowsCalendarPreview = true
            details.delegate = context.coordinator
            details.navigationItem.leftBarButtonItem = UIBarButtonItem(
                systemItem: .close,
                primaryAction: UIAction { [weak coordinator = context.coordinator] _ in
                    coordinator?.finish()
                })
            return UINavigationController(rootViewController: details)
        }

        func updateUIViewController(_ controller: UINavigationController, context: Context) {}

        @MainActor
        final class Coordinator: NSObject, @preconcurrency EKEventViewDelegate {
            let finish: () -> Void
            init(finish: @escaping () -> Void) { self.finish = finish }
            func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction) {
                finish()
            }
        }
    }
#endif
