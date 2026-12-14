// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XNotesProbes",
    platforms: [.macOS(.v12), .iOS("15.6")],
    products: [
        .library(name: "PencilInput", targets: ["PencilInput"]),
        .library(name: "InkRenderer", targets: ["InkRenderer"]),
        .library(name: "InputProbe", targets: ["InputProbe"]),
        .library(name: "LocalStorage", targets: ["LocalStorage"]),
        .library(name: "PDFPlatform", targets: ["PDFPlatform"]),
        .library(name: "NoteArchive", targets: ["NoteArchive"]),
        .library(name: "DocumentStore", targets: ["DocumentStore"]),
        .library(name: "LocalTransfer", targets: ["LocalTransfer"])
    ],
    targets: [
        .target(name: "LocalTransfer"),
        .testTarget(name: "LocalTransferTests", dependencies: ["LocalTransfer"]),
        .target(name: "PencilInput"),
        .testTarget(name: "PencilInputTests", dependencies: ["PencilInput"]),
        .target(name: "ClassroomMath"),
        .target(name: "InkRenderer", dependencies: ["ClassroomMath"]),
        .testTarget(name: "InkRendererTests", dependencies: ["InkRenderer"]),
        .systemLibrary(name: "CZlib"),
        .target(name: "NoteArchive", dependencies: ["CZlib"]),
        .testTarget(name: "NoteArchiveTests", dependencies: ["NoteArchive"]),
        .target(name: "DocumentStore", dependencies: ["NoteArchive", "LocalStorage"]),
        .testTarget(name: "DocumentStoreTests", dependencies: ["DocumentStore", "NoteArchive", "LocalStorage"]),
        .target(name: "PDFPlatform", dependencies: ["LocalStorage"]),
        .testTarget(name: "PDFPlatformTests", dependencies: ["PDFPlatform", "LocalStorage"]),
        .target(name: "LocalStorage"),
        .testTarget(name: "LocalStorageTests", dependencies: ["LocalStorage"]),
        .target(name: "InputProbe"),
        .testTarget(name: "InputProbeTests", dependencies: ["InputProbe"])
    ],
    cxxLanguageStandard: .cxx17)
