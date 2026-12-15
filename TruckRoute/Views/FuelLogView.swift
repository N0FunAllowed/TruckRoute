import SwiftData
import SwiftUI

/// Every fill-up, newest first, a quarter to a section: what the fuel tax
/// return credits back state by state.
struct FuelLogView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \FuelPurchase.date, order: .reverse) private var purchases: [FuelPurchase]
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @State private var editing: FuelPurchase?
    @State private var isAdding = false
    @State private var deleting: FuelPurchase?

    private var quarters: [(quarter: Quarter, purchases: [FuelPurchase])] {
        Dictionary(grouping: purchases) { Quarter(containing: $0.date) }
            .sorted { $0.key > $1.key }
            .map { ($0.key, $0.value) }
    }

    var body: some View {
        List {
            ForEach(quarters, id: \.quarter) { group in
                Section {
                    ForEach(group.purchases) { purchase in
                        Button { editing = purchase } label: {
                            FuelRow(purchase: purchase, unit: unit)
                        }
                        .foregroundStyle(.primary)
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { deleting = purchase }
                        }
                    }
                } header: {
                    Text(header(group.quarter, group.purchases))
                }
            }
        }
        .overlay {
            if purchases.isEmpty {
                ContentUnavailableView {
                    Label("No fuel logged", systemImage: "fuelpump")
                } description: {
                    Text("Add each fill-up, or scan the receipt. The fuel tax report uses them to work out your average and credit the tax paid at the pump in each state.")
                } actions: {
                    Button("Add fuel") { isAdding = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Fuel log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add fuel", systemImage: "plus") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding) { FuelFormView(purchase: nil) }
        .sheet(item: $editing) { FuelFormView(purchase: $0) }
        .confirmationDialog("Delete this fill-up?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { purchase in
            Button("Delete Fill-Up", role: .destructive) { context.delete(purchase) }
        } message: { _ in
            Text("Its receipt goes with it.")
        }
    }

    private func header(_ quarter: Quarter, _ purchases: [FuelPurchase]) -> String {
        let litres = purchases.reduce(0) { $0 + $1.litres }
        let cost = purchases.compactMap(\.totalCost).reduce(0, +)
        return [quarter.title, Format.fuel(litres, in: unit, decimals: 0), cost > 0 ? Format.money(cost) : nil]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

private struct FuelRow: View {
    let purchase: FuelPurchase
    let unit: DistanceUnit

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(purchase.station.trimmed.isEmpty ? "Fuel" : purchase.station)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Group {
                    if purchase.jurisdiction.isEmpty {
                        Text("\(purchase.date.formatted(.dateTime.month(.abbreviated).day())) · No state set")
                            .foregroundStyle(.orange)
                    } else {
                        Text("\(purchase.date.formatted(.dateTime.month(.abbreviated).day())) · \(Jurisdiction.name(purchase.jurisdiction))")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.fuel(purchase.litres, in: unit))
                    .font(.subheadline.monospacedDigit())
                if let cost = purchase.totalCost {
                    Text([Format.exactMoney(cost), purchase.price(per: unit).map { Format.fuelPrice($0, in: unit) }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Adding or changing a fill-up, by hand or from a photo of the receipt.
struct FuelFormView: View {
    let purchase: FuelPurchase?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @State private var draft = Draft()
    @State private var original = Draft()
    @State private var hasLoaded = false
    @State private var isReading = false
    @State private var readNote: String?
    @State private var isConfirmingDelete = false

    struct Draft: Equatable {
        var date = Date.now
        var volumeText = ""
        var totalText = ""
        var jurisdiction = ""
        var station = ""
        var notes = ""
        var receiptData: Data?
        var receiptIsPDF = false
    }

    private var volume: Double? { MoneyInput.parse(draft.volumeText).flatMap { $0 > 0 ? $0 : nil } }
    private var total: Double? { MoneyInput.parse(draft.totalText) }

    private static let jurisdictions = Jurisdiction.names.sorted { $0.value < $1.value }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let data = draft.receiptData, let image = receiptImage(data) {
                        HStack(spacing: 12) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 72)
                                .clipShape(.rect(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Receipt").font(.subheadline.weight(.semibold))
                                Button("Remove", role: .destructive) {
                                    draft.receiptData = nil
                                    draft.receiptIsPDF = false
                                }
                                .font(.subheadline)
                            }
                        }
                    }
                    CaptureButtons(onCapture: read)
                        .disabled(isReading)
                    if isReading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading the receipt…")
                        }
                    }
                } header: {
                    Text("Receipt")
                } footer: {
                    if let readNote {
                        Text(readNote).foregroundStyle(.orange)
                    } else {
                        Text("Reads the \(FuelVolume.name(unit).lowercased()), total and state off the receipt, on this phone, and keeps it with the fill-up.")
                    }
                }

                Section {
                    DatePicker("Date", selection: $draft.date)
                    Picker("State or province", selection: $draft.jurisdiction) {
                        Text("Choose").tag("")
                        ForEach(Self.jurisdictions, id: \.key) { code, name in
                            Text("\(name) (\(code))").tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    TextField("Station, like Pilot 123 Joliet", text: $draft.station)
                        .textInputAutocapitalization(.words)
                } footer: {
                    Text("Where it was bought: the tax paid at the pump is credited to that state.")
                }

                Section {
                    LabeledContent(FuelVolume.name(unit)) {
                        TextField("0.000", text: $draft.volumeText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Total") {
                        MoneyField(placeholder: "0.00", text: $draft.totalText)
                    }
                    if let volume, let total, volume > 0 {
                        LabeledContent("Price", value: Format.fuelPrice(total / volume, in: unit))
                    }
                } footer: {
                    Text("Diesel for the truck only. DEF and reefer fuel aren't road fuel for the tax return.")
                }

                Section("Notes") {
                    TextField("Notes", text: $draft.notes, axis: .vertical)
                }

                if purchase != nil {
                    Section {
                        Button("Delete Fill-Up", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
            .navigationTitle(purchase == nil ? "Add Fuel" : "Fill-Up")
            .navigationBarTitleDisplayMode(.inline)
            .cancelButton(hasChanges: draft != original)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(volume == nil || isReading)
                }
            }
            .confirmationDialog("Delete this fill-up?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Fill-Up", role: .destructive) {
                    if let purchase { context.delete(purchase) }
                    dismiss()
                }
            }
            .onAppear(perform: load)
            .keyboardDoneButton()
        }
    }

    /// Pumps measure to the thousandth of a gallon; the field keeps all
    /// three places. No grouping, so it reads back the same.
    static func volumeText(_ amount: Double, locale: Locale = .current) -> String {
        amount.formatted(.number.grouping(.never).precision(.fractionLength(0...3)).locale(locale))
    }

    private func receiptImage(_ data: Data) -> UIImage? {
        draft.receiptIsPDF ? PDFPages.images(from: data, maxPages: 1).first : UIImage(data: data)
    }

    private func load() {
        guard !hasLoaded else { return }
        hasLoaded = true
        guard let purchase else { return }
        var loaded = Draft()
        loaded.date = purchase.date
        loaded.volumeText = Self.volumeText(FuelVolume.amount(purchase.litres, in: unit))
        loaded.totalText = purchase.totalCost.map { MoneyInput.text(for: $0) } ?? ""
        loaded.jurisdiction = purchase.jurisdiction
        loaded.station = purchase.station
        loaded.notes = purchase.notes
        loaded.receiptData = purchase.receiptData
        loaded.receiptIsPDF = purchase.receiptIsPDF
        draft = loaded
        original = loaded
    }

    private func read(_ pages: CapturedPages) {
        if let file = pages.file {
            draft.receiptData = file.data
            draft.receiptIsPDF = file.isPDF
        }
        isReading = true
        readNote = nil
        Task {
            let text = await pages.text()
            isReading = false
            let receipt = FuelReceiptParser.parse(text)
            if let litres = receipt.litres {
                let amount = FuelVolume.amount(litres, in: unit)
                draft.volumeText = Self.volumeText(amount)
            }
            if let total = receipt.total { draft.totalText = MoneyInput.text(for: total) }
            if let code = receipt.jurisdiction { draft.jurisdiction = code }
            if let station = receipt.station, draft.station.trimmed.isEmpty { draft.station = station }
            if let date = receipt.date, abs(date.timeIntervalSinceNow) < 400 * 86_400 { draft.date = date }

            var missing: [String] = []
            if receipt.litres == nil { missing.append("the \(FuelVolume.name(unit).lowercased())") }
            if receipt.total == nil { missing.append("the total") }
            if receipt.jurisdiction == nil { missing.append("the state") }
            if text.trimmed.isEmpty {
                readNote = "No text could be read off that. Try a sharper photo in good light, or fill it in by hand."
            } else if !missing.isEmpty {
                readNote = "Couldn't find \(ListFormatter.localizedString(byJoining: missing)) on the receipt. Fill \(missing.count == 1 ? "it" : "them") in below."
            }
        }
    }

    private func save() {
        guard let volume else { return }
        let target = purchase ?? FuelPurchase()
        target.date = draft.date
        target.litres = FuelVolume.litres(volume, in: unit)
        target.totalCost = total
        target.jurisdiction = draft.jurisdiction
        target.station = draft.station.trimmed
        target.notes = draft.notes.trimmed
        target.receiptData = draft.receiptData
        target.receiptIsPDF = draft.receiptIsPDF
        if purchase == nil { context.insert(target) }
        dismiss()
    }
}
