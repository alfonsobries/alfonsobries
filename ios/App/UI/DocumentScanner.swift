import SwiftUI
import VisionKit

struct DocumentScanner: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onScan((0 ..< scan.pageCount).map(scan.imageOfPage))
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_: VNDocumentCameraViewController) { parent.dismiss() }
        func documentCameraViewController(_: VNDocumentCameraViewController, didFailWithError _: Error) { parent.dismiss() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_: VNDocumentCameraViewController, context _: Context) {}
}
