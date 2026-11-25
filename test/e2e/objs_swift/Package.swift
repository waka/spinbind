// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ObjsApp",
    // iOS bindings require iOS 13.0+ (spinbind Platform::Ios::MIN_VERSION)
    platforms: [.iOS("13.0")],
    dependencies: [.package(path: "../objs_core/bindings/swift/ObjsCore")],
    targets: [.executableTarget(name: "ObjsApp", dependencies: [.product(name: "ObjsCore", package: "ObjsCore")])]
)
