// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OrbitAtelierRules",
    products: [.library(name: "OrbitCore", targets: ["OrbitCore"])],
    targets: [
        .target(name: "OrbitCore", path: "Core", sources: ["OrbitCore.swift", "RewardedCosmetics.swift", "SessionStorage.swift"]),
        .testTarget(name: "OrbitCoreTests", dependencies: ["OrbitCore"], path: "Tests/OrbitCoreTests", sources: ["OrbitCoreTests.swift", "RewardedCosmeticsTests.swift", "SessionStorageTests.swift"])
    ]
)
