import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum OutputFormat: String, CaseIterable, Codable {
    case png
    case tiff
    case bmp
    case jpg
    case webp
    case avif

    var fileExtension: String { rawValue == "jpg" ? "jpg" : rawValue }

    var uttypeIdentifier: String? {
        switch self {
        case .png: return L("public.png")
        case .tiff: return L("public.tiff")
        case .jpg: return L("public.jpeg")
        case .avif: return L("public.avif")
        case .bmp, .webp: return nil
        }
    }

    var supportsQuality: Bool { self == .jpg || self == .webp || self == .avif }

    var encodableLocally: Bool {
        switch self {
        case .webp: return false
        case .bmp: return true
        default:
            guard let id = uttypeIdentifier else { return false }
            return (CGImageDestinationCopyTypeIdentifiers() as? [String])?.contains(id) ?? false
        }
    }

    func encode(_ image: CGImage, quality: Int, writeEXIF: Bool) throws -> Data {
        if self == .webp, !encodableLocally { throw CaptureFailure.imageEncodingFailed }
        if self == .bmp {
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw CaptureFailure.imageEncodingFailed
            }
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard let flattened = context.makeImage(),
                  let data = NSBitmapImageRep(cgImage: flattened).representation(using: .bmp, properties: [:]) else {
                throw CaptureFailure.imageEncodingFailed
            }
            return data
        }
        guard let id = uttypeIdentifier else { throw CaptureFailure.imageEncodingFailed }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, id as CFString, 1, nil) else {
            throw CaptureFailure.imageEncodingFailed
        }
        var properties: [CFString: Any] = [:]
        if supportsQuality {
            properties[kCGImageDestinationLossyCompressionQuality] = Double(min(max(quality, 0), 100)) / 100.0
        }
        if writeEXIF {
            properties[kCGImagePropertyExifDictionary] = [
                kCGImagePropertyExifDateTimeOriginal: ISO8601DateFormatter().string(from: Date()),
                kCGImagePropertyExifUserComment: "EnPixPin capture",
            ]
        }
        CGImageDestinationAddImage(destination, image, properties.isEmpty ? nil : properties as CFDictionary)
        if CGImageDestinationFinalize(destination) { return data as Data }
        if supportsQuality {
            // Some lossy encoders (e.g. AVIF) reject quality 1.0/lossless; retry with the encoder default.
            let retryData = NSMutableData()
            guard let retry = CGImageDestinationCreateWithData(retryData, id as CFString, 1, nil) else {
                throw CaptureFailure.imageEncodingFailed
            }
            CGImageDestinationAddImage(retry, image, nil)
            guard CGImageDestinationFinalize(retry) else { throw CaptureFailure.imageEncodingFailed }
            return retryData as Data
        }
        throw CaptureFailure.imageEncodingFailed
    }
}

enum AfterSaveAction: String, CaseIterable {
    case none = "None"
    case locate = "Locate file"
    case copyFile = "Copy file"
    case copyPath = "Copy path"
}

enum CopyAsFileMode: String, CaseIterable {
    case auto = "Auto"
    case disable = "Disable"
    case png = "Copy as PNG"
    case jpg = "Copy as JPG"
    case webp = "Copy as WEBP"
    case bmp = "Copy as BMP"
    case avif = "Copy as AVIF"

    var format: OutputFormat? {
        switch self {
        case .png: return .png
        case .jpg: return .jpg
        case .webp: return .webp
        case .bmp: return .bmp
        case .avif: return .avif
        case .auto, .disable: return nil
        }
    }
}

struct OutputSettings {
    var quality = 100
    var writeEXIF = false
    var filenameTemplate = "EnPixPin_$yyyy-MM-dd_HH-mm-ss$.png"
    var quickSaveTemplate = NSHomeDirectory() + "/Desktop/EnPixPin_$yyyy-MM-dd_HH-mm-ss$.png"
    var conflictNumericSuffix = true
    var afterSave: AfterSaveAction = .locate
    var showNotification = true
    var autoSave = false
    var copyAsFile: CopyAsFileMode = .auto
    var rememberExtension = true
    var lastExtension = "png"

    static func stored(defaults: UserDefaults = .standard) -> OutputSettings {
        var settings = OutputSettings()
        if let q = defaults.object(forKey: "output.quality") as? Int { settings.quality = min(max(q, 0), 100) }
        if defaults.object(forKey: "output.writeEXIF") != nil { settings.writeEXIF = defaults.bool(forKey: "output.writeEXIF") }
        if let v = defaults.string(forKey: "output.filenameTemplate"), !v.isEmpty { settings.filenameTemplate = v }
        if let v = defaults.string(forKey: "output.quickSaveTemplate"), !v.isEmpty { settings.quickSaveTemplate = v }
        if let v = defaults.string(forKey: "output.conflictBehavior") { settings.conflictNumericSuffix = v != "Cover" }
        if let v = defaults.string(forKey: "output.afterSave"), let action = AfterSaveAction(rawValue: v) { settings.afterSave = action }
        if defaults.object(forKey: "output.showNotification") != nil { settings.showNotification = defaults.bool(forKey: "output.showNotification") }
        if defaults.object(forKey: "output.autoSave") != nil { settings.autoSave = defaults.bool(forKey: "output.autoSave") }
        if let v = defaults.string(forKey: "output.copyAsFile"), let mode = CopyAsFileMode(rawValue: v) { settings.copyAsFile = mode }
        if defaults.object(forKey: "output.rememberExtension") != nil { settings.rememberExtension = defaults.bool(forKey: "output.rememberExtension") }
        if let v = defaults.string(forKey: "output.lastExtension") { settings.lastExtension = v }
        return settings
    }

    static func persistLastExtension(_ ext: String, defaults: UserDefaults = .standard) {
        defaults.set(ext, forKey: "output.lastExtension")
    }
}

enum OutputService {
    nonisolated(unsafe) static var automationLogURL: URL?

    static func expandTemplate(_ template: String, date: Date = Date()) -> String {
        var result = ""
        var index = template.startIndex
        while index < template.endIndex {
            if template[index] == "$", let close = template[index...].dropFirst().firstIndex(of: "$") {
                let pattern = String(template[template.index(after: index)..<close])
                let formatter = DateFormatter()
                formatter.dateFormat = pattern
                formatter.locale = Locale(identifier: "en_US_POSIX")
                result += formatter.string(from: date)
                index = template.index(after: close)
            } else {
                result.append(template[index])
                index = template.index(after: index)
            }
        }
        return result
    }

    static func conflictResolvedURL(_ url: URL, numericSuffix: Bool) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        if !numericSuffix { return url }
        let ext = url.pathExtension
        let base = url.deletingPathExtension()
        for n in 1...999 {
            let candidate = URL(fileURLWithPath: base.path + "_\(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }

    @discardableResult
    static func quickSave(_ image: CGImage, settings: OutputSettings = .stored()) throws -> URL {
        let expanded = expandTemplate(settings.quickSaveTemplate)
        let desired = URL(fileURLWithPath: expanded)
        let ext = desired.pathExtension.lowercased()
        let requested = OutputFormat(rawValue: ext == "jpeg" ? "jpg" : ext)
        // A template can outlive the system encoder it selected. Use a real PNG
        // extension before resolving conflicts so a fallback never disguises the data.
        let format = requested.flatMap { $0.encodableLocally ? $0 : nil } ?? .png
        let target = requested == format ? desired : desired.deletingPathExtension().appendingPathExtension("png")
        let url = conflictResolvedURL(target, numericSuffix: settings.conflictNumericSuffix)
        let data = try format.encode(image, quality: settings.quality, writeEXIF: settings.writeEXIF)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        logAutomation(action: "quickSave", image: image, extra: ["path": url.path, "format": format.rawValue])
        performAfterSave(url: url, action: settings.afterSave)
        return url
    }

    static func performAfterSave(url: URL, action: AfterSaveAction) {
        switch action {
        case .none: break
        case .locate: NSWorkspace.shared.activateFileViewerSelecting([url])
        case .copyFile:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([url as NSURL])
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        }
    }

    static func copyAsFileRepresentation(_ image: CGImage, format: OutputFormat, settings: OutputSettings) throws {
        let data = try format.encode(image, quality: settings.quality, writeEXIF: settings.writeEXIF)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(expandTemplate("EnPixPin_$yyyy-MM-dd_HH-mm-ss$") + "." + format.fileExtension)
        try data.write(to: temp, options: .atomic)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([temp as NSURL])
        logAutomation(action: "copyAsFile", image: image, extra: ["format": format.rawValue, "path": temp.path])
    }

    static func printImage(_ image: CGImage, scale: CGFloat) {
        logAutomation(action: "print", image: image)
        if automationLogURL != nil { return }
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        imageView.image = NSImage(cgImage: image, size: imageView.bounds.size)
        let operation = NSPrintOperation(view: imageView)
        operation.showsPrintPanel = true
        operation.run()
    }

    static func shareImage(_ image: CGImage, scale: CGFloat, anchor: NSView?) {
        logAutomation(action: "share", image: image)
        let nsImage = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
        if let anchor {
            let picker = NSSharingServicePicker(items: [nsImage])
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        }
    }

    static func logAutomation(action: String, image: CGImage, extra: [String: String] = [:]) {
        guard let url = automationLogURL else { return }
        var record: [String: Any] = [
            "action": action,
            "width": image.width,
            "height": image.height,
        ]
        if let png = try? ImageIO.pngData(image) {
            record["sha256"] = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
        }
        for (key, value) in extra { record[key] = value }
        if let data = try? JSONSerialization.data(withJSONObject: record), var line = String(data: data, encoding: .utf8) {
            line += "\n"
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(line.data(using: .utf8)!)
                try? handle.close()
            } else {
                try? line.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
