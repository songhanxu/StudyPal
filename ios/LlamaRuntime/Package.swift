// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "LlamaRuntime",
    platforms: [.iOS(.v17)],
    products: [.library(name: "LlamaRuntime", targets: ["llama"])],
    targets: [
        .binaryTarget(name: "llama", path: "llama.xcframework")
    ]
)
