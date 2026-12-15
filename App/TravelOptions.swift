import MapKit
import SwiftUI

struct TravelOptions: View {
    @Binding var item: Entry
    @State private var origin = ""
    @State private var walking = false
    @State private var searching = false
    @State private var explanation: String?

    var body: some View {
        DisclosureGroup(item.travelMinutes.map { "Travel · \($0) min" } ?? "Travel time") {
            Stepper(
                "\(item.travelMinutes ?? 0) min",
                value: Binding(
                    get: { item.travelMinutes ?? 0 }, set: { update($0) }), in: 0...720, step: 5)
            if let minutes = item.travelMinutes {
                Text("Leave \(item.departure.formatted(date: .abbreviated, time: .shortened))")
                Toggle(
                    "Alert when leaving",
                    isOn: Binding(
                        get: { item.alertMinutes == minutes },
                        set: { item.alertMinutes = $0 ? minutes : nil }))
            }
            if !item.location.isEmpty {
                TextField("Starting address", text: $origin)
                Picker("Mode", selection: $walking) {
                    Text("Driving").tag(false)
                    Text("Walking").tag(true)
                }
                Button(searching ? "Checking route…" : "Estimate with Apple Maps") {
                    Task { await estimate() }
                }.disabled(origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || searching)
                if let explanation { Text(explanation).font(.caption) }
                Text(
                    "Estimating sends both addresses to Apple Maps. Check the matched places. Estimates do not update automatically."
                )
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func update(_ minutes: Int) {
        let linked = item.travelMinutes != nil && item.travelMinutes == item.alertMinutes
        item.travelMinutes = minutes == 0 ? nil : minutes
        if linked { item.alertMinutes = item.travelMinutes }
    }

    private func place(_ text: String) async throws -> MKMapItem {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        let result = try await MKLocalSearch(request: request).start()
        guard let place = result.mapItems.first else { throw MKError(.placemarkNotFound) }
        return place
    }

    private func estimate() async {
        let start = origin
        let end = item.location
        let arrival = item.start
        let onFoot = walking
        searching = true
        explanation = nil
        defer { searching = false }
        do {
            let from = try await place(start)
            let to = try await place(end)
            let request = MKDirections.Request()
            request.source = from
            request.destination = to
            request.transportType = onFoot ? .walking : .automobile
            if arrival > Date.now { request.arrivalDate = arrival }
            let response = try await MKDirections(request: request).calculateETA()
            guard start == origin, end == item.location, arrival == item.start, onFoot == walking else { return }
            let minutes = max(5, Int(ceil(response.expectedTravelTime / 300)) * 5)
            guard minutes <= 720 else {
                explanation = "This trip exceeds 12 hours."
                return
            }
            explanation = "\(from.name ?? start) → \(to.name ?? end) · \(minutes) min"
            update(minutes)
        } catch { explanation = error.localizedDescription }
    }
}
