import ImageIO
import UIKit
import UniformTypeIdentifiers

// UIActivityItemSource has nonisolated requirements. Only return immutable values here.
private final class ShareItem: NSObject, UIActivityItemSource {
    private let value: Any
    private let subject: String

    init(_ value: Any, subject: String) {
        self.value = value
        self.subject = subject
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any {
        value
    }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        value
    }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        subject
    }
}

@MainActor
@objc(RMB_share)
final class ShareService: NSObject {
    private var emit: ((String, [Any]) -> Void)?
    private var loading = false
    private weak var activeSheet: UIActivityViewController?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard let emit else { return nil }
        if method == "is_supported" { return true }
        guard method == "share_image" || method == "share_text" else { return nil }
        guard !loading, activeSheet == nil else {
            emit("failed", [method, "A share request is already in progress."])
            return nil
        }
        let imageRequest = method == "share_image"
        guard let strings = args as? [String], strings.count == (imageRequest ? 4 : 3) else {
            emit("failed", [method, "Expected string arguments."])
            return nil
        }
        let offset = imageRequest ? 1 : 0
        let title = strings[offset]
        let subject = strings[offset + 1]
        let text = strings[offset + 2]
        guard imageRequest else {
            present(method, title: title, subject: subject, text: text, image: nil)
            return nil
        }

        // Coloring can reuse this path as soon as the call returns.
        guard let data = Self.snapshot(strings[0]) else {
            emit("failed", [method, "Cannot read the image from the app's Documents folder."])
            return nil
        }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = Self.decodePNG(data)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.emit != nil else { return }
                self.loading = false
                guard let image else {
                    self.emit?("failed", [method, "Invalid or oversized PNG."])
                    return
                }
                self.present(method, title: title, subject: subject, text: text, image: UIImage(cgImage: image))
            }
        }
        return nil
    }

    private static func snapshot(_ path: String) -> Data? {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(documents.resolvingSymlinksInPath().path + "/"),
              let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0, size <= 32 * 1024 * 1024,
              let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: size + 1), data.count == size else { return nil }
        return data
    }

    private nonisolated static func decodePNG(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = info[kCGImagePropertyPixelWidth as String] as? Int,
              let height = info[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0, width <= 16_777_216 / height else { return nil }
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, options),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return image
    }

    private func present(_ method: String, title: String, subject: String, text: String, image: UIImage?) {
        var items: [Any] = []
        if let image { items.append(ShareItem(image, subject: subject)) }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if image == nil { items.append(ShareItem(text, subject: subject)) }
            else { items.append(text) }
        }
        guard !items.isEmpty else {
            emit?("failed", [method, "There is nothing to share."])
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.filter { $0.activationState == .foregroundActive }.compactMap { $0.keyWindow }.first
        guard let presenter = window?.rootViewController,
              let view = presenter.viewIfLoaded, view.window != nil,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed else {
            emit?("failed", [method, "The game window is unavailable or busy."])
            return
        }

        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        sheet.title = title
        if Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") == nil {
            sheet.excludedActivityTypes = [.saveToCameraRoll]
        }
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        sheet.completionWithItemsHandler = { [weak self, weak sheet] _, _, _, error in
            guard let self, let sheet, self.activeSheet === sheet else { return }
            self.activeSheet = nil
            if let error { self.emit?("failed", [method, error.localizedDescription]) }
        }
        activeSheet = sheet
        presenter.present(sheet, animated: true)
    }

    @objc func close() {
        emit = nil
        activeSheet?.completionWithItemsHandler = nil
        activeSheet?.dismiss(animated: false)
        activeSheet = nil
    }
}
