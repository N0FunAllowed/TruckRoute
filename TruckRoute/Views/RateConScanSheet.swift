import SwiftData
import SwiftUI

/// A load read off a rate confirmation, ready for the load form to check.
struct ScannedLoad: Identifiable {
    let id = UUID()
    var draft: LoadDraft
    /// What couldn't be read, in words for the form's note.
    var missing: [String]
    /// The rate confirmation itself, kept with the load once it's saved.
    var document: LoadDocument?

    /// Turns what was read into a load draft, matching each stop to an
    /// address already in the book where one has the same street address,
    /// and otherwise making a new one (saved only if the load is).
    @MainActor
    static func make(from confirmation: RateConfirmation, places: [Place], document: LoadDocument?, now: Date = .now) -> ScannedLoad {
        var draft = LoadDraft()
        var missing: [String] = []

        draft.reference = confirmation.broker ?? ""
        draft.loadNumber = confirmation.loadNumber ?? ""
        draft.rate = confirmation.rate
        draft.pickup = place(for: confirmation.pickup, among: places)
        draft.dropoff = place(for: confirmation.delivery, among: places)

        if let date = confirmation.pickup.date {
            draft.pickupDate = date
            if let end = confirmation.pickup.windowEnd, LoadDraft.endsAfter(end, date) { draft.pickupWindowEnd = end }
        } else {
            draft.pickupDate = LoadFormView.suggestedPickup(after: now)
            missing.append("the pickup time")
        }
        if let date = confirmation.delivery.date, date >= draft.pickupDate {
            if let end = confirmation.delivery.windowEnd, LoadDraft.endsAfter(end, date) {
                draft.deliveryWindowStart = date
                draft.deliveryWindowEnd = end
            } else {
                draft.deliveryDate = date
            }
        } else {
            missing.append("the delivery time")
        }

        if draft.pickup == nil { missing.insert("the pickup address", at: 0) }
        if draft.dropoff == nil { missing.insert("the delivery address", at: min(1, missing.count)) }
        if draft.rate == nil { missing.append("the rate") }
        if draft.reference.isEmpty { missing.append("the broker's name") }
        return ScannedLoad(draft: draft, missing: missing, document: document)
    }

    @MainActor
    private static func place(for stop: RateConfirmation.Stop, among places: [Place]) -> Place? {
        guard let address = stop.address else { return nil }
        let key = matchKey(address)
        if let existing = places.first(where: { matchKey($0.address) == key }) {
            return existing
        }
        return Place(name: stop.name ?? "", address: address)
    }

    /// The street number, street and ZIP, lowercased, so "1200 N Main St,
    /// Dallas, TX 75201" matches "1200 n main st, dallas, tx 75201, united states".
    static func matchKey(_ address: String) -> String {
        let parts = address.lowercased().components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let street = parts.first ?? ""
        let zip = address.range(of: "\\b\\d{5}\\b", options: .regularExpression).map { String(address[$0]) } ?? ""
        return (street + "|" + zip).filter { $0.isLetter || $0.isNumber || $0 == "|" }
    }
}

/// Takes a rate confirmation in, reads it, and hands back a load to check.
struct RateConScanSheet: View {
    let onScanned: (ScannedLoad) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query private var places: [Place]
    @State private var isReading = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    CaptureButtons(onCapture: read)
                        .disabled(isReading)
                } footer: {
                    Text("TruckRoute reads the broker, load number, rate, stops and times off the page, on this phone, and fills in a new load for you to check. The rate confirmation is kept with the load.")
                }
                if isReading {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Reading the rate confirmation…")
                        }
                    }
                }
            }
            .navigationTitle("Scan Rate Confirmation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .alert("Nothing to read", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("No text could be read off that. Try a sharper photo in good light, or the PDF if the broker emailed one.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func read(_ pages: CapturedPages) {
        isReading = true
        Task {
            let text: String
            switch pages {
            case .pdf(let data):
                let embedded = PDFPages.text(from: data)
                // A scanned PDF carries pictures of text, not text.
                text = embedded.trimmed.count > 40 ? embedded : await TextRecognizer.text(from: PDFPages.images(from: data, maxPages: 4))
            case .images(let images):
                text = await TextRecognizer.text(from: images)
            }
            isReading = false
            guard !text.trimmed.isEmpty else {
                failed = true
                return
            }
            let confirmation = RateConParser.parse(text)
            onScanned(ScannedLoad.make(from: confirmation, places: places, document: pages.document(kind: .rateConfirmation)))
            dismiss()
        }
    }
}
