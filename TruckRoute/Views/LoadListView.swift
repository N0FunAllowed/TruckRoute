import SwiftUI
import SwiftData

struct LoadListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Load.pickupDate) private var loads: [Load]
    @Query(filter: #Predicate<Place> { $0.isHomeBase }) private var homeBases: [Place]
    /// Read so amounts redraw when the currency is changed in Settings.
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @State private var editing: Load?
    @State private var isAdding = false
    @State private var isShowingSaved = false
    @State private var isScanning = false
    @State private var scanned: ScannedLoad?
    @State private var addingDocument: DocumentRequest?
    @State private var invoicing: Load?
    @State private var showDelivered = false
    @State private var pendingDeletion: Load?
    @State private var isShowingSettings = false
    @State private var isChoosingHomeBase = false
    /// The load just kept in the Saved tab, for a short confirmation.
    @State private var justSaved: Load?
    @State private var pendingScan: ScannedLoad?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var visibleLoads: [Load] {
        showDelivered ? loads : loads.filter { !$0.isDelivered }
    }

    private var undelivered: [Load] { loads.filter { !$0.isDelivered } }
    private var deliveredCount: Int { loads.count - undelivered.count }

    /// What's still outstanding, so it's visible without planning a route.
    private var outstandingTotal: Double? {
        let rates = undelivered.compactMap(\.rate)
        return rates.isEmpty ? nil : rates.reduce(0, +)
    }

    var body: some View {
        NavigationStack {
            Group {
                if loads.isEmpty {
                    gettingStarted
                } else if visibleLoads.isEmpty {
                    ContentUnavailableView(
                        "All caught up",
                        systemImage: "checkmark.circle",
                        description: Text("Every load is delivered.")
                    )
                } else {
                    list
                }
            }
            .navigationTitle("Loads")
            .sensoryFeedback(.success, trigger: deliveredCount) { old, new in new > old }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Add load", systemImage: "plus") {
                        Button("New load", systemImage: "square.and.pencil") { isAdding = true }
                        Button("From a saved load", systemImage: "star") { isShowingSaved = true }
                        Button("Scan a rate confirmation", systemImage: "doc.text.viewfinder") { isScanning = true }
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Toggle("Show delivered", isOn: $showDelivered)
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Settings", systemImage: "gear") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isAdding) {
                LoadFormView(load: nil)
            }
            .sheet(item: $editing) { load in
                LoadFormView(load: load)
            }
            .sheet(isPresented: $isShowingSaved) {
                SavedLoadsView(onAdded: { isShowingSaved = false }, showsDoneButton: true)
            }
            .sheet(isPresented: $isScanning, onDismiss: {
                // The review form opens once the scan sheet is out of the way.
                if let pending = pendingScan { scanned = pending; pendingScan = nil }
            }) {
                RateConScanSheet { result in pendingScan = result }
            }
            .sheet(item: $scanned) { result in
                LoadFormView(load: nil, prefill: result.draft, scan: result)
            }
            .sheet(item: $addingDocument) { request in
                AddDocumentSheet(load: request.load, kind: request.kind)
            }
            .sheet(item: $invoicing) { load in
                InvoiceSheet(load: load)
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isChoosingHomeBase) {
                HomeBaseSheet()
            }
            .alert(
                "Saved for reuse",
                isPresented: Binding(get: { justSaved != nil }, set: { if !$0 { justSaved = nil } }),
                presenting: justSaved
            ) { _ in
                Button("OK") {}
            } message: { load in
                Text("\(load.displayName) is in your saved loads, ready to add on any day. Find them under + on the Loads tab.")
            }
            .confirmationDialog(
                pendingDeletion.map { "Delete \($0.displayName)?" } ?? "",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                presenting: pendingDeletion
            ) { load in
                Button("Delete", role: .destructive) { context.delete(load) }
            }
        }
    }

    /// The first screen anyone sees. Says what the app is for and puts the
    /// one thing it can't work without, a home base, a tap away instead of
    /// behind the gear.
    private var gettingStarted: some View {
        ContentUnavailableView {
            Label("Plan your week", systemImage: "shippingbox")
        } description: {
            Text(homeBases.isEmpty
                 ? "Start with your home base — the yard every route starts from. Then add this week's loads, and the Route tab puts them in order and times every stop."
                 : "Add this week's loads, and the Route tab puts them in order, times every stop and shows what each one pays per mile.")
        } actions: {
            if homeBases.isEmpty {
                Button("Set home base") { isChoosingHomeBase = true }
                    .buttonStyle(.borderedProminent)
                Button("Add a load") { isAdding = true }
            } else {
                Button("Add a load") { isAdding = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var list: some View {
        List {
            if let outstandingTotal {
                Section {
                    (typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout())) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Still to deliver")
                                .font(.subheadline.weight(.semibold))
                            Text("\(undelivered.count) load\(undelivered.count == 1 ? "" : "s")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(Format.money(outstandingTotal))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }

            ForEach(groupedByDay, id: \.day) { group in
                Section {
                    ForEach(group.loads) { load in
                        Button {
                            editing = load
                        } label: {
                            LoadRow(load: load)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .leading) {
                            Button(load.isDelivered ? "Mark planned" : "Mark delivered") {
                                toggleDelivered(load)
                            }
                            .tint(load.isDelivered ? .orange : .green)
                            if load.isDelivered {
                                Button(load.isPaid ? "Mark unpaid" : "Mark paid") {
                                    if load.isPaid { load.markUnpaid() } else { load.markPaid() }
                                }
                                .tint(load.isPaid ? .gray : .blue)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", role: .destructive) {
                                pendingDeletion = load
                            }
                        }
                        .contextMenu {
                            // The swipe actions, again where a long press
                            // finds them: swipes are easy to never discover.
                            Button(
                                load.isDelivered ? "Mark planned" : "Mark delivered",
                                systemImage: load.isDelivered ? "arrow.uturn.backward" : "checkmark.circle"
                            ) {
                                toggleDelivered(load)
                            }
                            if load.isDelivered {
                                Button(load.isPaid ? "Mark unpaid" : "Mark paid", systemImage: "dollarsign.circle") {
                                    if load.isPaid { load.markUnpaid() } else { load.markPaid() }
                                }
                            }
                            Button("Edit", systemImage: "pencil") {
                                editing = load
                            }
                            Button("Add photo or scan", systemImage: "doc.viewfinder") {
                                addingDocument = DocumentRequest(load: load, kind: load.isDelivered ? .proofOfDelivery : .rateConfirmation)
                            }
                            if load.isDelivered {
                                Button("Invoice", systemImage: "doc.richtext") { invoicing = load }
                            }
                            Button("Save for reuse", systemImage: "star") {
                                saveForReuse(load)
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                pendingDeletion = load
                            }
                        }
                    }
                } header: {
                    Text(Format.dayHeading(group.day))
                } footer: {
                    // A day gone by with loads still on it is usually loads
                    // that were run and never marked.
                    if group.day < Calendar.current.startOfDay(for: .now),
                       group.loads.contains(where: { !$0.isDelivered }) {
                        Text("Already delivered? Swipe right, or touch and hold, to mark it.")
                    }
                }
            }
        }
    }

    private func toggleDelivered(_ load: Load) {
        if load.isDelivered {
            load.markUndelivered()
        } else if Calendar.current.isDateInToday(load.pickupDate) || load.pickupDate > .now {
            load.markDelivered()
        } else {
            // Run on a day gone by: no time, like Today's "Already
            // delivered". Stamping now would put the wrong date on the
            // invoice and into detention.
            load.isDelivered = true
        }
    }

    private func saveForReuse(_ load: Load) {
        let saved = SavedLoad()
        saved.capture(load.draft)
        context.insert(saved)
        justSaved = load
    }

    private var groupedByDay: [(day: Date, loads: [Load])] {
        let calendar = Calendar.current
        return Dictionary(grouping: visibleLoads) { calendar.startOfDay(for: $0.pickupDate) }
            .map { (day: $0.key, loads: $0.value.sorted { $0.pickupDate < $1.pickupDate }) }
            .sorted { $0.day < $1.day }
    }
}

private struct LoadRow: View {
    let load: Load

    /// "7:00 AM – 9:00 AM · deliver by 2:00 PM": when the truck has to be
    /// where, without opening the load. Later days get their weekday.
    private var timing: String {
        let day = load.pickupDate
        var text = Format.time(load.pickupDate, listedUnder: day)
        if let closes = load.pickupWindowEnd {
            text += " – " + Format.time(closes, listedUnder: day)
        }
        if let deadline = load.deliveryWindowEnd ?? load.deliveryDate {
            text += " · " + String(localized: "deliver by \(Format.time(deadline, listedUnder: day))")
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !load.reference.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(load.reference).font(.headline)
                    Spacer(minLength: 8)
                    if let rate = load.rate {
                        Text(Format.money(rate))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
            Label(load.pickup?.displayName ?? "No pickup set", systemImage: "arrow.up.circle")
                .accessibilityLabel(load.pickup.map { "Pick up at \($0.displayName)" } ?? "No pickup set")
            Label(load.dropoff?.displayName ?? "No drop-off set", systemImage: "arrow.down.circle")
                .accessibilityLabel(load.dropoff.map { "Drop off at \($0.displayName)" } ?? "No drop-off set")
            HStack(spacing: 6) {
                Text(timing)
                if let rate = load.rate, load.reference.isEmpty {
                    Text(Format.money(rate)).foregroundStyle(.green)
                }
                if load.isDelivered {
                    Label("Delivered", systemImage: "checkmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.green)
                    Text(load.isPaid ? "Paid" : "Unpaid")
                        .foregroundStyle(load.isPaid ? Color.secondary : Color.orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .opacity(load.isDelivered ? 0.5 : 1)
    }
}
