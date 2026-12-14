import AppKit

struct CaptureEffects: Equatable, Codable {
    var roundedCorners = false
    var shadow = false
    var border = false
    var aspectLocked = false

    static var applyEveryScreenshot: Bool {
        get { UserDefaults.standard.bool(forKey: "captureEffects.everyScreenshot") }
        set { UserDefaults.standard.set(newValue, forKey: "captureEffects.everyScreenshot") }
    }

    static func loadPersisted() -> CaptureEffects {
        guard applyEveryScreenshot,
              let data = UserDefaults.standard.data(forKey: "captureEffects.persisted"),
              let effects = try? JSONDecoder().decode(CaptureEffects.self, from: data) else {
            return CaptureEffects()
        }
        return effects
    }

    func persistIfNeeded() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: "captureEffects.persisted")
    }

    var outputEnabled: Bool {
        roundedCorners || shadow || border
    }
}

struct CaptureHistoryEntry: Codable {
    struct ImageRef: Codable {
        var file: String
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    var id: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var timestamp: Double
    var images: [ImageRef]

    var area: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

@MainActor
final class CaptureHistory {
    private(set) var entries: [CaptureHistoryEntry] = []
    private var browseIndex = -1
    private var screenshotBrowseIndex = -1

    private var limit: Int {
        let configured = UserDefaults.standard.integer(forKey: "history.limit")
        return configured > 0 ? min(configured, 300) : 100
    }

    private static var storeDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("EnPixPin/history", isDirectory: true)
    }

    private static var manifestURL: URL { storeDirectory.appendingPathComponent("manifest.json") }

    init() {
        load()
    }

    var areas: [CGRect] { entries.map(\.area) }

    // MARK: persistence

    private func load() {
        guard let data = try? Data(contentsOf: CaptureHistory.manifestURL),
              let decoded = try? JSONDecoder().decode([CaptureHistoryEntry].self, from: data) else { return }
        entries = decoded.filter { entry in
            entry.images.allSatisfy { FileManager.default.fileExists(atPath: CaptureHistory.storeDirectory.appendingPathComponent($0.file).path) }
        }
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: CaptureHistory.storeDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: CaptureHistory.manifestURL)
        }
    }

    // MARK: recording

    func record(_ rect: CGRect) {
        entries.removeAll { $0.area.equalTo(rect) && $0.images.isEmpty }
        entries.insert(CaptureHistoryEntry(id: UUID().uuidString, x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height, timestamp: Date().timeIntervalSince1970, images: []), at: 0)
        enforceLimit()
        browseIndex = -1
        screenshotBrowseIndex = -1
        persist()
    }

    /// Records a capture together with the frozen screen contents so the moment can be
    /// reopened through the screenshot history (`,`/`.` in the overlay).
    func record(_ rect: CGRect, displays: [FrozenDisplay]) {
        guard !displays.isEmpty else { record(rect); return }
        let id = UUID().uuidString
        for entry in entries where entry.area.equalTo(rect) {
            removeSnapshots(entry.images.map(\.file))
        }
        entries.removeAll { $0.area.equalTo(rect) }
        entries.insert(CaptureHistoryEntry(id: id, x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height, timestamp: Date().timeIntervalSince1970, images: []), at: 0)
        browseIndex = -1
        screenshotBrowseIndex = -1
        let store = CaptureHistory.storeDirectory
        try? FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        let snapshots: [(String, CGRect)] = displays.enumerated().map { ("\(id)-\($0.offset).jpg", $0.element.screenFrame) }
        let images: [CGImage] = displays.map(\.image)
        DispatchQueue.global(qos: .utility).async {
            for (index, image) in images.enumerated() {
                let file = "\(id)-\(index).jpg"
                let url = store.appendingPathComponent(file)
                if let data = try? OutputFormat.jpg.encode(image, quality: 60, writeEXIF: false) {
                    try? data.write(to: url)
                }
            }
            Task { @MainActor in
                guard let idx = self.entries.firstIndex(where: { $0.id == id }) else {
                    // A newer capture, limit or clear may have retired this ID while encoding.
                    self.removeSnapshots(snapshots.map { $0.0 })
                    return
                }
                self.entries[idx].images = snapshots.map { CaptureHistoryEntry.ImageRef(file: $0.0, x: $0.1.origin.x, y: $0.1.origin.y, width: $0.1.width, height: $0.1.height) }
                self.persist()
            }
        }
        enforceLimit()
        persist()
    }

    private func removeSnapshots(_ files: [String]) {
        for file in files where file == (file as NSString).lastPathComponent && file.hasSuffix(".jpg") {
            try? FileManager.default.removeItem(at: Self.storeDirectory.appendingPathComponent(file))
        }
    }

    private func enforceLimit() {
        while entries.count > limit, let victim = entries.last {
            removeSnapshots(victim.images.map(\.file))
            entries.removeLast()
        }
    }

    func clearAll() {
        for entry in entries {
            removeSnapshots(entry.images.map(\.file))
        }
        entries.removeAll()
        browseIndex = -1
        screenshotBrowseIndex = -1
        persist()
    }

    // MARK: area history

    var latest: CGRect? { areas.first }

    func previous() -> CGRect? {
        guard !areas.isEmpty else { return nil }
        browseIndex = min(areas.count - 1, browseIndex + 1)
        return areas[browseIndex]
    }

    func next() -> CGRect? {
        guard !areas.isEmpty else { return nil }
        browseIndex = max(-1, browseIndex - 1)
        return browseIndex >= 0 ? areas[browseIndex] : areas.first
    }

    var state: (index: Int, count: Int) { (browseIndex, areas.count) }

    // MARK: screenshot history

    func previousScreenshot() -> CaptureHistoryEntry? {
        let candidates = entries.filter { !$0.images.isEmpty }
        guard !candidates.isEmpty else { return nil }
        screenshotBrowseIndex = min(candidates.count - 1, screenshotBrowseIndex + 1)
        return candidates[screenshotBrowseIndex]
    }

    func nextScreenshot() -> CaptureHistoryEntry? {
        let candidates = entries.filter { !$0.images.isEmpty }
        guard !candidates.isEmpty else { return nil }
        screenshotBrowseIndex = max(-1, screenshotBrowseIndex - 1)
        return screenshotBrowseIndex >= 0 ? candidates[screenshotBrowseIndex] : candidates.first
    }

    var screenshotState: (index: Int, count: Int) {
        (screenshotBrowseIndex, entries.filter { !$0.images.isEmpty }.count)
    }

    func loadDisplays(for entry: CaptureHistoryEntry) -> [FrozenDisplay] {
        entry.images.compactMap { ref in
            let url = CaptureHistory.storeDirectory.appendingPathComponent(ref.file)
            guard let data = try? Data(contentsOf: url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return FrozenDisplay(screenFrame: CGRect(x: ref.x, y: ref.y, width: ref.width, height: ref.height), image: image)
        }
    }
}
