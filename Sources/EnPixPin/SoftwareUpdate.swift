import Foundation
import CoreFoundation
import CoreServices
import Security

struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]
    init?(_ value: String) {
        let numbers = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(numbers.count),
              numbers.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && Int($0) != nil }) else { return nil }
        parts = numbers.compactMap { Int($0) } + (numbers.count == 2 ? [0] : [])
    }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts.lexicographicallyPrecedes(rhs.parts) }
    var description: String { parts.map(String.init).joined(separator: ".") }
}

enum UpdateFailure: Error {
    case unavailable, invalidRelease, incompatible, invalidImage, notNewer, saveFailed, differentSigner, replaceFailed, manualInstall
}

struct SoftwareUpdate: Sendable {
    static let repository = "a1024053774/EnPixPin-Public"
    static let endpoint = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    #if arch(arm64)
    static let architecture = "arm64"
    #else
    static let architecture = "x86_64"
    #endif
    let version: AppVersion
    let url: URL
    let size: Int

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func parse(_ data: Data, installed: AppVersion) throws -> Self? {
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              !release.draft, !release.prerelease else { throw UpdateFailure.invalidRelease }
        let tag = release.tag_name
        let number = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard let version = AppVersion(number) else { throw UpdateFailure.invalidRelease }
        guard version > installed else { return nil }
        let names = ["EnPixPin-\(number)-\(architecture).dmg", "EnPixPin-\(architecture).dmg",
                     "EnPixPin-\(number)-universal.dmg", "EnPixPin-\(number).dmg", "EnPixPin.dmg"]
        for name in names {
            let expected = "https://github.com/\(repository)/releases/download/\(tag)/\(name)"
            if let asset = release.assets.first(where: { $0.name == name && $0.browser_download_url == expected }),
               (1...128*1024*1024).contains(asset.size), let url = URL(string: expected) {
                return Self(version: version, url: url, size: asset.size)
            }
        }
        throw UpdateFailure.incompatible
    }

    static func check(installed: AppVersion) async throws -> Self? {
        let session = URLSession(configuration: .ephemeral, delegate: ReleaseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateFailure.unavailable }
        return try parse(data, installed: installed)
    }

    func download(installed: AppVersion, temporary: Bool = false) async throws -> URL {
        let session = URLSession(configuration: .ephemeral, delegate: ReleaseRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (file, response) = try await session.download(for: URLRequest(url: url, timeoutInterval: 60))
        let fm = FileManager.default
        defer { try? fm.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == size else { throw UpdateFailure.invalidImage }
        try Task.checkCancellation()
        _ = try Self.inspect(file, installed: installed, expected: version)
        try Task.checkCancellation()
        guard let downloads = temporary ? fm.temporaryDirectory : fm.urls(for: .downloadsDirectory, in: .userDomainMask).first else { throw UpdateFailure.saveFailed }
        let target = downloads.appendingPathComponent("EnPixPin-\(version)-\(UUID().uuidString.prefix(6)).dmg")
        do {
            try (file as NSURL).setResourceValue([
                kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload,
                kLSQuarantineOriginURLKey as String: url as CFURL
            ] as [String: Any], forKey: .quarantinePropertiesKey)
            try fm.moveItem(at: file, to: target)
        } catch { throw UpdateFailure.saveFailed }
        return target
    }

    static func inspect(_ file: URL, installed: AppVersion, expected: AppVersion? = nil, stageAt destination: URL? = nil) throws -> AppVersion {
        let fm = FileManager.default
        let mount = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: mount, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        func run(_ tool: String, _ arguments: [String]) -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }
        var attached = false
        defer {
            if !attached || run("/usr/bin/hdiutil", ["detach", mount.path]) {
                try? fm.removeItem(at: mount)
            }
        }
        attached = run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, file.path])
        guard attached else { throw UpdateFailure.invalidImage }
        let app = mount.appendingPathComponent("EnPixPin.app")
        let version = try verify(app, in: mount, installed: installed, expected: expected)
        if let destination {
            guard run("/usr/bin/ditto", [app.path, destination.path]) else { throw UpdateFailure.replaceFailed }
            _ = try verify(destination, in: destination.deletingLastPathComponent(), installed: installed, expected: version)
            // A matching local signature alone cannot establish that macOS will
            // relaunch a web download in place. Preserve the original if in doubt.
            let properties = try (file as NSURL).resourceValues(forKeys: [.quarantinePropertiesKey])
            if properties[.quarantinePropertiesKey] is NSDictionary,
               !run("/usr/bin/syspolicy_check", ["distribution", destination.path]) {
                throw UpdateFailure.manualInstall
            }
        }
        return version
    }

    private static func signingCertificate(_ code: SecStaticCode) -> SecCertificate? {
        var details: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &details) == errSecSuccess,
              let certs = (details as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate] else { return nil }
        return certs.first
    }

    private static let ownCertificate: SecCertificate? = {
        var code: SecCode?
        var disk: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &disk) == errSecSuccess, let disk else { return nil }
        return signingCertificate(disk)
    }()

    static var supportsInstall: Bool {
        ownCertificate != nil && Bundle.main.bundleIdentifier == "app.enpixpin.EnPixPin"
    }

    private static func verify(_ app: URL, in mount: URL, installed: AppVersion, expected: AppVersion?) throws -> AppVersion {
        let info = app.appendingPathComponent("Contents/Info.plist")
        let binary = app.appendingPathComponent("Contents/MacOS/EnPixPin")
        guard [app, info, binary].allSatisfy({ $0.resolvingSymlinksInPath().path.hasPrefix(mount.resolvingSymlinksInPath().path + "/") }),
              let data = try? Data(contentsOf: info),
              let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              fields["CFBundleIdentifier"] as? String == "app.enpixpin.EnPixPin",
              fields["CFBundleExecutable"] as? String == "EnPixPin",
              let raw = fields["CFBundleShortVersionString"] as? String,
              let version = AppVersion(raw), expected == nil || version == expected,
              validCode(at: app) else { throw UpdateFailure.invalidImage }
        if let ownCertificate {
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
                  let leaf = signingCertificate(code), CFEqual(leaf, ownCertificate) else { throw UpdateFailure.differentSigner }
        }
        guard version > installed else { throw UpdateFailure.notNewer }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard let minimum = fields["LSMinimumSystemVersion"] as? String,
              let required = AppVersion(minimum),
              let system = AppVersion("\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"), required <= system,
              let architectures = CFBundleCopyExecutableArchitecturesForURL(binary as CFURL) as? [NSNumber],
              architectures.contains(NSNumber(value: architecture == "arm64" ? 0x0100000c : 0x01000007)) else { throw UpdateFailure.incompatible }
        return version
    }
    private static func validCode(at url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), nil) == errSecSuccess
    }

    struct Staged: Sendable {
        let directory: URL
        var app: URL { directory.appendingPathComponent("EnPixPin.app") }
        func discard() { try? FileManager.default.removeItem(at: directory) }
    }

    static func stage(_ file: URL, installed: AppVersion, expected: AppVersion) throws -> Staged {
        guard supportsInstall else { throw UpdateFailure.differentSigner }
        let target = Bundle.main.bundleURL
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        let staged = Staged(directory: work)
        do {
            _ = try inspect(file, installed: installed, expected: expected, stageAt: staged.app)
            return staged
        } catch {
            staged.discard()
            throw error
        }
    }

    // Only the running bundle can be replaced. The staged app is on the same
    // volume and was verified after copying, including its signing certificate.
    static func replaceAndScheduleRelaunch(_ staged: Staged) throws {
        let target = Bundle.main.bundleURL
        guard supportsInstall, target.pathExtension == "app" else { throw UpdateFailure.differentSigner }
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        let signal = Pipe()
        waiter.standardInput = signal
        waiter.arguments = ["-c", """
            read -r ready || exit 0
            while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
            exec /usr/bin/open -n "$2"
            """, "EnPixPin", String(getpid()), target.path]
        try waiter.run()
        defer { signal.fileHandleForWriting.closeFile() }
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: staged.app)
        } catch {
            throw UpdateFailure.replaceFailed
        }
        try signal.fileHandleForWriting.write(contentsOf: Data("ready\n".utf8))
    }

}

private final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let url = request.url
        let allow = task.originalRequest?.url?.host == "github.com" && url?.scheme == "https"
            && url?.host == "release-assets.githubusercontent.com" && url?.user == nil && url?.port == nil
        completionHandler(allow ? request : nil)
    }
}
