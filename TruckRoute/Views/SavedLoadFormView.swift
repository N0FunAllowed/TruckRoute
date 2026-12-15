import SwiftUI
import SwiftData

/// Adds or edits a saved load: a load's places, times of day and pay, with no date.
struct SavedLoadFormView: View {
    /// Nil when adding a new one.
    let saved: SavedLoad?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar

    @State private var name = ""
    @State private var reference = ""
    @State private var pickup: Place?
    @State private var dropoff: Place?
    @State private var pickupMinute = 8 * 60
    @State private var hasPickupWindowEnd = false
    @State private var pickupWindowEndMinute = 10 * 60
    @State private var hasDeliveryWindow = false
    @State private var deliveryWindowStartMinute = 12 * 60
    @State private var deliveryWindowEndMinute = 16 * 60
    @State private var hasDeadline = false
    @State private var deadlineMinute = 17 * 60
    @State private var serviceDurationMinutes = Load.defaultServiceDurationMinutes
    @State private var notes = ""
    @State private var rateText = ""
    @State private var extraCostText = ""
    /// See `LoadFormView.hasLoadedExisting`: the place picker pops back here.
    @State private var hasLoadedExisting = false
    /// The form as it opened, to tell whether Cancel would lose anything.
    @State private var original: [AnyHashable]?

    private var snapshot: [AnyHashable] {
        [name, reference, pickup?.persistentModelID, dropoff?.persistentModelID,
         pickupMinute, hasPickupWindowEnd, pickupWindowEndMinute,
         hasDeliveryWindow, deliveryWindowStartMinute, deliveryWindowEndMinute,
         hasDeadline, deadlineMinute, serviceDurationMinutes, notes, rateText, extraCostText]
    }

    private var hasChanges: Bool {
        original.map { $0 != snapshot } ?? false
    }

    private var rateError: String? {
        guard !rateText.trimmed.isEmpty, MoneyInput.parse(rateText) == nil else { return nil }
        return "Rate isn't a number."
    }

    private var extraCostError: String? {
        guard !extraCostText.trimmed.isEmpty, MoneyInput.parse(extraCostText) == nil else { return nil }
        return "Extra costs isn't a number."
    }

    /// The same checks as a dated load, run on the times as they'd fall on any day.
    private var scheduleError: String? {
        let day = calendar.startOfDay(for: .now)
        let date = { (minute: Int) in SavedLoad.date(minute, after: day, calendar: calendar) }
        let draft = LoadDraft(
            pickupDate: date(pickupMinute),
            pickupWindowEnd: hasPickupWindowEnd ? date(pickupWindowEndMinute) : nil,
            deliveryDate: hasDeadline ? date(deadlineMinute) : nil,
            deliveryWindowStart: hasDeliveryWindow ? date(deliveryWindowStartMinute) : nil,
            deliveryWindowEnd: hasDeliveryWindow ? date(deliveryWindowEndMinute) : nil
        )
        return draft.scheduleError
    }

    private var canSave: Bool {
        pickup != nil && dropoff != nil && scheduleError == nil && rateError == nil && extraCostError == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like \"Tuesday dairy run\"", text: $name)
                        .textInputAutocapitalization(.sentences)
                    TextField("Customer or reference", text: $reference)
                        .textInputAutocapitalization(.words)
                } footer: {
                    Text("Leave the name blank to go by the customer or the places.")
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

                Section("Pickup") {
                    DayTimeField(title: "Pickup opens", minute: $pickupMinute, allowsLaterDays: false)
                    Toggle("Pickup window closes", isOn: $hasPickupWindowEnd.animation())
                    if hasPickupWindowEnd {
                        DayTimeField(title: "Closes", minute: $pickupWindowEndMinute)
                    }
                }

                Section {
                    Toggle("Delivery window", isOn: $hasDeliveryWindow.animation())
                    if hasDeliveryWindow {
                        DayTimeField(title: "Opens", minute: $deliveryWindowStartMinute)
                        DayTimeField(title: "Closes", minute: $deliveryWindowEndMinute)
                    }
                    Toggle("Delivery deadline", isOn: $hasDeadline.animation())
                    if hasDeadline {
                        DayTimeField(title: "Deliver by", minute: $deadlineMinute)
                    }
                } header: {
                    Text("Delivery")
                } footer: {
                    Text("Days count from the pickup day, so a delivery the morning after pickup is \"Next day\".")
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
                    Text("Extra costs are anything the load costs on top of your running costs, like tolls or a lumper fee.")
                }

                Section("Notes") {
                    TextField("Contact, dock instructions, anything else", text: $notes, axis: .vertical)
                        .lineLimit(3...)
                }
            }
            .navigationTitle(saved == nil ? "New Saved Load" : "Edit Saved Load")
            .navigationBarTitleDisplayMode(.inline)
            .keyboardDoneButton()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .cancelButton(hasChanges: hasChanges)
            .onAppear(perform: loadExisting)
            .onChange(of: hasPickupWindowEnd) {
                if hasPickupWindowEnd, pickupWindowEndMinute <= pickupMinute {
                    pickupWindowEndMinute = pickupMinute + 120
                }
            }
            .onChange(of: hasDeliveryWindow) {
                guard hasDeliveryWindow else { return }
                if deliveryWindowStartMinute < pickupMinute {
                    deliveryWindowStartMinute = pickupMinute + 240
                }
                if deliveryWindowEndMinute <= deliveryWindowStartMinute {
                    deliveryWindowEndMinute = deliveryWindowStartMinute + 240
                }
            }
            .onChange(of: hasDeadline) {
                let floor = hasDeliveryWindow ? deliveryWindowEndMinute : pickupMinute
                if hasDeadline, deadlineMinute < floor {
                    deadlineMinute = floor + 480
                }
            }
        }
    }

    private func loadExisting() {
        defer { if original == nil { original = snapshot } }
        guard let saved, !hasLoadedExisting else { return }
        hasLoadedExisting = true
        name = saved.name
        reference = saved.reference
        pickup = saved.pickup
        dropoff = saved.dropoff
        pickupMinute = saved.pickupMinute
        if let end = saved.pickupWindowEndMinute {
            hasPickupWindowEnd = true
            pickupWindowEndMinute = end
        }
        if let start = saved.deliveryWindowStartMinute, let end = saved.deliveryWindowEndMinute {
            hasDeliveryWindow = true
            deliveryWindowStartMinute = start
            deliveryWindowEndMinute = end
        }
        if let deadline = saved.deliveryDeadlineMinute {
            hasDeadline = true
            deadlineMinute = deadline
        }
        serviceDurationMinutes = saved.serviceDurationMinutes
        notes = saved.notes
        if let rate = saved.rate { rateText = MoneyInput.text(for: rate) }
        if let extra = saved.extraCost { extraCostText = MoneyInput.text(for: extra) }
    }

    private func save() {
        guard canSave else { return }
        let target = saved ?? {
            let new = SavedLoad()
            context.insert(new)
            return new
        }()
        target.name = name.trimmed
        target.reference = reference.trimmed
        target.pickup = pickup
        target.dropoff = dropoff
        target.pickupMinute = pickupMinute
        target.pickupWindowEndMinute = hasPickupWindowEnd ? pickupWindowEndMinute : nil
        target.deliveryWindowStartMinute = hasDeliveryWindow ? deliveryWindowStartMinute : nil
        target.deliveryWindowEndMinute = hasDeliveryWindow ? deliveryWindowEndMinute : nil
        target.deliveryDeadlineMinute = hasDeadline ? deadlineMinute : nil
        target.serviceDurationMinutes = serviceDurationMinutes
        target.notes = notes
        target.rate = MoneyInput.parse(rateText)
        target.extraCost = MoneyInput.parse(extraCostText)
        dismiss()
    }
}

/// A time of day plus which day it falls on, counted from the pickup day.
/// Bound to wall-clock minutes after midnight of that day.
private struct DayTimeField: View {
    let title: String
    @Binding var minute: Int
    var allowsLaterDays = true

    @Environment(\.calendar) private var calendar

    private var day: Int { max(0, minute / 1440) }
    private var reference: Date { calendar.startOfDay(for: .now) }

    private var time: Binding<Date> {
        Binding {
            SavedLoad.date(minute % 1440, after: reference, calendar: calendar)
        } set: { date in
            let parts = calendar.dateComponents([.hour, .minute], from: date)
            minute = day * 1440 + (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }

    private var dayChoice: Binding<Int> {
        Binding { day } set: { minute = $0 * 1440 + minute % 1440 }
    }

    var body: some View {
        DatePicker(title, selection: time, displayedComponents: .hourAndMinute)
        if allowsLaterDays {
            Picker("Day", selection: dayChoice) {
                Text("Same day").tag(0)
                Text("Next day").tag(1)
                ForEach(2..<7) { Text("\($0) days later").tag($0) }
            }
        }
    }
}
