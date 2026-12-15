// swift-tools-version: 6.2
// BetterCoding — IDE macOS natif, exécution en direct, IA 100 % locale.
//
// Chaque dossier de `Modules/` est un module indépendant, compilable et testable
// avec `swift test` sans lancer l'interface. La cible `BetterCoding` (dossier `App/`)
// ne fait qu'assembler les modules.

import PackageDescription

let swiftSettings: [SwiftSetting] = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
]

let package = Package(
    name: "BetterCoding",
    defaultLocalization: "fr",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "BetterCoding", targets: ["BetterCoding"]),
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", from: "1.99.6"),
    ],
    targets: [
        // Types partagés, limites, journalisation. Aucune dépendance UI.
        .target(name: "Core", path: "Modules/Core", swiftSettings: swiftSettings),

        // Réglages persistants (UserDefaults, décodage tolérant, versionné).
        .target(
            name: "SettingsStore",
            dependencies: ["Core"],
            path: "Modules/SettingsStore",
            swiftSettings: swiftSettings
        ),

        // Composants visuels : Liquid Glass adaptatif, fonds, palettes.
        .target(
            name: "DesignSystem",
            dependencies: ["Core"],
            path: "Modules/DesignSystem",
            swiftSettings: swiftSettings
        ),

        // IA locale : abstraction AIProvider, Apple Intelligence, prompts, diff, accès au projet.
        .target(
            name: "AIEngine",
            dependencies: ["Core"],
            path: "Modules/AIEngine",
            swiftSettings: swiftSettings
        ),

        // Exécution du code dans un processus séparé (Python : mode sûr, délai, rendu turtle/matplotlib).
        .target(
            name: "Execution",
            dependencies: ["Core"],
            path: "Modules/Execution",
            resources: [.copy("Runtime"), .process("Resources")],
            swiftSettings: swiftSettings
        ),

        // Aperçu en direct : WebKit (processus séparé), hot reload, lien code ↔ aperçu.
        .target(
            name: "LivePreview",
            dependencies: ["Core", "Execution"],
            path: "Modules/LivePreview",
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),

        // Mesures système : processeur, mémoire, GPU, énergie, thermique (moniteur).
        .target(
            name: "SystemMonitor",
            dependencies: ["Core"],
            path: "Modules/SystemMonitor",
            swiftSettings: swiftSettings
        ),

        // Terminal intégré (SwiftTerm).
        .target(
            name: "TerminalKit",
            dependencies: ["Core", .product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Modules/TerminalKit",
            swiftSettings: swiftSettings
        ),

        // Modèles locaux : catalogue, dossier des modèles, compatibilité, téléchargement.
        .target(
            name: "LocalModels",
            dependencies: ["Core"],
            path: "Modules/LocalModels",
            swiftSettings: swiftSettings
        ),

        // llama.cpp officiel (XCFramework précompilé : CPU + Metal), version figée.
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13171/llama-b13171-xcframework.zip",
            checksum: "63ce4af225bd12da9bfde5afe81bcb4e98c9e18a7d8ca6781e8dbc978870a271"
        ),

        // Inférence locale : llama.cpp intégré (LlamaProvider) et MLX via le Python embarqué (MLXProvider).
        .target(
            name: "LocalInference",
            dependencies: ["Core", "AIEngine", "LocalModels", "Execution", "llama"],
            path: "Modules/LocalInference",
            resources: [.copy("Python")],
            swiftSettings: swiftSettings
        ),

        // Mini-lecteur : Musique et Spotify pilotés par AppleScript (aucune API privée).
        .target(
            name: "MusicControl",
            path: "Modules/MusicControl",
            swiftSettings: swiftSettings
        ),

        // Git : statut, index, commit, branches, différences ligne à ligne (processus `git`).
        .target(
            name: "GitKit",
            dependencies: ["Core"],
            path: "Modules/GitKit",
            swiftSettings: swiftSettings
        ),

        // Serveurs de langage (LSP) : erreurs dans l'éditeur, aller à la définition.
        .target(
            name: "LanguageServer",
            path: "Modules/LanguageServer",
            swiftSettings: swiftSettings
        ),

        // Fenêtre principale, panneaux, barre d'outils, menus, fenêtre de réglages.
        .target(
            name: "Workbench",
            dependencies: ["Core", "SettingsStore", "DesignSystem", "AIEngine", "Execution", "LivePreview", "TerminalKit", "SystemMonitor", "LocalModels", "LocalInference", "MusicControl", "GitKit", "LanguageServer"],
            path: "Modules/Workbench",
            resources: [.process("Resources")],
            swiftSettings: swiftSettings
        ),

        // Point d'entrée de l'application.
        .executableTarget(
            name: "BetterCoding",
            dependencies: ["Workbench", "SettingsStore", "DesignSystem"],
            path: "App",
            swiftSettings: swiftSettings
        ),

        .testTarget(name: "ExecutionTests", dependencies: ["Execution"], path: "Tests/ExecutionTests"),
        .testTarget(name: "LivePreviewTests", dependencies: ["LivePreview", "Execution"], path: "Tests/LivePreviewTests"),
        .testTarget(name: "AIEngineTests", dependencies: ["AIEngine", "Core"], path: "Tests/AIEngineTests"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests"),
        .testTarget(name: "SystemMonitorTests", dependencies: ["SystemMonitor", "Core"], path: "Tests/SystemMonitorTests"),
        .testTarget(name: "LocalModelsTests", dependencies: ["LocalModels"], path: "Tests/LocalModelsTests"),
        .testTarget(name: "MusicControlTests", dependencies: ["MusicControl"], path: "Tests/MusicControlTests"),
        .testTarget(name: "LocalInferenceTests", dependencies: ["LocalInference", "AIEngine", "LocalModels", "Core"], path: "Tests/LocalInferenceTests"),
        .testTarget(name: "GitKitTests", dependencies: ["GitKit"], path: "Tests/GitKitTests"),
        .testTarget(name: "LanguageServerTests", dependencies: ["LanguageServer"], path: "Tests/LanguageServerTests"),
        .testTarget(name: "WorkbenchTests", dependencies: ["Workbench", "Core", "Execution"], path: "Tests/WorkbenchTests"),
        .testTarget(
            name: "SettingsStoreTests",
            dependencies: ["SettingsStore", "Core"],
            path: "Tests/SettingsStoreTests"
        ),
    ]
)
