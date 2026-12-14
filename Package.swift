// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "EnPixPin",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "CGifCore",
                linkerSettings: [
                    .unsafeFlags(["-L", "rust/gifcore/target/release", "-lgifcore"])
                ]),
        .target(name: "EnPixPinCore", dependencies: ["CGifCore"]),
        .target(name: "EnPixPinUI", dependencies: ["EnPixPinCore"]),
        .executableTarget(name: "EnPixPin", dependencies: ["EnPixPinCore", "EnPixPinUI", "CGifCore"]),
        .executableTarget(name: "DesignHarness", dependencies: ["EnPixPinUI"]),
        .executableTarget(name: "StitcherHarness", dependencies: ["EnPixPinCore"]),
        .executableTarget(name: "PerfHarness", dependencies: ["EnPixPinCore"]),
        .executableTarget(name: "CaptureHarness"),
        .executableTarget(name: "StreamHarness")
    ]
)
