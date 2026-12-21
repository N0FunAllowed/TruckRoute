import PDFKit
import SwiftData
import SwiftUI

/// Makes and sends the invoice for one delivered load.
struct InvoiceSheet: View {
    let load: Load
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage(DistanceUnit.storageKey) private var unit = DistanceUnit.miles
    @AppStorage(BusinessInfo.Key.name) private var businessName = ""
    @AppStorage(DetentionPolicy.rateKey) private var detentionRate = 0.0
    @State private var includeDetention = true
    @State private var includeExtraCosts = false
    @State private var attachPOD = true
    @State private var attachRateCon = false
    @State private var sharing: URL?
    @State private var previewing: URL?
    @State private var emailing: MailDraft?

    private var policy: DetentionPolicy { DetentionPolicy.current() }
    private var pods: [LoadDocument] { load.sortedDocuments.filter { $0.kind == .proofOfDelivery } }
    private var rateCons: [LoadDocument] { load.sortedDocuments.filter { $0.kind == .rateConfirmation } }
    private var detention: TimeInterval { load.detention(policy) }

    private func invoice(number: String) -> Invoice {
        var attachments: [UIImage] = []
        if attachPOD { attachments += pods.flatMap(\.images) }
        if attachRateCon { attachments += rateCons.flatMap(\.images) }
        return Invoice(
            load: load,
            number: number,
            business: BusinessInfo.current(),
            policy: policy,
            includeDetention: includeDetention,
            includeExtraCosts: includeExtraCosts,
            unit: unit,
            attachments: attachments
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if businessName.trimmed.isEmpty {
                        NavigationLink {
                            BusinessInfoForm()
                        } label: {
                            Label("Add your business name and address", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    } else {
                        NavigationLink {
                            BusinessInfoForm()
                        } label: {
                            LabeledContent("From", value: businessName)
                        }
                    }
                    LabeledContent("Bill to", value: load.reference.trimmed.isEmpty ? "No customer on the load" : load.reference)
                    if let number = load.invoiceNumber {
                        LabeledContent("Invoice", value: "No. \(number)")
                    }
                } footer: {
                    Text("Bill to is the load's customer. Change it on the load.")
                }

                Section("Charges") {
                    LabeledContent("Line haul", value: load.rate.map { Format.exactMoney($0) } ?? "No rate on the load")
                    if detention > 0 {
                        if let charge = policy.charge(for: detention) {
                            Toggle(isOn: $includeDetention) {
                                LabeledContent("Detention \(Format.duration(detention))", value: Format.exactMoney(charge))
                            }
                        } else {
                            Label("Detention \(Format.duration(detention)) — set a rate per hour in Settings to bill it.", systemImage: "timer")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let extra = load.extraCost, extra > 0 {
                        Toggle(isOn: $includeExtraCosts) {
                            LabeledContent("Bill back extra costs", value: Format.exactMoney(extra))
                        }
                    }
                    LabeledContent("Total") {
                        Text(Format.exactMoney(invoice(number: "").total)).fontWeight(.semibold)
                    }
                }

                Section {
                    Toggle("Proof of delivery (\(pods.count))", isOn: $attachPOD)
                        .disabled(pods.isEmpty)
                    Toggle("Rate confirmation (\(rateCons.count))", isOn: $attachRateCon)
                        .disabled(rateCons.isEmpty)
                } header: {
                    Text("Attach")
                } footer: {
                    if pods.isEmpty {
                        Text("No proof of delivery on this load yet. Most brokers won't pay without one; add it from the load's Paperwork.")
                    }
                }

                Section {
                    Button("Preview", systemImage: "eye") { previewing = write(number: load.invoiceNumber ?? "PREVIEW") }
                    Button("Send invoice", systemImage: "paperplane.fill") {
                        assignNumberIfNeeded()
                        sharing = write(number: load.invoiceNumber ?? "")
                    }
                    .fontWeight(.semibold)
                    .disabled(load.rate == nil)
                    if MailComposer.canSend, CheckCall.emailURL(load.brokerEmail, subject: "", body: "") != nil {
                        Button("Email to \(load.brokerEmail.trimmed)", systemImage: "envelope") { email() }
                            .disabled(load.rate == nil)
                    }
                } footer: {
                    if let invoicedAt = load.invoicedAt {
                        Text("Sent \(invoicedAt.formatted(date: .abbreviated, time: .shortened)). Sending again keeps the same number.")
                    } else if load.brokerEmail.trimmed.isEmpty {
                        Text("Opens the share sheet: email it, print it, or save it to Files. Add the broker's email on the load to send it straight to them.")
                    } else {
                        Text("Opens the share sheet: email it, print it, or save it to Files.")
                    }
                }
            }
            .navigationTitle("Invoice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { includeDetention = detentionRate > 0 }
            .sheet(item: $sharing) { url in
                ShareSheet(items: [url]) { completed in
                    if completed { load.recordInvoiceSent() }
                    sharing = nil
                }
                .ignoresSafeArea()
            }
            .sheet(item: $emailing) { draft in
                MailComposer(draft: draft) { sent in
                    if sent { load.recordInvoiceSent() }
                    emailing = nil
                }
                .ignoresSafeArea()
            }
            .sheet(item: $previewing) { url in
                NavigationStack {
                    PDFPreview(url: url)
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Preview")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { previewing = nil }
                            }
                        }
                }
            }
        }
    }

    /// Straight to the broker's billing address, the PDF attached.
    private func assignNumberIfNeeded() {
        guard load.invoiceNumber == nil else { return }
        let numbered = FetchDescriptor<Load>(predicate: #Predicate { $0.invoiceNumber != nil })
        let used = ((try? context.fetch(numbered)) ?? []).compactMap(\.invoiceNumber)
        load.invoiceNumber = BusinessInfo.takeInvoiceNumber(after: used)
    }

    private func email() {
        assignNumberIfNeeded()
        let number = load.invoiceNumber ?? ""
        guard let url = write(number: number) else { return }
        let invoice = invoice(number: number)
        let business = BusinessInfo.current()
        let route = [load.pickup?.displayName, load.dropoff?.displayName].compactMap { $0 }.joined(separator: " to ")
        var lines = ["Hello,", ""]
        var about = "Attached is invoice \(number)"
        if !load.loadNumber.isEmpty { about += " for load #\(load.loadNumber)" }
        if !route.isEmpty { about += ", \(route)" }
        if let delivered = load.deliveredAt { about += ", delivered \(delivered.formatted(.dateTime.month(.abbreviated).day()))" }
        lines.append(about + ".")
        var total = "Total \(Format.exactMoney(invoice.total))"
        if !business.paymentTerms.trimmed.isEmpty { total += ", \(business.paymentTerms.trimmed)" }
        lines.append(total + ".")
        lines += ["", "Thank you,", business.name.trimmed.isEmpty ? "" : business.name.trimmed]
        emailing = MailDraft(
            to: load.brokerEmail.trimmed,
            subject: "Invoice \(number)" + (load.loadNumber.isEmpty ? "" : " · Load #\(load.loadNumber)"),
            body: lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines),
            attachment: url
        )
    }

    private func write(number: String) -> URL? {
        let data = InvoiceRenderer.render(invoice(number: number))
        let name = "Invoice \(number) - \(load.displayName)".replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name).appendingPathExtension("pdf")
        return (try? data.write(to: url, options: .atomic)).map { url }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// The business details an invoice is sent from.
struct BusinessInfoForm: View {
    @AppStorage(BusinessInfo.Key.name) private var name = ""
    @AppStorage(BusinessInfo.Key.address) private var address = ""
    @AppStorage(BusinessInfo.Key.phone) private var phone = ""
    @AppStorage(BusinessInfo.Key.email) private var email = ""
    @AppStorage(BusinessInfo.Key.authority) private var authority = ""
    @AppStorage(BusinessInfo.Key.paymentTerms) private var terms = BusinessInfo.defaultTerms
    @AppStorage(BusinessInfo.Key.paymentInstructions) private var instructions = ""
    @AppStorage(BusinessInfo.Key.nextInvoiceNumber) private var nextNumber = BusinessInfo.firstInvoiceNumber

    var body: some View {
        Form {
            Section {
                TextField("Business name", text: $name)
                    .textContentType(.organizationName)
                TextField("Address", text: $address, axis: .vertical)
                    .textContentType(.fullStreetAddress)
                    .lineLimit(2...4)
                TextField("Phone", text: $phone)
                    .textContentType(.telephoneNumber)
                    .keyboardType(.phonePad)
                TextField("Email", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                TextField("MC / DOT number", text: $authority)
            } header: {
                Text("Your business")
            } footer: {
                Text("Printed at the top of every invoice.")
            }

            Section {
                TextField("Terms, like Net 30", text: $terms)
                TextField("How to pay you", text: $instructions, axis: .vertical)
                    .lineLimit(2...4)
                Stepper("Next invoice: \(nextNumber)", value: $nextNumber, in: 1...999_999)
            } header: {
                Text("Payment")
            } footer: {
                Text("\"How to pay you\" is printed under the total: a remit-to address, or a factoring company's details.")
            }
        }
        .navigationTitle("Invoice Details")
        .navigationBarTitleDisplayMode(.inline)
        .keyboardDoneButton()
    }
}

/// UIKit's share sheet, for when what was shared matters: an invoice is
/// marked sent only if it actually went somewhere.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in onComplete(completed) }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct PDFPreview: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}
