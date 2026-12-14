import CoreGraphics
import Foundation
import ScreenCaptureKit

setvbuf(stdout, nil, _IONBF, 0)

func uptimeNs() -> UInt64 {
    clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
}

@available(macOS 15.2, *)
func captureOnce(rect: CGRect) async throws -> CGImage? {
    try await withCheckedThrowingContinuation { continuation in
        SCScreenshotManager.captureImage(in: rect) { image, error in
            if let error { continuation.resume(throwing: error) }
            else { continuation.resume(returning: image) }
        }
    }
}

if #available(macOS 15.2, *) {
    Task {
        let rect = CGRect(x: 0, y: 0, width: 1000, height: 600)
        print("scenario rect=\(Int(rect.width))x\(Int(rect.height))pt expectedPixels=2000x1200 iterations=30")
        guard CGPreflightScreenCaptureAccess() else {
            print("CAPTURE FAIL permission")
            exit(2)
        }
        do {
            _ = try await captureOnce(rect: rect)
            var samples: [Double] = []
            var pixelSize = "unknown"
            for _ in 0..<30 {
                let start = uptimeNs()
                let image = try await captureOnce(rect: rect)
                samples.append(Double(uptimeNs() - start) / 1_000_000)
                if let image { pixelSize = "\(image.width)x\(image.height)" }
            }
            let sorted = samples.sorted()
            let mean = samples.reduce(0, +) / Double(samples.count)
            let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            print("pixelSize=\(pixelSize)")
            print("capture meanMs=\(String(format: "%.2f", mean)) p95Ms=\(String(format: "%.2f", p95)) minMs=\(String(format: "%.2f", sorted.first ?? 0)) maxMs=\(String(format: "%.2f", sorted.last ?? 0))")
            print(mean < 20 ? "CAPTURE PASS" : "CAPTURE FAIL")
            exit(mean < 20 ? 0 : 1)
        } catch {
            print("CAPTURE FAIL error=\(error.localizedDescription)")
            exit(2)
        }
    }
    RunLoop.main.run()
} else {
    print("CAPTURE FAIL unavailable-api")
    exit(2)
}
