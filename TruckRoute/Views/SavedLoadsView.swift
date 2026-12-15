import SwiftUI
import SwiftData

/// Loads run often enough to keep, ready to add on any day.
struct SavedLoadsView: View {
    /// Called after loads are added, so the app can show them.
    var onAdded: () -> Void = {}
    /// Shown as a sheet from the Loads tab, so it needs its own way out.
    var showsDoneButton = false

    @Environment(\.modelContext) private var context
    @Query private var saved: [SavedLoad]
    @AppStorage(Currency.storageKey) private var currencyCode = ""
    @State private var isAdding = false
    @State private var editing: SavedLoad?
    @State private var using: SavedLoad?
    @State private var pendingDeletion: SavedLoad?
    /// Set by the add sheet's "Change details first"; shown once it closes.
    @State private var reviewing: ReviewDraft?
    @State private var pendingReview: ReviewDraft?

    /// The ones used most recently first, then the newest.
    private var sorted: [SavedLoad] {
        saved.sorted { ($0.lastUsedAt ?? $0.createdAt) > ($1.lastUsedAt ?? $1.createdAt) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if saved.isEmpty {
                    ContentUnavailableView {
                        Label("No saved loads", systemImage: "star")
                    } description: {
                        Text("Keep the loads you run again and again — same places, times and pay — and add them to any day in a couple of taps. Add one here, or touch and hold a load on the Loads tab and choose Save for reuse.")
                    } actions: {
                        Button("Add a saved load") { isAdding = true }
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Saved")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add saved load", systemImage: "plus") { isAdding = true }
                }
                if showsDoneButton {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", action: onAdded)
                    }
                }
            }
            .sheet(isPresented: $isAdding) {
                SavedLoadFormView(saved: nil)
            }
            .sheet(item: $editing) { item in
                SavedLoadFormView(saved: item)
            }
            .sheet(item: $using, onDismiss: {
                reviewing = pendingReview
                pendingReview = nil
            }) { item in
                AddSavedLoadSheet(saved: item, onAdded: onAdded) { draft in
                    pendingReview = ReviewDraft(draft: draft)
                }
            }
            .sheet(item: $reviewing) { item in
                LoadFormView(load: nil, prefill: item.draft)
            }
            .confirmationDialog(
                pendingDeletion.map { "Delete \($0.displayName)?" } ?? "",
                isPresented: Binding(
                    get: { pendingDeletion != nil },
                    set: { if !$0 { pendingDeletion = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingDeletion
            ) { item in
                Button("Delete", role: .destructive) { context.delete(item) }
            } message: { _ in
                Text("Loads already added from it stay as they are.")
            }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(sorted) { item in
                    Button {
                        using = item
                    } label: {
                        SavedLoadRow(saved: item)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .leading) {
                        Button("Edit") { editing = item }.tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { pendingDeletion = item }
                    }
                    .contextMenu {
                        Button("Add to Loads", systemImage: "plus") { using = item }
                        Button("Edit", systemImage: "pencil") { editing = item }
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = item }
                    }
                }
            } footer: {
                Text("Tap one to add it to Loads. Swipe right, or touch and hold, to edit it.")
            }
        }
    }
}

/// A draft headed for the load form, made identifiable for `.sheet(item:)`.
private struct ReviewDraft: Identifiable {
    let id = UUID()
    let draft: LoadDraft
}

private struct SavedLoadRow: View {
    let saved: SavedLoad

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Without a name the places below already say it.
            if let title = saved.title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline)
                    Spacer(minLength: 8)
                    if let rate = saved.rate {
                        Text(Format.money(rate))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }
            }
            Label(saved.pickup?.displayName ?? "No pickup set", systemImage: "arrow.up.circle")
                .accessibilityLabel(saved.pickup.map { "Pick up at \($0.displayName)" } ?? "No pickup set")
            Label(saved.dropoff?.displayName ?? "No drop-off set", systemImage: "arrow.down.circle")
                .accessibilityLabel(saved.dropoff.map { "Drop off at \($0.displayName)" } ?? "No drop-off set")
            HStack(spacing: 6) {
                Text(saved.scheduleSummary)
                if let rate = saved.rate, saved.title == nil {
                    Text(Format.money(rate)).foregroundStyle(.green)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }
}

/// Pick the days a saved load runs on; one load is added for each.
private struct AddSavedLoadSheet: View {
    let saved: SavedLoad
    let onAdded: () -> Void
    /// Hands back the load for one day to open in the full form instead.
    let onReview: (LoadDraft) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    @Query private var loads: [Load]
    @State private var days: Set<DateComponents> = []

    private var chosenDays: [Date] {
        days.compactMap { calendar.date(from: $0) }
            .map { calendar.startOfDay(for: $0) }
            .sorted()
    }

    private var drafts: [LoadDraft] {
        chosenDays.map { saved.draft(on: $0, calendar: calendar) }
    }

    /// Days that already have this run on them, so it isn't added twice by accident.
    private var alreadyThere: [Date] {
        drafts.filter { draft in
            loads.contains {
                draft.pickup?.isSame(as: $0.pickup) == true && draft.dropoff?.isSame(as: $0.dropoff) == true
                    && abs($0.pickupDate.timeIntervalSince(draft.pickupDate)) < 60
            }
        }
        .map(\.pickupDate)
    }

    private var problem: String? {
        if saved.pickup == nil || saved.dropoff == nil {
            return "Pick a pickup and drop-off for this saved load first (swipe right on it to edit)."
        }
        return drafts.first?.scheduleError
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SavedLoadRow(saved: saved)
                }

                Section {
                    MultiDatePicker("Days", selection: $days, in: calendar.startOfDay(for: .now)...)
                } header: {
                    Text("Pickup days")
                } footer: {
                    Text(footer)
                }

                if let problem {
                    Section {
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                if drafts.count == 1, problem == nil, let draft = drafts.first {
                    Section {
                        Button("Change details first") {
                            onReview(draft)
                            dismiss()
                        }
                    } footer: {
                        Text("Opens it as a new load, to change the rate or times before it's added.")
                    }
                }
            }
            .navigationTitle("Add \(saved.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(drafts.count > 1 ? "Add \(drafts.count)" : "Add", action: add)
                        .disabled(drafts.isEmpty || problem != nil)
                }
            }
            .onAppear {
                guard days.isEmpty else { return }
                let first = saved.nextPickupDay(calendar: calendar)
                days = [calendar.dateComponents([.calendar, .era, .year, .month, .day], from: first)]
            }
        }
    }

    private var footer: String {
        let repeated = alreadyThere
        if repeated.isEmpty {
            return "One load is added for each day picked."
        }
        let list = repeated.map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
            .joined(separator: ", ")
        return "You already have this load on \(list). Adding it again makes a second one."
    }

    private func add() {
        guard problem == nil else { return }
        for draft in drafts {
            context.insert(Load(draft))
        }
        saved.lastUsedAt = .now
        dismiss()
        onAdded()
    }
}
