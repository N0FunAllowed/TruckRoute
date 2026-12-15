import AppIntents
import Foundation

/// The Lock Screen and Dynamic Island's button: Arrived, Loaded, Delivered,
/// Back at yard, without opening the app.
///
/// A Live Activity intent runs in the app's own process, which holds the
/// loads; the widget extension only draws the button. The app installs what
/// the step does in `TripStepHandler` as it launches.
struct TripStepIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Update the trip"
    static var description = IntentDescription("Marks the next stop arrived, loaded or delivered.")
    static var isDiscoverable = false
    static var openAppWhenRun = false

    @Parameter(title: "Step") var step: String
    @Parameter(title: "Stop") var stopKind: String
    @Parameter(title: "Load") var loadID: String

    init() {}

    init(stop: TripSnapshot.Stop) {
        step = stop.nextStep.rawValue
        stopKind = stop.kind.rawValue
        loadID = stop.loadID ?? ""
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let step = TripSnapshot.Stop.Step(rawValue: step),
              let kind = TripSnapshot.Stop.Kind(rawValue: stopKind) else { return .result() }
        await TripStepHandler.perform?(step, kind, loadID.isEmpty ? nil : loadID)
        return .result()
    }
}

/// What a Lock Screen step does, set by the app. Nil in the widget
/// extension, which never runs the intent itself.
@MainActor
enum TripStepHandler {
    static var perform: ((TripSnapshot.Stop.Step, TripSnapshot.Stop.Kind, String?) async -> Void)?
}
