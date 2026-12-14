import AppKit

enum FilePinRenderer {
    static func image(for urls: [URL]) -> CGImage {
        let rows = urls.prefix(8).map { url -> (NSImage, String, String) in
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            let name = url.lastPathComponent
            var size = ""
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey]) {
                if values.isDirectory == true {
                    size = folderSize(url)
                } else if let bytes = values.fileSize {
                    size = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                }
            }
            return (icon, name, size)
        }
        let rowHeight: CGFloat = 34
        let width: CGFloat = 240
        let height = rowHeight * CGFloat(rows.count) + 16
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), xRadius: 8, yRadius: 8).fill()
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
        ]
        let sizeAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]
        for (index, row) in rows.enumerated() {
            let top = height - 8 - rowHeight * CGFloat(index + 1)
            row.0.size = NSSize(width: 24, height: 24)
            row.0.draw(in: CGRect(x: 10, y: top + 5, width: 24, height: 24))
            row.1.draw(in: CGRect(x: 42, y: top + 12, width: width - 52, height: 16), withAttributes: nameAttrs)
            row.2.draw(in: CGRect(x: 42, y: top + 0, width: width - 52, height: 12), withAttributes: sizeAttrs)
        }
        image.unlockFocus()
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!
    }

    private static func folderSize(_ url: URL) -> String {
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in enumerator {
                if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }
}
