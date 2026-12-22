import Foundation
import SwiftData

/// A load's identity as text, for the Lock Screen to hand back.
enum LoadKey {
    static func string(for load: Load) -> String? {
        (try? JSONEncoder().encode(load.persistentModelID))?.base64EncodedString()
    }

    @MainActor
    static func load(_ key: String, in context: ModelContext) -> Load? {
        guard let data = Data(base64Encoded: key),
              let id = try? JSONDecoder().decode(PersistentIdentifier.self, from: data) else { return nil }
        var descriptor = FetchDescriptor<Load>(predicate: #Predicate { $0.persistentModelID == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

/// Does what the Lock Screen's button says, the same as tapping it on the
/// Today tab: the time goes on the load, and the Lock Screen moves on at
/// once rather than waiting for the app to be opened.
@MainActor
enum TripStepRunner {
    static func install(_ container: ModelContainer) {
        TripStepHandler.perform = { step, kind, loadID in
            await run(step, at: kind, loadID: loadID, context: container.mainContext)
        }
    }

    static func run(_ step: TripSnapshot.Stop.Step, at kind: TripSnapshot.Stop.Kind, loadID: String?,
                    context: ModelContext, now: Date = .now) async {
        if step == .home {
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: TripFinish.key)
        } else {
            guard let loadID, let load = LoadKey.load(loadID, in: context),
                  record(step, at: kind, on: load, now: now) else { return }
            try? context.save()
        }

        // Only move the Lock Screen on if it still shows the stop that was
        // tapped; a second tap on a stale button changes nothing.
        guard let snapshot = TripSnapshotStore.read(), let next = snapshot.next,
              next.kind == kind, next.loadID == loadID else { return }
        await TripSync.shared.publish(snapshot.advanced(by: step, at: now, freeTime: DetentionPolicy.current().freeTime))
    }

    /// Puts the step's time on the load. False when it's already there.
    @discardableResult
    static func record(_ step: TripSnapshot.Stop.Step, at kind: TripSnapshot.Stop.Kind, on load: Load, now: Date) -> Bool {
        switch (step, kind) {
        case (.arrived, .pickup):
            guard load.arrivedAtPickup == nil else { return false }
            load.arrivedAtPickup = now
        case (.arrived, .dropoff):
            guard load.arrivedAtDropoff == nil else { return false }
            load.arrivedAtDropoff = now
        case (.loaded, _):
            guard load.leftPickup == nil else { return false }
            load.leftPickup = now
        case (.delivered, _):
            guard !load.isDelivered else { return false }
            load.markDelivered(at: now)
        default:
            return false
        }
        return true
    }
}
