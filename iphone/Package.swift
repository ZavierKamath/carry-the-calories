// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Carry",
  platforms: [.iOS("27.0")],
  products: [.library(name: "Carry", targets: ["Carry"])],
  targets: [.target(name: "Carry")],
  swiftLanguageModes: [.v5]
)
