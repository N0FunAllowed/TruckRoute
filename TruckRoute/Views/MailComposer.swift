import MessageUI
import SwiftUI

/// An email ready to send, with a file attached.
struct MailDraft: Identifiable {
    let id = UUID()
    var to: String
    var subject: String
    var body: String
    var attachment: URL
}

/// Mail's own compose sheet. Only offered when Mail has an account set up
/// (`canSend`); otherwise the share sheet does the job.
struct MailComposer: UIViewControllerRepresentable {
    let draft: MailDraft
    let onFinish: (_ sent: Bool) -> Void

    static var canSend: Bool { MFMailComposeViewController.canSendMail() }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([draft.to])
        controller.setSubject(draft.subject)
        controller.setMessageBody(draft.body, isHTML: false)
        if let data = try? Data(contentsOf: draft.attachment) {
            controller.addAttachmentData(data, mimeType: "application/pdf", fileName: draft.attachment.lastPathComponent)
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        let onFinish: (Bool) -> Void
        init(onFinish: @escaping (Bool) -> Void) { self.onFinish = onFinish }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            onFinish(result == .sent)
        }
    }
}
