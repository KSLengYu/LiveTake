import UIKit
import UniformTypeIdentifiers

@MainActor
final class DocumentPickerPresenter: NSObject, UIDocumentPickerDelegate {
    static let shared = DocumentPickerPresenter()

    private var activeFileHandler: (([URL]) -> Void)?

    private override init() {
        super.init()
    }

    func presentFilePicker(onPick: @escaping ([URL]) -> Void) {
        let types: [UTType] = [.image, .jpeg, .heic, .png, .movie, .mpeg4Movie, .quickTimeMovie, .zip, .archive, .data]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        activeFileHandler = onPick
        presentPicker(picker)
    }

    func presentSingleImagePicker(onPick: @escaping (URL?) -> Void) {
        var types: [UTType] = [.heic, .jpeg, .png, .image]
        if let heif = UTType(filenameExtension: "heif") {
            types.insert(heif, at: 1)
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = self
        activeFileHandler = { urls in
            onPick(urls.first)
        }
        presentPicker(picker)
    }

    private func presentPicker(_ picker: UIDocumentPickerViewController) {
        guard let presenter = topMostViewController() else { return }
        if let popover = picker.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        }
        presenter.present(picker, animated: true)
    }

    private func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let root = scenes.flatMap(\.windows).first(where: { $0.isKeyWindow })?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    // MARK: - UIDocumentPickerDelegate

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            let handler = self.activeFileHandler
            self.activeFileHandler = nil
            handler?(urls)
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            self.activeFileHandler = nil
        }
    }
}
