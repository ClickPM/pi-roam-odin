// swift-tools-version: 6.2
// Zero-fork macOS host shell for Pi Roam Remastered, linking either libpi_odin.a or the in-repo C ABI shim.

import Foundation
import PackageDescription

let odinLibDir = ProcessInfo.processInfo.environment["PI_ODIN_LIB_DIR"]
	?? URL(fileURLWithPath: Context.packageDirectory).appendingPathComponent("../../odin/build").standardizedFileURL.path
let odinStatic = FileManager.default.fileExists(atPath: odinLibDir + "/libpi_odin.a")

let swiftSettings: [SwiftSetting] = [
	.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
	.enableUpcomingFeature("InferIsolatedConformances"),
	.enableUpcomingFeature("MemberImportVisibility"),
]

let shimDefines: [SwiftSetting] = odinStatic ? [] : [.define("PI_ODIN_SHIM")]
let cDefines: [CSetting] = odinStatic ? [.define("PI_ODIN_STATIC")] : []
let objcARC: [CSetting] = [.unsafeFlags(["-fobjc-arc"])]
let odinLinker: [LinkerSetting] = odinStatic
	? [.unsafeFlags(["-L", odinLibDir]), .linkedLibrary("pi_odin")]
	: []

let package = Package(
	name: "PiRemastered",
	defaultLocalization: "en",
	platforms: [.macOS("26.2")],
	products: [
		.executable(name: "PiRemastered", targets: ["PiRemastered"]),
	],
	dependencies: [
		.package(path: "../../vendor/pi/apps/roam-mac/PiKit"),
	],
	targets: [
		.target(
			name: "CPiOdin",
			path: "Sources/CPiOdin",
			publicHeadersPath: "include",
			cSettings: cDefines + (odinStatic ? [] : objcARC),
			linkerSettings: odinLinker + [
				.linkedFramework("Metal"),
				.linkedFramework("QuartzCore"),
				.linkedFramework("CoreText"),
				.linkedFramework("CoreGraphics"),
				.linkedFramework("Foundation"),
				.linkedFramework("CoreFoundation"),
			]
		),
		.target(
			name: "PiRemasteredKit",
			dependencies: [
				.product(name: "PiKit", package: "PiKit"),
				"CPiOdin",
			],
			path: "Sources/PiRemasteredKit",
			swiftSettings: swiftSettings + shimDefines
		),
		.executableTarget(
			name: "PiRemastered",
			dependencies: [
				.product(name: "PiKit", package: "PiKit"),
				"PiRemasteredKit",
			],
			path: "Sources/PiRemastered",
			swiftSettings: swiftSettings,
			linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
		),
		.testTarget(
			name: "PiRemasteredKitTests",
			dependencies: ["PiRemasteredKit", "CPiOdin"],
			path: "Tests/PiRemasteredKitTests",
			swiftSettings: swiftSettings + shimDefines
		),
	]
)
