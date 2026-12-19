// swift-tools-version: 6.2
// Zero-fork macOS host shell for Pi Roam Remastered:
// Imports upstream `PiKit` unmodified from `../../vendor/pi/apps/p4-mac/PiKit` and bridges the
// embedded Odin UI engine (`CPiOdin` / `libpi_odin.a`).

import PackageDescription

let swiftSettings: [SwiftSetting] = [
	.enableUpcomingFeature("NonisolatedNonsendingByDefault"),
	.enableUpcomingFeature("InferIsolatedConformances"),
	.enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
	name: "PiRemastered",
	defaultLocalization: "en",
	platforms: [.macOS("26.2")],
	products: [
		.executable(name: "PiRemastered", targets: ["PiRemastered"]),
	],
	dependencies: [
		.package(path: "../../vendor/pi/apps/p4-mac/PiKit"),
	],
	targets: [
		.target(
			name: "CPiOdin",
			path: "Sources/CPiOdin",
			publicHeadersPath: "include"
		),
		.executableTarget(
			name: "PiRemastered",
			dependencies: [
				.product(name: "PiKit", package: "PiKit"),
				"CPiOdin",
			],
			path: "Sources/PiRemastered",
			swiftSettings: swiftSettings
		),
	]
)
