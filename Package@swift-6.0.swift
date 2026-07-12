// swift-tools-version:6.0
import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "papyrus",
    platforms: [
        .iOS("13.0"),
        .macOS("10.15"),
        .tvOS("13.0")
    ],
    products: [
        .executable(name: "PapyrusExample", targets: ["PapyrusExample"]),
        .library(name: "Papyrus", targets: ["Papyrus"]),
    ],
    dependencies: [
        // Lower bound 1.4.0: first release carrying every API we use with a
        // swift-tools 5.9 manifest. 1.6.0+ manifests need swift-tools 6.1;
        // older toolchains resolve to 1.5.x automatically.
        .package(url: "https://github.com/apple/swift-http-types", from: "1.4.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax", "509.0.0"..<"603.0.0"),
        .package(url: "https://github.com/pointfreeco/swift-macro-testing", from: "0.1.0"),
    ],
    targets: [

        // MARK: Demo

        .executableTarget(
            name: "PapyrusExample",
            dependencies: [
                "Papyrus"
            ],
            path: "PapyrusExample"
        ),

        // MARK: Library

        .target(
            name: "Papyrus",
            dependencies: [
                "PapyrusPlugin",
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            path: "Papyrus/Sources",
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
        .testTarget(
            name: "PapyrusTests",
            dependencies: [
                "Papyrus"
            ],
            path: "Papyrus/Tests"
        ),

        // MARK: Plugin

        .macro(
            name: "PapyrusPlugin",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftOperators", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ],
            path: "PapyrusPlugin/Sources"
        ),
        .testTarget(
            name: "PapyrusPluginTests",
            dependencies: [
                "PapyrusPlugin",
                .product(name: "MacroTesting", package: "swift-macro-testing"),
            ],
            path: "PapyrusPlugin/Tests"
        ),
    ]
)

for target in package.targets {
  target.swiftSettings = target.swiftSettings ?? []
  target.swiftSettings?.append(contentsOf: [
    .enableUpcomingFeature("ExistentialAny")
  ])
}

for target in package.targets where target.type == .system || target.type == .test {
  target.swiftSettings?.append(contentsOf: [
    .swiftLanguageMode(.v5),
    .enableExperimentalFeature("StrictConcurrency"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
  ])
}
