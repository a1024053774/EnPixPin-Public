import Foundation

// GifParityHarness: byte-exactness + benchmark comparison of SwiftGIFEncoder
// (reference) vs the Rust-backed StreamingGIFEncoder. Accesses the encoders via
// the EnPixPin executable? No — executable targets can't be imported. Instead this
// harness is compiled with the encoder sources directly (see run.sh which passes
// the source files to swiftc together).

print("harness placeholder — replaced by run.sh direct compilation")
