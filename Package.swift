// swift-tools-version: 6.1
import PackageDescription

#if os(Linux)
let defaultTraits: Set<String> = ["SQLiteSwiftCSQLite"]
#else
let defaultTraits: Set<String> = ["SystemSQLite"]
#endif

let sqlite: Target.Dependency = .product(name: "SQLite", package: "ZTronSQLiteSwift")

let package = Package(
    name: "ZTronMigrations",
    // The fork's minimums, except tvOS: the SwiftUI product needs `task(priority:_:)`.
    platforms: [.iOS(.v15), .macOS(.v12), .watchOS(.v9), .tvOS(.v15), .visionOS(.v1)],
    products: [
        .library(name: "ZTronMigrations", targets: ["ZTronMigrations"]),
        .library(name: "ZTronMigrationsAuthoring", targets: ["ZTronMigrationsAuthoring"]),
        .library(name: "ZTronMigrationsUI", targets: ["ZTronMigrationsUI"])
    ],
    traits: [
        .trait(name: "SystemSQLite", description: "Uses the system-provided SQLite (on Apple platforms)"),
        .trait(name: "SQLiteSwiftCSQLite", description: "Uses the SQLite embedded by ZTronSQLiteSwift"),
        .trait(name: "SQLCipher", description: "Uses SQLCipher"),
        .default(enabledTraits: defaultTraits)
    ],
    dependencies: [
        // The three traits only forward to the fork's traits of the same name.
        .package(
            url: "https://github.com/NiccoloBargioni/ZTronSQLiteSwift",
            branch: "main",
            traits: [
                .trait(name: "SystemSQLite", condition: .when(traits: ["SystemSQLite"])),
                .trait(name: "SQLiteSwiftCSQLite", condition: .when(traits: ["SQLiteSwiftCSQLite"])),
                .trait(name: "SQLCipher", condition: .when(traits: ["SQLCipher"]))
            ]
        )

    ],
    targets: [
        .target(name: "ZTronMigrations", dependencies: [sqlite]),
        .target(name: "ZTronMigrationsAuthoring", dependencies: ["ZTronMigrations", sqlite]),
        .target(name: "ZTronMigrationsUI", dependencies: ["ZTronMigrations", sqlite]),
        .testTarget(name: "ZTronMigrationsTests", dependencies: ["ZTronMigrations", sqlite]),
        .testTarget(name: "ZTronMigrationsAuthoringTests",
                    dependencies: ["ZTronMigrationsAuthoring", "ZTronMigrations", sqlite]),
        .testTarget(name: "ZTronMigrationsUITests", dependencies: ["ZTronMigrationsUI", "ZTronMigrations", sqlite])
    ],
    swiftLanguageModes: [.v6]
)
