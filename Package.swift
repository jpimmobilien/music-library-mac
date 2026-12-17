// swift-tools-version:5.9
//
// Music Library für macOS – Swift-Paket.
//
// Aufbau (siehe docs/ARCHITEKTUR.md):
//   MLCore     reine Logik ohne Apple-Frameworks (Modelle, Sortierung, Gruppierung, Smart-Playlists,
//              Duplikate, Wiedergaberegeln, Equalizer-Modell, Liedtext-Parser) – auch unter Linux testbar
//   MLStore    SQLite-Datenbank (Bibliothek, Playlists, Favoriten, Statistik, Verlauf, Journal)
//   TagBridge  TagLib 2.3.2 (C++) mit schmaler C-Schnittstelle
//   MLTags     Lesen/Schreiben der Tags in Swift + sichere Schreibstrategie (Sicherung, Kopie, Prüfung, Ersetzen, Rückgängig)
//   MLRender   Raster-Renderer der Player-Designs (Vinyl, Kassette, CD) – Portierung der Android-Renderer
//   OggVorbis  Ogg-Vorbis-Decoder (stb_vorbis), da macOS Ogg nicht selbst abspielt
//   MLStudio   Audio Studio (2.2): Formate, Optionen, Aufträge, Warteschlange, Dateinamen – reine Logik
//   StudioEngine  Audio Studio: Lesen, Schneiden, Umrechnen, Kodieren (MP3/WAV/FLAC/AAC/M4A/AIFF), Tags,
//              Wellenform, Vorhören, Internet-Quellen über yt-dlp – nur unter macOS
//   MLVisualizer  Music Visualizer: Metal-Renderer, Shader der Themes, Aufbereitung des Spektrums – nur unter macOS
//   VisRender  Vorschau-Werkzeug des Visualizers (Shader prüfen, Themes außerhalb des Bildschirms zeichnen)
//   MusicLibrary  die macOS-App (SwiftUI + AppKit + AVFoundation), nur unter macOS
//
import PackageDescription

// Header search paths of the vendored TagLib 2.3.2 (see Sources/TagBridge/README.md).
// "config" holds the hand-written replacements for TagLib's CMake-generated config headers.
let taglibDirs = [
    "config",
    "taglib", "taglib/toolkit", "taglib/ape", "taglib/asf", "taglib/dsdiff", "taglib/dsf", "taglib/flac",
    "taglib/it", "taglib/matroska", "taglib/matroska/ebml", "taglib/mod", "taglib/mp4", "taglib/mpc",
    "taglib/mpeg", "taglib/mpeg/id3v1", "taglib/mpeg/id3v2", "taglib/mpeg/id3v2/frames", "taglib/ogg",
    "taglib/ogg/flac", "taglib/ogg/opus", "taglib/ogg/speex", "taglib/ogg/vorbis", "taglib/riff",
    "taglib/riff/aiff", "taglib/riff/wav", "taglib/s3m", "taglib/shorten", "taglib/trueaudio",
    "taglib/wavpack", "taglib/xm", "utfcpp/source", "bridge",
]

var targets: [Target] = [
    .systemLibrary(name: "CSQLite", path: "Sources/CSQLite"),
    .target(
        name: "TagBridge",
        path: "Sources/TagBridge",
        exclude: [
            "LICENSE-TagLib.txt", "README.md", "MAPPING.md", "utfcpp/LICENSE",
            // template implementations, included by tlist.h / tmap.h
            "taglib/toolkit/tlist.tcc", "taglib/toolkit/tmap.tcc",
        ],
        publicHeadersPath: "include",
        cxxSettings: taglibDirs.map { .headerSearchPath($0) } + [
            .define("HAVE_CONFIG_H"),
            .define("TAGLIB_STATIC"),
            .define("NDEBUG"),
            .unsafeFlags(["-w"]),
        ],
        linkerSettings: [.linkedLibrary("z")]
    ),
    // Ogg-Vorbis-Decoder (stb_vorbis v1.22, MIT/Public Domain) – macOS kann Ogg nicht selbst abspielen
    .target(
        name: "CVorbis",
        path: "Sources/CVorbis",
        exclude: ["vendor"],
        cSettings: [.unsafeFlags(["-w"])]
    ),
    .target(name: "OggVorbis", dependencies: ["CVorbis"], path: "Sources/OggVorbis"),
    .target(name: "MLCore", path: "Sources/MLCore"),
    .target(name: "MLStore", dependencies: ["MLCore", "CSQLite"], path: "Sources/MLStore"),
    .target(name: "MLTags", dependencies: ["MLCore", "TagBridge"], path: "Sources/MLTags"),
    .target(name: "MLRender", path: "Sources/MLRender"),
    .target(name: "MLStudio", dependencies: ["MLCore"], path: "Sources/MLStudio"),
    .testTarget(name: "MLCoreTests", dependencies: ["MLCore"], path: "Tests/MLCoreTests"),
    .testTarget(name: "MLStoreTests", dependencies: ["MLStore"], path: "Tests/MLStoreTests"),
    .testTarget(
        name: "MLTagsTests",
        dependencies: ["MLTags"],
        path: "Tests/MLTagsTests",
        resources: [.copy("Fixtures")]
    ),
    .testTarget(name: "MLRenderTests", dependencies: ["MLRender"], path: "Tests/MLRenderTests"),
    .testTarget(name: "MLStudioTests", dependencies: ["MLStudio"], path: "Tests/MLStudioTests"),
    .testTarget(name: "OggVorbisTests", dependencies: ["OggVorbis"], path: "Tests/OggVorbisTests", resources: [.copy("Fixtures")]),
]

#if os(macOS)
// MP3-Encoder LAME 3.100 (LGPL, Quelltext unverändert, siehe Sources/CLame/README.md) – ohne Assembler/SSE/Decoder.
// -O2 auch im Debug-Build: gleicher Maschinencode wie im Release, Tests langer Dateien bleiben schnell.
targets.append(
    .target(
        name: "CLame",
        path: "Sources/CLame",
        exclude: ["README.md"],
        publicHeadersPath: "include",
        cSettings: [
            .headerSearchPath("config"),
            .headerSearchPath("libmp3lame"),
            .define("HAVE_CONFIG_H"),
            .define("NDEBUG"),
            .unsafeFlags(["-w", "-O2"]),
        ]
    )
)
// FLAC-Encoder libFLAC 1.5.0 (BSD-3, Quelltext unverändert, siehe Sources/CFLAC/README.md) – ohne Ogg und ohne Intrinsics.
targets.append(
    .target(
        name: "CFLAC",
        path: "Sources/CFLAC",
        exclude: ["README.md", "vendor/src/libFLAC/deduplication"],
        publicHeadersPath: "include",
        cSettings: [
            .headerSearchPath("config"),
            .headerSearchPath("vendor/include"),
            .headerSearchPath("vendor/src/libFLAC/include"),
            .define("HAVE_CONFIG_H"),
            .define("NDEBUG"),
            .define("FLAC__NO_DLL"),
            .unsafeFlags(["-w", "-O2"]),
        ]
    )
)
// Audio Studio: Verarbeitung getrennt von der Oberfläche
targets.append(
    .target(
        name: "StudioEngine",
        dependencies: ["MLCore", "MLStudio", "MLTags", "OggVorbis", "CLame", "CFLAC"],
        path: "Sources/StudioEngine",
        linkerSettings: [
            .linkedFramework("AVFoundation"),
            .linkedFramework("AudioToolbox"),
            .linkedFramework("Accelerate"),
        ]
    )
)
targets.append(
    .testTarget(name: "StudioEngineTests", dependencies: ["StudioEngine"], path: "Tests/StudioEngineTests")
)
// Music Visualizer (2.8.1): Metal-Renderer, Shader, Aufbereitung – auch für das Vorschau-Werkzeug „VisRender“
targets.append(
    .target(
        name: "MLVisualizer",
        dependencies: ["MLCore"],
        path: "Sources/MLVisualizer",
        linkerSettings: [
            .linkedFramework("Metal"),
            .linkedFramework("CoreGraphics"),
            .linkedFramework("QuartzCore"),
        ]
    )
)
targets.append(
    .executableTarget(
        name: "VisRender",
        dependencies: ["MLCore", "MLVisualizer"],
        path: "Sources/VisRender",
        linkerSettings: [.linkedFramework("ImageIO"), .linkedFramework("UniformTypeIdentifiers")]
    )
)
targets.append(
    .testTarget(name: "MLVisualizerTests", dependencies: ["MLVisualizer", "MLCore"], path: "Tests/MLVisualizerTests")
)
targets.append(
    .executableTarget(
        name: "MusicLibrary",
        dependencies: ["MLCore", "MLStore", "MLTags", "MLRender", "OggVorbis", "MLStudio", "StudioEngine", "MLVisualizer"],
        path: "Sources/MusicLibrary",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("AVFoundation"),
            .linkedFramework("AudioToolbox"),
            .linkedFramework("MediaPlayer"),
            .linkedFramework("Accelerate"),
            .linkedFramework("UniformTypeIdentifiers"),
            .linkedFramework("iTunesLibrary"),
        ]
    )
)
targets.append(
    .testTarget(name: "MusicLibraryTests", dependencies: ["MusicLibrary"], path: "Tests/MusicLibraryTests")
)
#endif

let package = Package(
    name: "MusicLibrary",
    defaultLocalization: "de",
    platforms: [.macOS(.v13)],
    targets: targets,
    cxxLanguageStandard: .cxx17
)
