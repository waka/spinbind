// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ObjsApp",
    dependencies: [.package(path: "../objs_core/bindings/swift/ObjsCore")],
    targets: [.executableTarget(name: "ObjsApp", dependencies: [.product(name: "ObjsCore", package: "ObjsCore")])]
)
