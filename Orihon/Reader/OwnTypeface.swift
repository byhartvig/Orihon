import CoreText
import Observation
import UIKit
import UniformTypeIdentifiers

/// A typeface the reader has added from Files: one family, in the weights and slants there are files for. A new one takes its place.
@Observable
final class OwnTypeface {
    static let shared = OwnTypeface()
    static let kinds = ["ttf", "otf"].compactMap { UTType(filenameExtension: $0) }

    struct Face {
        let file: URL
        /// PostScript's name, which is how UIKit knows it.
        let name: String
        let family: String
        /// As in CSS. A file may have all of them.
        let weight: Int
        let hasAllWeights: Bool
        let isItalic: Bool
    }

    private(set) var faces: [Face] = []
    var family: String? { faces.first?.family }

    private static let folder = URL.applicationSupportDirectory.appending(path: "Orihon/Typeface")
    /// The web view asks for it by this name.
    static func file(_ name: String) -> URL { folder.appending(path: name) }

    private init() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        faces = files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(Self.face)
        faces.forEach { CTFontManagerRegisterFontsForURL($0.file as CFURL, .process, nil) }
    }

    /// False when none of the files is a typeface.
    func add(_ files: [URL]) -> Bool {
        var found: [(data: Data, face: Face)] = []
        for file in files {
            let isLent = file.startAccessingSecurityScopedResource()
            defer { if isLent { file.stopAccessingSecurityScopedResource() } }
            if let face = Self.face(file), let data = try? Data(contentsOf: file) { found.append((data, face)) }
        }
        // Files of more than one family can't be one typeface.
        guard let family = found.first?.face.family else { return false }
        faces.forEach { CTFontManagerUnregisterFontsForURL($0.file as CFURL, .process, nil) }
        try? FileManager.default.removeItem(at: Self.folder)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        faces = found.filter { $0.face.family == family }.enumerated().compactMap { index, new in
            // Another name each time, or the web view and iOS would go on with the one from before.
            let file = Self.file("\(index)-\(Int(Date.now.timeIntervalSince1970)).\(new.face.file.pathExtension.lowercased())")
            guard (try? new.data.write(to: file)) != nil else { return nil }
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            return Self.face(file)
        }
        return !faces.isEmpty
    }

    /// The one that is nearest to what is asked for.
    func uiFont(_ size: CGFloat, isBold: Bool) -> UIFont? {
        let wanted = isBold ? 600 : 400
        return faces.filter { !$0.isItalic }.min { abs($0.weight - wanted) < abs($1.weight - wanted) }.flatMap { UIFont(name: $0.name, size: size) }
    }

    /// What reader.js needs.
    var values: [[String: Any]] {
        faces.map { ["file": $0.file.lastPathComponent, "weight": $0.hasAllWeights ? "1 999" : "\($0.weight)", "style": $0.isItalic ? "italic" : "normal"] }
    }

    private static func face(_ file: URL) -> Face? {
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
        let traits = CTFontCopyTraits(font) as? [CFString: Any], weight = traits?[kCTFontWeightTrait] as? Double ?? 0
        let steps: [(Double, Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        let axes = CTFontCopyVariationAxes(font) as? [[CFString: Any]] ?? []
        return Face(
            file: file, name: CTFontCopyPostScriptName(font) as String, family: CTFontCopyFamilyName(font) as String,
            weight: steps.min { abs($0.0 - weight) < abs($1.0 - weight) }?.1 ?? 400,
            hasAllWeights: axes.contains { ($0[kCTFontVariationAxisIdentifierKey] as? NSNumber)?.intValue == 0x7767_6874 },
            isItalic: CTFontGetSymbolicTraits(font).contains(.traitItalic)
        )
    }
}
