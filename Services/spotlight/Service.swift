import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

@MainActor
@objc(RMB_spotlight)
final class SpotlightService: NSObject {
    private let index = CSSearchableIndex(name: "RMBSpotlight")
    private var emit: ((String, [Any]) -> Void)?
    private var batch: [CSSearchableItem]?
    private var query: CSSearchQuery?

    @objc(initWithEmit:)
    init(emit: @escaping (String, [Any]) -> Void) {
        self.emit = emit
        super.init()
    }

    @objc(call:args:)
    func call(_ method: String, args: [Any]) -> Any? {
        guard let emit else { return nil }
        let available = CSSearchableIndex.isIndexingAvailable()
        if method == "is_supported" {
            return available
        }
        guard available else {
            emit("failed", [method, "Core Spotlight indexing is unavailable on this device."])
            return nil
        }
        switch method {
        case "set_search_item":
            setSearchItem(args[0] as? [String: Any])
        case "begin_index_batch":
            guard batch == nil else {
                emit("failed", [method, "An index batch is already open."])
                return nil
            }
            batch = []
        case "end_index_batch":
            guard let items = batch else {
                emit("failed", [method, "There is no open index batch."])
                return nil
            }
            batch = nil
            index.beginBatch()
            if !items.isEmpty {
                indexItems(items)
            }
            index.endBatch(withClientState: Data()) { [weak self] error in
                guard let error else { return }
                DispatchQueue.main.async { [weak self] in
                    self?.emit?("failed", ["end_index_batch", error.localizedDescription])
                }
            }
        case "fetch_indexed":
            fetchIndexed()
        default:
            break
        }
        return nil
    }

    @objc func close() {
        emit = nil
        batch = nil
        query?.cancel()
        query = nil
    }

    private func setSearchItem(_ parameters: [String: Any]?) {
        guard let parameters, let identifier = parameters["unique_identifier"] as? String,
              !identifier.isEmpty else {
            emit?("failed", ["set_search_item", "A nonempty unique_identifier is required."])
            return
        }
        let attributes = CSSearchableItemAttributeSet(contentType: .data)
        attributes.title = parameters["title"] as? String
        attributes.displayName = parameters["display_name"] as? String
        attributes.contentDescription = parameters["content_description"] as? String
        attributes.keywords = parameters["keywords"] as? [String]
        if let imagePath = parameters["image_path"] as? String, !imagePath.isEmpty {
            attributes.thumbnailURL = URL(fileURLWithPath: imagePath)
        }
        let item = CSSearchableItem(
            uniqueIdentifier: identifier,
            domainIdentifier: parameters["domain_identifier"] as? String,
            attributeSet: attributes
        )
        if batch != nil {
            batch?.append(item)
        } else {
            indexItems([item])
        }
    }

    private func indexItems(_ items: [CSSearchableItem]) {
        index.indexSearchableItems(items) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async { [weak self] in
                self?.emit?("failed", ["set_search_item", error.localizedDescription])
            }
        }
    }

    private func fetchIndexed() {
        query?.cancel()
        let next = CSSearchQuery(queryString: #"contentType == "public.data""#, queryContext: nil)
        query = next
        // The script method is void. Only a query failure is reported.
        next.completionHandler = { [weak self, weak next] error in
            DispatchQueue.main.async { [weak self, weak next] in
                guard let self, let next, self.query === next else { return }
                self.query = nil
                if let error {
                    self.emit?("failed", ["fetch_indexed", error.localizedDescription])
                }
            }
        }
        next.start()
    }
}
