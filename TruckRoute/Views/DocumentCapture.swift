import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// What a capture produced: page images from the camera or photos, or a
/// file as it came.
enum CapturedPages {
    case images([UIImage])
    case pdf(Data)

    /// The capture as one document: a single photo stays a JPEG, several
    /// pages become one PDF, so a three-page POD is one thing to send.
    func document(kind: LoadDocument.Kind) -> LoadDocument? {
        file.map { LoadDocument(kind: kind, data: $0.data, isPDF: $0.isPDF) }
    }

    /// The capture as one file to keep.
    var file: (data: Data, isPDF: Bool)? {
        switch self {
        case .pdf(let data):
            return (data, true)
        case .images(let images):
            if images.count == 1, let jpeg = LoadDocument.jpeg(from: images[0]) {
                return (jpeg, false)
            }
            guard !images.isEmpty else { return nil }
            let shrunk = images.compactMap { LoadDocument.jpeg(from: $0).flatMap(UIImage.init(data:)) }
            return (PDFPages.pdf(from: shrunk), true)
        }
    }

    /// The words on it: a PDF's own text when it has some, otherwise read
    /// off the pictures, on the phone.
    func text(maxPages: Int = 4) async -> String {
        switch self {
        case .pdf(let data):
            let embedded = PDFPages.text(from: data)
            // A scanned PDF carries pictures of text, not text.
            return embedded.trimmed.count > 40 ? embedded : await TextRecognizer.text(from: PDFPages.images(from: data, maxPages: maxPages))
        case .images(let images):
            return await TextRecognizer.text(from: images)
        }
    }
}

/// The three ways in: the document camera, the photo library, or a file
/// (a rate confirmation emailed as a PDF, say).
struct CaptureButtons: View {
    let onCapture: (CapturedPages) -> Void

    @State private var isScanning = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var failed = false

    var body: some View {
        Group {
            if VNDocumentCameraViewController.isSupported {
                Button("Scan with camera", systemImage: "doc.viewfinder") { isScanning = true }
            }
            PhotosPicker(selection: $photoItems, maxSelectionCount: 10, matching: .images) {
                Label("Choose photos", systemImage: "photo.on.rectangle")
            }
            Button("Choose a file", systemImage: "folder") { isImporting = true }
        }
        .fullScreenCover(isPresented: $isScanning) {
            DocumentCamera { images in
                isScanning = false
                if !images.isEmpty { onCapture(.images(images)) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: photoItems) {
            let items = photoItems
            guard !items.isEmpty else { return }
            photoItems = []
            Task {
                var images: [UIImage] = []
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        images.append(image)
                    }
                }
                if images.isEmpty { failed = true } else { onCapture(.images(images)) }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.pdf, .image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { failed = true; return }
            if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
                onCapture(.pdf(data))
            } else if let image = UIImage(data: data) {
                onCapture(.images([image]))
            } else {
                failed = true
            }
        }
        .alert("Couldn't open that", isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text("Try a photo or a PDF.")
        }
    }
}

/// VisionKit's document camera: finds the page edges, straightens and
/// cleans up each page. Needs a real device; the simulator has no camera.
struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([UIImage]) -> Void
        init(onFinish: @escaping ([UIImage]) -> Void) { self.onFinish = onFinish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            onFinish((0..<scan.pageCount).map(scan.imageOfPage))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            onFinish([])
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            onFinish([])
        }
    }
}

/// Adds a photo or scan to a load.
struct AddDocumentSheet: View {
    let load: Load
    @State var kind: LoadDocument.Kind
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(load: Load, kind: LoadDocument.Kind) {
        self.load = load
        _kind = State(initialValue: kind)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What is it", selection: $kind) {
                        ForEach(LoadDocument.Kind.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    CaptureButtons { pages in
                        guard let document = pages.document(kind: kind) else { return }
                        context.insert(document)
                        document.load = load
                        dismiss()
                    }
                } footer: {
                    Text(kind == .proofOfDelivery
                         ? "Kept with \(load.displayName) and added to its invoice."
                         : "Kept with \(load.displayName).")
                }
            }
            .navigationTitle("Add to Load")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A load's paperwork, in its form: what's there, a look at each, and a way
/// to add more.
struct LoadDocumentsSection: View {
    let load: Load
    @Environment(\.modelContext) private var context
    @State private var adding = false
    @State private var viewing: LoadDocument?
    @State private var invoicing = false

    var body: some View {
        Section {
            ForEach(load.sortedDocuments) { document in
                Button {
                    viewing = document
                } label: {
                    HStack(spacing: 12) {
                        DocumentThumbnail(document: document)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(document.kind.label)
                                .foregroundStyle(Color.primary)
                            Text(document.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { context.delete(document) }
                }
            }
            Button("Add photo or scan", systemImage: "doc.viewfinder") { adding = true }
            if load.isDelivered {
                Button(load.invoicedAt == nil ? "Make invoice" : "Invoice \(load.invoiceNumber ?? "")", systemImage: "doc.richtext") {
                    invoicing = true
                }
            }
        } header: {
            Text("Paperwork")
        } footer: {
            if let invoicedAt = load.invoicedAt {
                Text("Invoiced \(invoicedAt.formatted(date: .abbreviated, time: .omitted)).")
            } else if load.documents?.isEmpty ?? true {
                Text("Keep the rate confirmation and the signed proof of delivery with the load.")
            }
        }
        .sheet(isPresented: $adding) {
            AddDocumentSheet(load: load, kind: load.isDelivered ? .proofOfDelivery : .rateConfirmation)
        }
        .sheet(item: $viewing) { document in
            DocumentViewer(document: document)
        }
        .sheet(isPresented: $invoicing) {
            InvoiceSheet(load: load)
        }
    }
}

struct DocumentThumbnail: View {
    let document: LoadDocument
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: document.kind.symbol)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 56)
        .background(Color(.secondarySystemBackground))
        .clipShape(.rect(cornerRadius: 6))
        .task(id: document.persistentModelID) {
            image = document.images.first?.preparingThumbnail(of: CGSize(width: 88, height: 112))
        }
    }
}

/// A document's pages, full size, with a way to send it on.
struct DocumentViewer: View {
    let document: LoadDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(document.images.enumerated()), id: \.offset) { _, page in
                        Image(uiImage: page)
                            .resizable()
                            .scaledToFit()
                            .shadow(radius: 2)
                    }
                }
                .padding()
            }
            .background(Color(.secondarySystemBackground))
            .navigationTitle(document.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if let file = document.shareableFile {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: file)
                    }
                }
            }
        }
    }
}

extension LoadDocument {
    /// The document written to a temporary file named for what it is, ready
    /// to share.
    var shareableFile: URL? {
        guard let data else { return nil }
        let name = [kind.label, load?.displayName].compactMap { $0 }.joined(separator: " - ")
            .replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(name)
            .appendingPathExtension(isPDF ? "pdf" : "jpg")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
