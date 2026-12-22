import SwiftUI
import SwiftData
import UserNotifications

/// Which tab is showing, shared so a widget tap or Siri can switch it.
@MainActor
@Observable
final class AppNavigation {
    static let shared = AppNavigation()

    enum Tab: Hashable { case today, loads, route, history, addresses }

    var tab: Tab = .today
}

/// The driver's screen for the day: the next stop, when to leave, the way
/// there, and one tap to say each stop is done.
struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Environment(RoutePlanner.self) private var planner
    @Environment(\.openURL) private var openURL
    @Query(sort: \Load.pickupDate) private var allLoads: [Load]
    @Query(filter: #Predicate<Place> { $0.isHomeBase }) private var homeBases: [Place]
    @AppStorage(DrivingRules.storageKey) private var followsDrivingRules = true
    @AppStorage(TripFinish.key) private var finishedAt = 0.0
    @AppStorage(DetentionPolicy.freeHoursKey) private var freeHours = DetentionPolicy.defaultFreeHours
    @AppStorage(DetentionPolicy.rateKey) private var detentionRate = 0.0
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @AppStorage(NavigationApp.storageKey) private var navigationApp = NavigationApp.appleMaps
    @AppStorage(ReminderSettings.enabledKey) private var remindersEnabled = true
    @AppStorage("remindersPromptDismissed") private var remindersPromptDismissed = false

    @State private var justDelivered: Load?
    @State private var addingDocument: DocumentRequest?
    @State private var invoicing: Load?
    @State private var editing: Load?
    @State private var isChoosingHomeBase = false
    @State private var isLoggingFuel = false
    @State private var autoPlannedSignature: Int?
    @State private var notificationStatus: UNAuthorizationStatusBox?
    @State private var liveActivityRunning = LiveTrip.isRunning
    /// Bumped on each step the driver taps, for the haptic.
    @State private var stepCount = 0

    private var homeBase: Place? { homeBases.first }
    private var undelivered: [Load] { allLoads.filter { !$0.isDelivered } }
    private var policy: DetentionPolicy {
        DetentionPolicy(freeTime: freeHours * 3600, ratePerHour: detentionRate > 0 ? detentionRate : nil)
    }

    private var loadsByID: [ObjectIdentifier: Load] {
        Dictionary(allLoads.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var trip: TripState? {
        planner.route.map {
            TripProgress.state(
                route: $0,
                progress: LoadProgress.lookup(allLoads),
                finishedAt: finishedAt > 0 ? Date(timeIntervalSince1970: finishedAt) : nil
            )
        }
    }

    private var isStale: Bool {
        guard let homeBase else { return false }
        return planner.isStale(allLoads: allLoads, homeBase: homeBase, rules: followsDrivingRules ? .us : nil)
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { timeline in
                content(now: timeline.date)
            }
            .navigationTitle("Today")
            .toolbar { toolbar }
            .sensoryFeedback(.success, trigger: stepCount)
            .sheet(isPresented: $isChoosingHomeBase) { HomeBaseSheet() }
            .sheet(item: $addingDocument) { request in
                AddDocumentSheet(load: request.load, kind: request.kind)
            }
            .sheet(item: $invoicing) { load in
                InvoiceSheet(load: load)
            }
            .sheet(item: $editing) { load in
                LoadFormView(load: load)
            }
            .sheet(isPresented: $isLoggingFuel) { FuelFormView(purchase: nil) }
            .task { notificationStatus = UNAuthorizationStatusBox(await TripSync.notificationStatus()) }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if homeBase != nil {
            ToolbarItem(placement: .primaryAction) {
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Log fuel", systemImage: "fuelpump") { isLoggingFuel = true }
                    if planner.route != nil {
                        Button("Replan route", systemImage: "arrow.clockwise", action: plan)
                            .disabled(planner.isPlanning)
                    }
                    if LiveTrip.isAvailable, trip?.next != nil {
                        if liveActivityRunning {
                            Button("Remove from Lock Screen", systemImage: "lock.slash") {
                                UserDefaults.standard.set(false, forKey: LiveTrip.enabledKey)
                                LiveTrip.end()
                                liveActivityRunning = false
                            }
                        } else {
                            Button("Show on Lock Screen", systemImage: "lock.iphone") {
                                let loads = loadsByID
                                LiveTrip.start(TripSnapshot.make(trip: trip, now: .now, policy: policy,
                                                                 loadKey: { loads[$0].flatMap(LoadKey.string) }))
                                TripSync.shared.invalidate()
                                liveActivityRunning = true
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        if homeBase == nil {
            ContentUnavailableView {
                Label("Set your home base", systemImage: "house")
            } description: {
                Text("Every route starts from your yard and comes back to it. Set it, add the week's loads, and today's stops show up here.")
            } actions: {
                Button("Set home base") { isChoosingHomeBase = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if let trip, !trip.stops.isEmpty {
            if trip.isFinished && undelivered.isEmpty {
                finished(trip)
            } else {
                tripList(trip, now: now)
            }
        } else if undelivered.isEmpty {
            ContentUnavailableView {
                Label("Nothing on the board", systemImage: "sun.horizon")
            } description: {
                Text("Add the week's loads and today's stops show up here, with when to leave for each one.")
            } actions: {
                Button("Go to Loads") { AppNavigation.shared.tab = .loads }
                    .buttonStyle(.borderedProminent)
            }
        } else if planner.isPlanning {
            ProgressView(planner.progressNote ?? "Planning…")
        } else {
            ContentUnavailableView {
                Label("No route yet", systemImage: "map")
            } description: {
                Text(planner.errorMessage ?? "Plan the \(undelivered.count) load\(undelivered.count == 1 ? "" : "s") on the board to see when to leave for each stop.")
            } actions: {
                Button("Plan route", action: plan)
                    .buttonStyle(.borderedProminent)
            }
            .onAppear(perform: autoPlan)
        }
    }

    // MARK: - The trip

    private func tripList(_ trip: TripState, now: Date) -> some View {
        List {
            if isStale {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        Label("Loads have changed since this was planned.", systemImage: "exclamationmark.arrow.circlepath")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                        Spacer(minLength: 8)
                        Button("Replan", action: plan)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(planner.isPlanning)
                    }
                }
            }

            if let load = justDelivered, load.isDelivered {
                Section {
                    DeliveredCard(
                        load: load,
                        policy: policy,
                        addPOD: { addingDocument = DocumentRequest(load: load, kind: .proofOfDelivery) },
                        invoice: { invoicing = load },
                        dismiss: { withAnimation { justDelivered = nil } }
                    )
                }
            }

            if let next = trip.next {
                Section {
                    NextStopCard(
                        trip: next,
                        position: (trip.nextPosition ?? 0) + 1,
                        count: trip.stops.count,
                        projection: TripProgress.projection(of: next, now: now),
                        detention: TripProgress.detention(of: next, now: now, policy: policy),
                        policy: policy,
                        load: next.stop.loadID.flatMap { loadsByID[$0] },
                        now: now,
                        navigate: { navigate(to: next) },
                        perform: { perform($0, on: next) }
                    )
                }
            }

            if remindersEnabled, !remindersPromptDismissed, notificationStatus?.status == .notDetermined {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Get a heads-up when it's time to leave", systemImage: "bell.badge")
                            .font(.subheadline.weight(.semibold))
                        Text("A reminder before each departure, a warning if a deadline is slipping, and a nudge when detention starts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Turn on reminders") {
                                Task {
                                    _ = await TripSync.requestNotificationPermission()
                                    notificationStatus = UNAuthorizationStatusBox(await TripSync.notificationStatus())
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            Button("Not now") { remindersPromptDismissed = true }
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            if !trip.upcoming.isEmpty {
                let projected = TripProgress.projectedArrivals(trip, now: now)
                Section("Later") {
                    ForEach(trip.upcoming) { stop in
                        UpcomingStopRow(trip: stop, arrival: projected[stop.routeIndex] ?? stop.stop.scheduledArrival)
                    }
                }
            }

            let done = trip.done
            if !done.isEmpty {
                Section {
                    ForEach(done.reversed()) { stop in
                        DoneStopRow(trip: stop, detention: TripProgress.detention(of: stop, now: now, policy: policy))
                            .contextMenu {
                                if stop.id == trip.previous?.id {
                                    Button("Undo", systemImage: "arrow.uturn.backward") { undo(stop) }
                                }
                                if let id = stop.stop.loadID, let load = loadsByID[id] {
                                    Button("Add photo or scan", systemImage: "doc.viewfinder") {
                                        addingDocument = DocumentRequest(load: load, kind: stop.stop.kind == .dropoff ? .proofOfDelivery : .other)
                                    }
                                    if load.isDelivered {
                                        Button("Invoice", systemImage: "doc.richtext") { invoicing = load }
                                    }
                                }
                            }
                    }
                } header: {
                    Text("Done")
                } footer: {
                    if trip.previous?.phase.isDone == true {
                        Text("Touch and hold the last stop to undo it.")
                    }
                }
            }
        }
        .animation(.default, value: trip.nextPosition)
    }

    private func finished(_ trip: TripState) -> some View {
        let delivered = trip.stops.filter { $0.stop.kind == .dropoff }
        let pay = delivered.compactMap(\.stop.loadRate).reduce(0, +)
        return ContentUnavailableView {
            Label("All done", systemImage: "checkmark.seal.fill")
                .foregroundStyle(.green)
        } description: {
            Text(pay > 0
                 ? "\(delivered.count) load\(delivered.count == 1 ? "" : "s") delivered, \(Format.money(pay)) earned. New loads you add show up here."
                 : "Every stop is done. New loads you add show up here.")
        } actions: {
            Button("See History") { AppNavigation.shared.tab = .history }
        }
    }

    // MARK: - Steps

    enum Step {
        case onMyWay, arrived, loaded, delivered, home, undoArrival
        /// The whole load was run on a day gone by and never marked.
        case alreadyDelivered
    }

    private func perform(_ step: Step, on trip: TripStop) {
        let now = Date.now
        let load = trip.stop.loadID.flatMap { loadsByID[$0] }
        switch step {
        case .onMyWay:
            load?.headedToPickupAt = now
        case .arrived:
            if trip.stop.kind == .pickup { load?.arrivedAtPickup = now }
            if trip.stop.kind == .dropoff { load?.arrivedAtDropoff = now }
        case .loaded:
            load?.leftPickup = now
        case .delivered:
            if let load {
                load.markDelivered(at: now)
                withAnimation { justDelivered = load }
            }
        case .home:
            finishedAt = now.timeIntervalSince1970
            justDelivered = nil
        case .undoArrival:
            if trip.stop.kind == .pickup { load?.arrivedAtPickup = nil }
            if trip.stop.kind == .dropoff { load?.arrivedAtDropoff = nil }
        case .alreadyDelivered:
            // No times: nobody knows when it really happened, and made-up
            // ones would end up on an invoice.
            load?.isDelivered = true
        }
        stepCount += 1
    }

    private func undo(_ trip: TripStop) {
        let load = trip.stop.loadID.flatMap { loadsByID[$0] }
        switch trip.stop.kind {
        case .pickup:
            // Arriving at the drop-off also marks the pickup done, so
            // undoing the pickup undoes that too.
            load?.leftPickup = nil
            load?.arrivedAtDropoff = nil
        case .dropoff:
            load?.markUndelivered()
            if justDelivered === load { justDelivered = nil }
        case .end:
            finishedAt = 0
        case .start:
            break
        }
    }

    private func navigate(to trip: TripStop) {
        // Setting off for a pickup is the one departure nothing else
        // records; tapping Navigate is as good a sign as any.
        if trip.stop.kind == .pickup, trip.phase == .upcoming, !trip.isEnRoute,
           let load = trip.stop.loadID.flatMap({ loadsByID[$0] }) {
            load.headedToPickupAt = .now
        }
        navigationApp.openDirections(
            to: trip.stop.coordinate,
            name: trip.stop.placeName.isEmpty ? trip.stop.address : trip.stop.placeName,
            openURL: openURL
        )
    }

    private func plan() {
        guard let homeBase else { return }
        let all = allLoads
        Task { await planner.planBoard(all, from: homeBase) }
    }

    /// Plans once, on first sight, the way the Route tab does.
    private func autoPlan() {
        guard let homeBase, planner.errorMessage == nil, !planner.isPlanning else { return }
        let signature = RoutePlanner.signature(loads: undelivered, homeBase: homeBase, rules: followsDrivingRules ? .us : nil)
        guard signature != autoPlannedSignature else { return }
        autoPlannedSignature = signature
        plan()
    }
}

/// `UNAuthorizationStatus` isn't `Equatable`-friendly in `@State` across
/// SDKs; a small box keeps the view simple.
struct UNAuthorizationStatusBox: Equatable {
    let status: UNAuthorizationStatus
    init(_ status: UNAuthorizationStatus) { self.status = status }
}

struct DocumentRequest: Identifiable {
    let id = UUID()
    let load: Load
    let kind: LoadDocument.Kind
}

// MARK: - Next stop

private struct NextStopCard: View {
    let trip: TripStop
    let position: Int
    let count: Int
    let projection: StopProjection
    let detention: TimeInterval?
    let policy: DetentionPolicy
    let load: Load?
    let now: Date
    let navigate: () -> Void
    let perform: (TodayView.Step) -> Void


    private var stop: RouteStop { trip.stop }

    /// The update to send the broker from where the load stands now.
    private var checkCall: (stage: CheckCall.Stage, details: CheckCall.Details)? {
        guard stop.kind == .pickup || stop.kind == .dropoff else { return nil }
        let stage: CheckCall.Stage
        var detentionStarts: Date?
        switch trip.phase {
        case .upcoming:
            if trip.isEnRoute || stop.kind == .dropoff {
                stage = .enRoute(eta: projection.arrival)
            } else {
                stage = .leaving(at: projection.leaveBy.map { max($0, now) }, eta: projection.arrival)
            }
        case .arrived(let arrived):
            stage = .arrived(at: arrived)
            detentionStarts = policy.startsAt(arrived: arrived, appointment: trip.appointment)
        case .done:
            return nil
        }
        let details = CheckCall.Details(
            kind: stop.kind,
            place: stop.placeName.isEmpty ? stop.address : stop.placeName,
            address: stop.placeName.isEmpty ? "" : stop.address,
            loadNumber: load?.loadNumber ?? "",
            lateBy: projection.isLate ? projection.lateBy : nil,
            deadline: stop.deadline,
            detentionStartsAt: detentionStarts,
            signature: BusinessInfo.current().name
        )
        return (stage, details)
    }

    /// Planned for a day that's already over: most likely run and never
    /// marked, rather than a day and a half late.
    private var isFromAnEarlierDay: Bool {
        guard let day = stop.day, trip.phase == .upcoming, !trip.isEnRoute else { return false }
        return Calendar.current.startOfDay(for: day) < Calendar.current.startOfDay(for: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(stop.kind.label)
                    .font(.caption.weight(.bold))
                    .textCase(.uppercase)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(stop.kind.color.opacity(0.18), in: .capsule)
                    .foregroundStyle(stop.kind == .end ? Color.secondary : stop.kind.color)
                Spacer()
                Text("Stop \(position) of \(count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(stop.placeName.isEmpty ? stop.address : stop.placeName)
                    .font(.title2.weight(.bold))
                if !stop.placeName.isEmpty {
                    Text(stop.address)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let reference = stop.loadReference {
                    Text(load.map { $0.loadNumber.isEmpty ? reference : "\(reference) · #\($0.loadNumber)" } ?? reference)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            times

            status

            if let notes = placeNotes, !notes.isEmpty {
                Label(notes, systemImage: "note.text")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            actions
        }
        .padding(.vertical, 6)
    }

    private var placeNotes: String? {
        switch stop.kind {
        case .pickup: load?.pickup?.notes
        case .dropoff: load?.dropoff?.notes
        default: nil
        }
    }

    private var times: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            if trip.phase == .upcoming {
                GridRow {
                    if trip.isEnRoute, let departed = trip.departedTowardAt {
                        timeCell("Left", departed)
                    } else if let leave = projection.leaveBy {
                        timeCell("Leave by", leave, highlight: leave < now ? .orange : nil)
                    } else {
                        timeCell("Leave by", nil)
                    }
                    timeCell(trip.isEnRoute || (projection.leaveBy ?? now) < now ? "Arrive about" : "Arrive", projection.arrival,
                             highlight: projection.isLate ? .red : nil)
                }
            } else if let arrived = trip.phase.arrivedAt {
                GridRow {
                    timeCell("Arrived", arrived)
                    if let start = stop.windowStart, start > arrived {
                        timeCell("Opens", start)
                    } else if let deadline = stop.deadline {
                        timeCell(stop.kind == .dropoff ? "Due by" : "Closes", deadline)
                    }
                }
            }
            if trip.phase == .upcoming, stop.windowStart != nil || stop.deadline != nil {
                GridRow {
                    if let start = stop.windowStart {
                        timeCell("Opens", start)
                    }
                    if let deadline = stop.deadline {
                        timeCell(stop.kind == .dropoff ? "Due by" : "Closes", deadline)
                    }
                }
            }
        }
    }

    private func timeCell(_ title: LocalizedStringKey, _ date: Date?, highlight: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(date.map { Format.time($0, listedUnder: now) } ?? "—")
                .font(.headline.monospacedDigit())
                .foregroundStyle(highlight ?? .primary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var status: some View {
        if isFromAnEarlierDay, let day = stop.day {
            VStack(alignment: .leading, spacing: 8) {
                Label("This was planned for \(day.formatted(.dateTime.weekday(.wide))). If it's already been run, mark it delivered and Today moves on.",
                      systemImage: "calendar.badge.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
                Button("Already delivered", systemImage: "checkmark.circle") { perform(.alreadyDelivered) }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .foregroundStyle(.orange)
            }
        } else if trip.phase == .upcoming, projection.isLate, let arrival = projection.arrival, let deadline = stop.deadline {
            Label {
                Text(trip.isEnRoute
                     ? "Running \(Format.duration(projection.lateBy)) late: about \(Format.time(arrival, listedUnder: now)), after the \(Format.time(deadline, listedUnder: now)) cutoff. Worth a call ahead."
                     : "Leaving now gets you there about \(Format.time(arrival, listedUnder: now)), \(Format.duration(projection.lateBy)) after the \(Format.time(deadline, listedUnder: now)) cutoff. Worth a call ahead.")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            .font(.subheadline)
            .foregroundStyle(.red)
        } else if trip.phase == .upcoming, !trip.isEnRoute, let leave = projection.leaveBy, stop.kind != .end {
            if leave <= now {
                Label("Time to go — you were due to leave at \(Format.time(leave, listedUnder: now)).", systemImage: "clock.badge.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if leave.timeIntervalSince(now) < 12 * 3600 {
                Label {
                    Text("Leave \(leave, style: .relative)")
                } icon: {
                    Image(systemName: "clock")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        } else if case .arrived(let arrived) = trip.phase, stop.kind != .end {
            DetentionStatus(
                arrived: arrived,
                startsAt: policy.startsAt(arrived: arrived, appointment: trip.appointment),
                detention: detention ?? 0,
                policy: policy,
                now: now
            )
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            primaryButton
            HStack(spacing: 10) {
                Button(action: navigate) {
                    Label("Navigate", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                if hasSecondaryActions {
                    Menu {
                        secondaryActions
                    } label: {
                        Label("More", systemImage: "ellipsis")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 28, minHeight: 22)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .controlSize(.large)
    }

    private var hasSecondaryActions: Bool {
        switch (stop.kind, trip.phase) {
        case (.pickup, .upcoming), (.dropoff, .upcoming): true
        case (.pickup, .arrived), (.dropoff, .arrived): true
        default: false
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        let (title, symbol, step): (LocalizedStringKey, String, TodayView.Step) = {
            switch (stop.kind, trip.phase) {
            case (.pickup, .arrived): ("Loaded", "shippingbox.fill", .loaded)
            case (.dropoff, .arrived): ("Delivered", "checkmark.circle.fill", .delivered)
            case (.end, _): ("Back at yard", "house.fill", .home)
            default: ("Arrived", "flag.fill", .arrived)
            }
        }()
        Button { perform(step) } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .symbolRenderingMode(.monochrome)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(stop.kind == .end ? .gray : stop.kind.color)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        switch (stop.kind, trip.phase) {
        case (.pickup, .upcoming):
            if !trip.isEnRoute {
                Button("On my way", systemImage: "steeringwheel") { perform(.onMyWay) }
            }
            Button("Loaded (skip arrival)", systemImage: "shippingbox") { perform(.loaded) }
        case (.dropoff, .upcoming):
            Button("Delivered (skip arrival)", systemImage: "checkmark.circle") { perform(.delivered) }
        case (_, .arrived):
            Button("Undo arrival", systemImage: "arrow.uturn.backward") { perform(.undoArrival) }
        default:
            EmptyView()
        }
        if let checkCall {
            BrokerUpdateActions(load: load, stage: checkCall.stage, details: checkCall.details, now: now)
        }
    }
}

/// Call the broker, or send them where the load stands by text or email,
/// already written.
struct BrokerUpdateActions: View {
    let load: Load?
    let stage: CheckCall.Stage
    let details: CheckCall.Details
    let now: Date

    @Environment(\.openURL) private var openURL

    var body: some View {
        let message = CheckCall.message(stage, details, now: now)
        Section("Broker") {
            if let phone = load?.brokerPhone, let call = CheckCall.callURL(phone) {
                Button("Call broker", systemImage: "phone") { openURL(call) }
                if let text = CheckCall.textURL(phone, body: message) {
                    Button("Text update", systemImage: "message") { openURL(text) }
                }
            }
            if let email = load?.brokerEmail,
               let mail = CheckCall.emailURL(email, subject: CheckCall.subject(stage, details), body: message) {
                Button("Email update", systemImage: "envelope") { openURL(mail) }
            }
            ShareLink(item: message) {
                Label("Share update", systemImage: "square.and.arrow.up")
            }
        }
    }
}

private struct DetentionStatus: View {
    let arrived: Date
    let startsAt: Date
    let detention: TimeInterval
    let policy: DetentionPolicy
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "timer")
                Text("At the dock")
                Text(timerInterval: arrived...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
            }
            .font(.subheadline.weight(.semibold))
            if detention > 0 {
                Text(policy.charge(for: detention).map {
                    "Detention \(Format.duration(detention)) · \(Format.exactMoney($0)) so far"
                } ?? "Detention \(Format.duration(detention)) so far")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                Text("Get your in and out times on the paperwork.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Free time ends \(Format.time(startsAt, listedUnder: now)); detention after that.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DeliveredCard: View {
    let load: Load
    let policy: DetentionPolicy
    let addPOD: () -> Void
    let invoice: () -> Void
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Delivered", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer()
                Button("Close", systemImage: "xmark", action: dismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Text(load.rate.map { "\(load.displayName) · \(Format.money($0))" } ?? load.displayName)
                .font(.subheadline)
            let detention = load.detention(policy)
            if detention > 0 {
                Text(policy.charge(for: detention).map {
                    "Detention \(Format.duration(detention)), \(Format.exactMoney($0)) — it goes on the invoice."
                } ?? "Detention \(Format.duration(detention)). Set a rate in Settings to bill it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let deliveredAt = load.deliveredAt, let dropoff = load.dropoff {
                Menu {
                    BrokerUpdateActions(
                        load: load,
                        stage: .delivered(at: deliveredAt),
                        details: CheckCall.Details(kind: .dropoff, place: dropoff.displayName,
                                                   address: dropoff.name.trimmed.isEmpty ? "" : dropoff.address,
                                                   loadNumber: load.loadNumber, signature: BusinessInfo.current().name),
                        now: .now
                    )
                } label: {
                    Label("Tell the broker", systemImage: "bubble.left.and.text.bubble.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            HStack {
                Button(action: addPOD) {
                    Label(hasPOD ? "Add another" : "Add proof of delivery", systemImage: "doc.viewfinder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button(action: invoice) {
                    Label("Invoice", systemImage: "doc.richtext")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            if hasPOD {
                Label("Proof of delivery saved", systemImage: "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var hasPOD: Bool {
        load.documents?.contains { $0.kind == .proofOfDelivery } ?? false
    }
}

private struct UpcomingStopRow: View {
    let trip: TripStop
    /// When it's reached as things stand: the plan's time, or later if the
    /// day is running behind.
    let arrival: Date?

    private var isLate: Bool {
        guard let arrival, let deadline = trip.stop.deadline else { return trip.stop.isLate }
        return arrival > deadline
    }

    private var isBehind: Bool {
        guard let arrival, let planned = trip.stop.scheduledArrival else { return false }
        return arrival.timeIntervalSince(planned) >= 5 * 60
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: trip.stop.kind == .pickup ? "arrow.up.circle.fill" : trip.stop.kind == .dropoff ? "arrow.down.circle.fill" : "house.circle.fill")
                .foregroundStyle(trip.stop.kind.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.stop.placeName.isEmpty ? trip.stop.address : trip.stop.placeName)
                    .font(.subheadline.weight(.semibold))
                Text([trip.stop.kind.label, trip.stop.loadReference].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let arrival {
                    Text((isBehind ? "~" : "") + Format.time(arrival, listedUnder: .now))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(isLate ? Color.red : isBehind ? Color.orange : Color.primary)
                }
                if isLate {
                    Text("late")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else if let leave = trip.stop.scheduledLeave, !isBehind {
                    Text("leave \(Format.time(leave, listedUnder: .now))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DoneStopRow: View {
    let trip: TripStop
    let detention: TimeInterval?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(trip.stop.placeName.isEmpty ? trip.stop.address : trip.stop.placeName)
                    .font(.subheadline)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let detention, detention > 0 {
                    Text("Detention \(Format.duration(detention))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
        }
        .foregroundStyle(.secondary)
    }

    private var summary: String {
        var parts = [trip.stop.kind == .end ? "Back at the yard" : trip.stop.kind.label]
        if let arrived = trip.phase.arrivedAt, let left = trip.phase.leftAt {
            parts.append("\(Format.time(arrived, listedUnder: .now))–\(Format.time(left, listedUnder: .now))")
        } else if let time = trip.phase.leftAt ?? trip.phase.arrivedAt {
            parts.append(Format.time(time, listedUnder: .now))
        }
        return parts.joined(separator: " · ")
    }
}
