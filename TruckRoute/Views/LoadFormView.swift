import SwiftUI
import SwiftData

struct LoadFormView: View {
    /// Nil when adding a new load.
    let load: Load?
    /// What a new load starts out as, when it comes from a saved one.
    var prefill: LoadDraft? = nil
    /// Set when the load was read off a scanned rate confirmation: what
    /// couldn't be read, and the scan to keep with the load.
    var scan: ScannedLoad? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var reference = ""
    @State private var loadNumber = ""
    @State private var brokerPhone = ""
    @State private var brokerEmail = ""
    @State private var pickup: Place?
    @State private var dropoff: Place?
    @State private var pickupDate = Date.now
    @State private var hasPickupWindowEnd = false
    @State private var pickupWindowEnd = Date.now

    @State private var hasDeliveryDate = false
    @State private var deliveryDate = Date.now
    @State private var hasDeliveryWindow = false
    @State private var deliveryWindowStart = Date.now
    @State private var deliveryWindowEnd = Date.now

    @State private var serviceDurationMinutes = Load.defaultServiceDurationMinutes
    @State private var notes = ""
    @State private var rateText = ""
    @State private var extraCostText = ""

    /// `onAppear` fires again every time the place picker pops back to this
    /// form. Reloading the stored load then would throw away the place just
    /// picked, along with every other unsaved edit, so it only happens once.
    @State private var hasLoadedExisting = false

    @State private var isConfirmingDelete = false
    @State private var savedForReuse = false
    /// The form as it opened, to tell whether Cancel would lose anything.
    @State private var original: LoadDraft?
    /// What was typed, alongside the parsed draft: "12OO" in the rate parses
    /// to nothing, the same as blank, and would otherwise count as no change.
    @State private var originalText: [String]?

    private var typedText: [String] { [reference, loadNumber, rateText, extraCostText] }

    private var hasChanges: Bool {
        guard let original, let originalText else { return false }
        return original != draft || originalText != typedText
    }

    private var canSave: Bool {
        pickup != nil && dropoff != nil && scheduleError == nil && rateError == nil && extraCostError == nil
    }

    /// Something was typed in the rate field but it isn't a number. Saving
    /// used to quietly store no rate at all.
    private var rateError: String? {
        guard !rateText.trimmed.isEmpty, MoneyInput.parse(rateText) == nil else { return nil }
        return "Rate isn't a number."
    }

    private var extraCostError: String? {
        guard !extraCostText.trimmed.isEmpty, MoneyInput.parse(extraCostText) == nil else { return nil }
        return "Extra costs isn't a number."
    }

    private var scheduleError: String? { draft.scheduleError }

    /// The form as it stands, as a value: what Save writes and what
    /// "Save for reuse" keeps.
    private var draft: LoadDraft {
        LoadDraft(
            reference: reference.trimmed,
            pickup: pickup,
            dropoff: dropoff,
            pickupDate: pickupDate,
            pickupWindowEnd: hasPickupWindowEnd ? pickupWindowEnd : nil,
            deliveryDate: hasDeliveryDate ? deliveryDate : nil,
            deliveryWindowStart: hasDeliveryWindow ? deliveryWindowStart : nil,
            deliveryWindowEnd: hasDeliveryWindow ? deliveryWindowEnd : nil,
            serviceDurationMinutes: serviceDurationMinutes,
            notes: notes,
            rate: MoneyInput.parse(rateText),
            extraCost: MoneyInput.parse(extraCostText),
            loadNumber: loadNumber.trimmed,
            brokerPhone: brokerPhone.trimmed,
            brokerEmail: brokerEmail.trimmed
        )
    }

    /// The load as typed so far, for checking it against its day before it's
    /// saved. A plain value rather than a `Load`, so nothing is inserted.
    private var candidate: PlanLoad? {
        guard pickup != nil, dropoff != nil, scheduleError == nil else { return nil }
        return PlanLoad(
            displayName: reference.trimmed.isEmpty ? "This load" : reference.trimmed,
            pickup: pickup,
            dropoff: dropoff,
            pickupDate: pickupDate,
            pickupWindowEnd: hasPickupWindowEnd ? pickupWindowEnd : nil,
            deliveryDate: hasDeliveryDate ? deliveryDate : nil,
            deliveryWindowStart: hasDeliveryWindow ? deliveryWindowStart : nil,
            deliveryWindowEnd: hasDeliveryWindow ? deliveryWindowEnd : nil,
            serviceDurationMinutes: serviceDurationMinutes,
            rate: MoneyInput.parse(rateText),
            extraCost: MoneyInput.parse(extraCostText)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if let scan {
                    Section {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Filled in from your rate confirmation")
                                    .font(.subheadline.weight(.semibold))
                                Text(scan.missing.isEmpty
                                     ? "Check every field against the paperwork before saving."
                                     : "Couldn't read \(ListFormatter.localizedString(byJoining: scan.missing)). Fill those in, and check the rest against the paperwork.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "doc.text.viewfinder")
                                .foregroundStyle(.tint)
                        }
                    }
                }

                Section {
                    TextField("Customer or reference", text: $reference)
                        .textInputAutocapitalization(.words)
                    TextField("Load number", text: $loadNumber)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    TextField("Broker phone", text: $brokerPhone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    TextField("Broker email", text: $brokerEmail)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } footer: {
                    Text("History adds up pay by customer, using this. The load number goes on the invoice. The phone and email are for sending updates from Today and the invoice when it's delivered.")
                }

                Section("Route") {
                    NavigationLink {
                        PlacePicker(title: "Pick Up At", selection: $pickup)
                    } label: {
                        PlaceRowLabel(role: "Pick up at", place: pickup)
                    }
                    NavigationLink {
                        PlacePicker(title: "Drop Off At", selection: $dropoff)
                    } label: {
                        PlaceRowLabel(role: "Drop off at", place: dropoff)
                    }
                }

                if let pickup, pickup.isSame(as: dropoff) {
                    Section {
                        Label("Pickup and drop-off are the same address.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    DatePicker("Pickup opens", selection: $pickupDate)
                    Toggle("Pickup window closes", isOn: $hasPickupWindowEnd.animation())
                    if hasPickupWindowEnd {
                        DatePicker("Closes", selection: $pickupWindowEnd)
                    }
                } header: {
                    Text("Pickup")
                } footer: {
                    Text("Arriving before the window opens just means waiting for it.")
                }

                Section {
                    Toggle("Delivery window", isOn: $hasDeliveryWindow.animation())
                    if hasDeliveryWindow {
                        DatePicker("Opens", selection: $deliveryWindowStart)
                        DatePicker("Closes", selection: $deliveryWindowEnd)
                    }
                    Toggle("Delivery deadline", isOn: $hasDeliveryDate.animation())
                    if hasDeliveryDate {
                        DatePicker("Deliver by", selection: $deliveryDate)
                    }
                } header: {
                    Text("Delivery")
                } footer: {
                    Text(hasDeliveryWindow
                        ? "The window is when the drop-off will actually accept the load; the deadline below is the hard cutoff."
                        : "A deadline alone is enough for most loads — add a window only if the drop-off also has fixed hours.")
                }

                if let scheduleError {
                    Section {
                        Label(scheduleError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                // Its own section: it's the loading at the pickup and the
                // unloading at the drop-off, and under Pickup it read as the
                // pickup's alone.
                Section {
                    Stepper(
                        "Time at each stop: \(serviceDurationMinutes) min",
                        value: $serviceDurationMinutes,
                        in: 0...480,
                        step: 15
                    )
                } footer: {
                    Text("How long loading takes at the pickup, and unloading at the drop-off.")
                }

                Section {
                    LabeledContent("Rate") {
                        MoneyField(placeholder: "Not set", text: $rateText)
                    }
                    if let rateError {
                        Label(rateError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    LabeledContent("Extra costs") {
                        MoneyField(placeholder: "None", text: $extraCostText)
                    }
                    if let extraCostError {
                        Label(extraCostError, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Pay")
                } footer: {
                    Text("What the load pays, and anything it costs on top of your running costs, like tolls or a lumper fee. The route works out your rate and profit across loaded and empty miles.")
                }

                LoadCheckSection(candidate: candidate, editing: load)

                Section("Notes") {
                    TextField("Contact, dock number, anything else", text: $notes, axis: .vertical)
                        .lineLimit(3...)
                }

                if let load {
                    LoadDocumentsSection(load: load)
                }

                // A load started from a saved one is already saved.
                if prefill == nil || scan != nil {
                    Section {
                        Button(savedForReuse ? "Saved for reuse" : "Save for reuse", systemImage: savedForReuse ? "checkmark" : "star") {
                            saveForReuse()
                        }
                        .disabled(!canSave || savedForReuse)
                    } footer: {
                        Text(savedForReuse
                            ? "It's in your saved loads, under + on the Loads tab."
                            : "Keeps this load's places, times of day and pay with your saved loads, so a run you do often is a couple of taps next time.")
                    }
                }

                if load != nil {
                    Section {
                        Button("Delete load", role: .destructive) {
                            isConfirmingDelete = true
                        }
                    }
                }
            }
            .navigationTitle(load == nil ? "New Load" : "Edit Load")
            .keyboardDoneButton()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .cancelButton(hasChanges: hasChanges)
            .onAppear(perform: loadExisting)
            // Deleting from the list asks first; deleting from here used to
            // not, even though it's the same irreversible thing.
            .confirmationDialog(
                load.map { "Delete \($0.displayName)?" } ?? "",
                isPresented: $isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    if let load {
                        context.delete(load)
                    }
                    dismiss()
                }
            }
            // Turning a window or deadline on used to seed it with "now",
            // which on any load more than a moment out is before the pickup —
            // so the form opened straight onto a validation error the user
            // had to clear by hand. Seed from the pickup instead, and only
            // when what's there doesn't already make sense.
            .onChange(of: hasPickupWindowEnd) { seedPickupWindow() }
            .onChange(of: hasDeliveryWindow) { seedDeliveryWindow() }
            .onChange(of: hasDeliveryDate) { seedDeliveryDeadline() }
        }
    }

    /// Where a new load's pickup starts out: the next whole hour in the
    /// working day, 08:00 when it's earlier than that, or 08:00 tomorrow once
    /// it's evening. "Now", to the minute, is almost never a
    /// pickup time, and it meant every new load started with an odd time to
    /// fix by hand.
    static func suggestedPickup(after now: Date = .now, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: now)
        if hour < 7 {
            return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: now) ?? now
        }
        if hour >= 18 {
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? now
        }
        let topOfHour = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        return calendar.date(byAdding: .hour, value: 1, to: topOfHour) ?? now
    }

    static func endsAfter(_ end: Date, _ start: Date) -> Bool {
        LoadDraft.endsAfter(end, start)
    }

    private func seedPickupWindow() {
        guard hasPickupWindowEnd, !Self.endsAfter(pickupWindowEnd, pickupDate) else { return }
        pickupWindowEnd = pickupDate.addingTimeInterval(2 * 3600)
    }

    private func seedDeliveryWindow() {
        guard hasDeliveryWindow else { return }
        if deliveryWindowStart < pickupDate {
            deliveryWindowStart = pickupDate.addingTimeInterval(4 * 3600)
        }
        if !Self.endsAfter(deliveryWindowEnd, deliveryWindowStart) {
            deliveryWindowEnd = deliveryWindowStart.addingTimeInterval(4 * 3600)
        }
        // Adding a window can push past a deadline that was fine without one.
        seedDeliveryDeadline()
    }

    private func seedDeliveryDeadline() {
        guard hasDeliveryDate else { return }
        // A window, where there is one, is the tighter constraint: the deadline
        // is the hard cutoff, so it can't land before the window closes.
        let floor = hasDeliveryWindow ? deliveryWindowEnd : pickupDate
        guard deliveryDate < floor else { return }
        deliveryDate = floor.addingTimeInterval(8 * 3600)
    }

    private func loadExisting() {
        defer {
            if original == nil {
                original = draft
                originalText = typedText
            }
        }
        guard !hasLoadedExisting else { return }
        hasLoadedExisting = true
        guard let existing = load?.draft ?? prefill else {
            pickupDate = Self.suggestedPickup()
            return
        }
        reference = existing.reference
        loadNumber = existing.loadNumber
        brokerPhone = existing.brokerPhone
        brokerEmail = existing.brokerEmail
        pickup = existing.pickup
        dropoff = existing.dropoff
        pickupDate = existing.pickupDate
        notes = existing.notes
        serviceDurationMinutes = existing.serviceDurationMinutes
        if let rate = existing.rate {
            rateText = MoneyInput.text(for: rate)
        }
        if let extra = existing.extraCost {
            extraCostText = MoneyInput.text(for: extra)
        }
        if let windowEnd = existing.pickupWindowEnd {
            hasPickupWindowEnd = true
            pickupWindowEnd = windowEnd
        }
        if let delivery = existing.deliveryDate {
            hasDeliveryDate = true
            deliveryDate = delivery
        }
        if let start = existing.deliveryWindowStart, let end = existing.deliveryWindowEnd {
            hasDeliveryWindow = true
            deliveryWindowStart = start
            deliveryWindowEnd = end
        }
    }

    private func saveForReuse() {
        guard canSave else { return }
        let saved = SavedLoad()
        saved.capture(draft)
        context.insert(saved)
        savedForReuse = true
    }

    private func save() {
        guard canSave else { return }

        let target = load ?? {
            let new = Load()
            context.insert(new)
            return new
        }()

        // Addresses read off a scan are new until the load is saved, so
        // cancelling doesn't leave them in the address book.
        for place in [pickup, dropoff].compactMap({ $0 }) where place.modelContext == nil {
            context.insert(place)
        }
        target.apply(draft)
        if load == nil, let document = scan?.document {
            context.insert(document)
            document.load = target
        }

        dismiss()
    }
}

extension String {
    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
