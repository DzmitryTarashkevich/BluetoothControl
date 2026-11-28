import AppKit

struct AlignmentError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func captures(_ pattern: String, in text: String) throws -> [String] {
    let regex = try NSRegularExpression(pattern: pattern)
    return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
        Range(match.range(at: 1), in: text).map { String(text[$0]) }
    }
}

func inlineIconPaths(in readme: String) throws -> Set<String> {
    let pictures = try captures(#"((?:<sup>)?<picture>[\s\S]*?</picture>(?:</sup>)?)"#, in: readme)
    var paths: Set<String> = []
    for picture in pictures {
        let image = try captures(#"(<img\b[^>]*>)"#, in: picture).first ?? ""
        let width = try captures(#"\bwidth="(\d+)""#, in: image).first.flatMap(Int.init)
        guard let width, width <= 36 else { continue }
        guard image.contains(#"align="absmiddle""#), !picture.hasPrefix("<sup>") else {
            throw AlignmentError("Use align=\"absmiddle\" for each inline README icon.")
        }
        let variants = try captures(#"\b(?:src|srcset)="(docs/images/[^"\s]+\.png)""#, in: picture)
        guard variants.count == 2, variants.contains(where: { $0.hasSuffix("-light.png") }),
              variants.contains(where: { $0.hasSuffix("-dark.png") }) else {
            throw AlignmentError("Each inline README icon needs light and dark PNG variants.")
        }
        paths.formUnion(variants)
    }
    guard !paths.isEmpty else { throw AlignmentError("Found no inline README icons.") }
    return paths
}

func rowShift(for image: NSBitmapImageRep, path: String) throws -> Int {
    var visibleTop = image.pixelsHigh
    var visibleBottom = -1
    var alphaTop = image.pixelsHigh
    var alphaBottom = -1
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide {
            let alpha = image.colorAt(x: x, y: y)?.alphaComponent ?? 0
            if alpha > 0 {
                alphaTop = min(alphaTop, y)
                alphaBottom = max(alphaBottom, y)
            }
            if alpha > 0.1 {
                visibleTop = min(visibleTop, y)
                visibleBottom = max(visibleBottom, y)
            }
        }
    }
    guard visibleBottom >= visibleTop else { throw AlignmentError("No visible pixels in \(path).") }

    // CSS middle aligns to half the x-height. Raising the artwork by one sixteenth
    // of its canvas aligns its visible bounds with the surrounding README text.
    let targetCenter = Double(image.pixelsHigh) * 7 / 16
    let visibleCenter = Double(visibleTop + visibleBottom + 1) / 2
    let shift = Int((targetCenter - visibleCenter).rounded(.toNearestOrEven))
    guard alphaTop + shift >= 0, alphaBottom + shift < image.pixelsHigh else {
        throw AlignmentError("Alignment would clip pixels in \(path). Export with more padding.")
    }
    return shift
}

func validateIconColor(_ image: NSBitmapImageRep, path: String) throws {
    let expected = path.hasSuffix("-dark.png") ? 0xD6 : 0x79
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide {
            guard let pixel = image.colorAt(x: x, y: y), pixel.alphaComponent > 0.1 else { continue }
            guard let color = pixel.usingColorSpace(.sRGB) else {
                throw AlignmentError("Could not read the icon color in sRGB at \(path).")
            }
            // Compare the visible contribution to allow for rounding at antialiased edges.
            let channels = [color.redComponent, color.greenComponent, color.blueComponent]
            let matchesPalette = channels.allSatisfy {
                abs($0 * 255 - CGFloat(expected)) * color.alphaComponent <= 2
            }
            guard matchesPalette else {
                let hex = String(format: "#%02X%02X%02X", expected, expected, expected)
                throw AlignmentError("\(path) uses a different icon color. Export with \(hex) in sRGB.")
            }
        }
    }
}

func pngChunks(_ data: Data, named name: String) -> Range<Int>? {
    let chunkType = Array(name.utf8)
    var result: Range<Int>?
    var offset = 8
    while data.count - offset >= 12 {
        let length = data[offset..<offset + 4].reduce(0) { ($0 << 8) | Int($1) }
        guard length <= data.count - offset - 12 else { return nil }
        let end = offset + length + 12
        if data[offset + 4..<offset + 8].elementsEqual(chunkType) {
            result = (result?.lowerBound ?? offset)..<end
        } else if result != nil {
            break
        }
        offset = end
    }
    return result
}

func replacingPixelData(in original: Data, with encoded: Data, path: String) throws -> Data {
    // AppKit can rewrite the color space when saving. Copy only the newly
    // compressed pixels to preserve the source's color and other metadata.
    guard let originalHeader = pngChunks(original, named: "IHDR"),
          let encodedHeader = pngChunks(encoded, named: "IHDR"),
          original[originalHeader] == encoded[encodedHeader],
          let originalPixels = pngChunks(original, named: "IDAT"),
          let encodedPixels = pngChunks(encoded, named: "IDAT") else {
        throw AlignmentError("Could not preserve the original PNG format at \(path).")
    }
    var output = original
    output.replaceSubrange(originalPixels, with: encoded[encodedPixels])
    return output
}

func alignIcons(write: Bool) throws {
    let readme = try String(contentsOfFile: "README.md", encoding: .utf8)
    let paths = try inlineIconPaths(in: readme).sorted()
    for path in paths {
        let url = URL(fileURLWithPath: path)
        let original = try Data(contentsOf: url)
        guard let image = NSBitmapImageRep(data: original),
              image.hasAlpha, !image.isPlanar, let pixels = image.bitmapData else {
            throw AlignmentError("Expected a PNG with transparency at \(path).")
        }
        let shift = try rowShift(for: image, path: path)
        try validateIconColor(image, path: path)
        guard shift != 0 else { continue }
        guard write else { throw AlignmentError("\(path) needs a \(shift)-row adjustment. Run with --write.") }

        let stride = image.bytesPerRow
        let movedBytes = abs(shift) * stride
        let keptBytes = image.pixelsHigh * stride - movedBytes
        let source = pixels + max(0, -shift) * stride
        let destination = pixels + max(0, shift) * stride
        memmove(destination, source, keptBytes)
        memset(shift > 0 ? pixels : pixels + keptBytes, 0, movedBytes)
        guard let png = image.representation(using: .png, properties: [:]) else {
            throw AlignmentError("Could not encode \(path).")
        }
        try replacingPixelData(in: original, with: png, path: path).write(to: url, options: .atomic)
    }
    print("Checked \(paths.count) inline README icon variants.")
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments == ["--check"] || arguments == ["--write"] else {
        throw AlignmentError("Usage: swift scripts/align-readme-icons.swift --check|--write")
    }
    try alignIcons(write: arguments == ["--write"])
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
