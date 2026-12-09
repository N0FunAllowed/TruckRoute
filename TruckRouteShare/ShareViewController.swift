import UIKit
import SwiftUI
import MapKit
import UniformTypeIdentifiers

/// Shows up as "TruckRoute" on the Share sheet in Apple Maps, Google Maps and
/// anywhere else that shares a link or text.
///
/// It reads what it was handed into a `SharedPlace`, then opens TruckRoute on a
/// new-address form filled in from it. It also leaves the place in the shared
/// App Group, so if iOS won't let it open the app, the form is waiting the next
/// time TruckRoute is opened.
final class ShareViewController: UIViewController {
    private let status = ShareStatus()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareCard(status: status) { [weak self] in
            self?.finish()
        })
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        Task { await handOff() }
    }

    private func handOff() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        let place = await Self.read(providers)

        guard !place.isEmpty, let url = place.openURL else {
            status.state = .nothingFound
            return
        }
        place.savePending()

        if await open(url) {
            finish()
        } else {
            status.state = .openAppToFinish
        }
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// Share extensions get no `UIApplication.shared`, and `open(_:)` is off
    /// limits to them at compile time. The application is still in the
    /// responder chain though, and asking it through the Objective-C runtime to
    /// open our own URL scheme is the usual way back into the containing app.
    @MainActor
    private func open(_ url: URL) async -> Bool {
        typealias OpenURL = @convention(c) (
            AnyObject, Selector, NSURL, NSDictionary, (@convention(block) (Bool) -> Void)?
        ) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")

        var responder: UIResponder? = self
        while let current = responder {
            if let applicationClass = NSClassFromString("UIApplication"),
               current.isKind(of: applicationClass),
               let method = class_getInstanceMethod(type(of: current), selector) {
                let function = unsafeBitCast(method_getImplementation(method), to: OpenURL.self)
                return await withCheckedContinuation { continuation in
                    function(current, selector, url as NSURL, NSDictionary()) { opened in
                        continuation.resume(returning: opened)
                    }
                }
            }
            responder = current.next
        }
        return false
    }

    // MARK: Reading the share

    private static func read(_ providers: [NSItemProvider]) async -> SharedPlace {
        var place = SharedPlace()

        for provider in providers {
            // Apple Maps hands over the place itself: name, address and pin.
            if provider.canLoadObject(ofClass: MKMapItem.self),
               let item = await loadObject(MKMapItem.self, from: provider) {
                place.name = place.name ?? item.name
                place.address = place.address ?? item.placemark.title
                let coordinate = item.placemark.coordinate
                if CLLocationCoordinate2DIsValid(coordinate), place.latitude == nil {
                    place.latitude = coordinate.latitude
                    place.longitude = coordinate.longitude
                }
            }

            if place.link == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
               let url = await loadURL(from: provider), url.scheme?.hasPrefix("http") == true {
                place.link = url
            }

            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
               let text = await loadText(from: provider) {
                place.text = [place.text, text].compactMap { $0 }.joined(separator: "\n")
            }
        }
        return place
    }

    private static func loadObject<T: NSItemProviderReading>(
        _ type: T.Type, from provider: NSItemProvider
    ) async -> T? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { object, _ in
                continuation.resume(returning: object as? T)
            }
        }
    }

    private static func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                switch item {
                case let url as URL: continuation.resume(returning: url)
                case let data as Data: continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                case let string as String: continuation.resume(returning: URL(string: string))
                default: continuation.resume(returning: nil)
                }
            }
        }
    }

    private static func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
                switch item {
                case let string as String: continuation.resume(returning: string)
                case let data as Data: continuation.resume(returning: String(data: data, encoding: .utf8))
                case let url as URL: continuation.resume(returning: url.absoluteString)
                default: continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - The card

@MainActor
final class ShareStatus: ObservableObject {
    enum State { case working, openAppToFinish, nothingFound }
    @Published var state: State = .working
}

private struct ShareCard: View {
    @ObservedObject var status: ShareStatus
    let done: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            switch status.state {
            case .working:
                ProgressView()
                Text("Adding to TruckRoute…")
                    .font(.headline)
            case .openAppToFinish:
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.green)
                Text("Saved for TruckRoute")
                    .font(.headline)
                Text("Open TruckRoute to check the address and save it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Done", action: done)
                    .buttonStyle(.borderedProminent)
            case .nothingFound:
                Image(systemName: "mappin.slash")
                    .font(.largeTitle)
                    .foregroundStyle(.orange)
                Text("No place in that")
                    .font(.headline)
                Text("Share a place from Apple Maps or Google Maps.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Done", action: done)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: 320)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.25))
    }
}
