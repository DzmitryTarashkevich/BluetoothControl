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

func rowShift(for images: [(image: NSBitmapImageRep, path: String)]) throws -> Int {
    guard let first = images.first else { throw AlignmentError("No icons to align.") }
    let height = first.image.pixelsHigh
    guard images.allSatisfy({ $0.image.pixelsHigh == height }) else {
        throw AlignmentError("Grouped icons need matching canvas heights.")
    }
    var visibleTop = height
    var visibleBottom = -1
    var alphaTop = height
    var alphaBottom = -1
    for (image, _) in images {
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
    }
    guard visibleBottom >= visibleTop else { throw AlignmentError("No visible pixels in \(first.path).") }

    // CSS middle aligns to half the x-height. Raising the artwork by one sixteenth
    // of its canvas aligns its visible bounds with the surrounding README text.
    let targetCenter = Double(height) * 7 / 16
    let visibleCenter = Double(visibleTop + visibleBottom + 1) / 2
    let shift = Int((targetCenter - visibleCenter).rounded(.toNearestOrEven))
    guard alphaTop + shift >= 0, alphaBottom + shift < height else {
        throw AlignmentError("Alignment would clip pixels in \(first.path). Export with more padding.")
    }
    return shift
}

func validateIconColor(_ image: NSBitmapImageRep, path: String) throws {
    let expected = path.hasSuffix("-dark.png") ? 0xCC : 0x66
    guard let source = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw AlignmentError("Could not read the icon color in sRGB at \(path).")
    }
    var pixels = [UInt8](repeating: 0, count: source.width * source.height * 4)
    try pixels.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: source.width, height: source.height,
                                     bitsPerComponent: 8, bytesPerRow: source.width * 4, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
            throw AlignmentError("Could not render the icon color in sRGB at \(path).")
        }
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
    }
    for offset in stride(from: 0, to: pixels.count, by: 4) {
        let alpha = CGFloat(pixels[offset + 3]) / 255
        guard alpha > 0.1 else { continue }
        // The sRGB bitmap is premultiplied, so compare the visible contribution.
        guard (0..<3).allSatisfy({ abs(CGFloat(pixels[offset + $0]) - CGFloat(expected) * alpha) <= 2 }) else {
            let hex = String(format: "#%02X%02X%02X", expected, expected, expected)
            throw AlignmentError("\(path) uses a different icon color. Export with \(hex) in sRGB.")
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

func statusIconPaths(in readme: String) throws -> [String] {
    guard let section = try captures(#"(?s)### [^\n]*Menu bar status[^\n]*\n(.*?)(?:\n### |\n## |\z)"#, in: readme).first else {
        throw AlignmentError("Could not find the Menu bar status examples in README.md.")
    }
    let paths = Set(try captures(#"\b(?:src|srcset)="(docs/images/readme-[^"\s]+\.png)""#, in: section)).sorted()
    guard !paths.isEmpty else { throw AlignmentError("Found no README status icons.") }
    return paths
}

/// Keep the Bluetooth glyph in the same column for every status example. The
/// indicator can change the total width, so centering each whole image is wrong.
func alignStatusIcons(write: Bool) throws {
    let readme = try String(contentsOfFile: "README.md", encoding: .utf8)
    let paths = try statusIconPaths(in: readme)

    func glyphLeft(in image: NSBitmapImageRep, path: String) throws -> Int {
        // The middle of the left half contains the Bluetooth glyph, away from
        // the indicator above and the hand below. Compare painted pixels rather
        // than the transparent image frame.
        let rows = (image.pixelsHigh * 3 / 10)..<(image.pixelsHigh * 6 / 10)
        for x in 0..<(image.pixelsWide / 2) {
            if rows.contains(where: { (image.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.1 }) { return x }
        }
        throw AlignmentError("No Bluetooth glyph found in \(path).")
    }

    func glyphTop(in image: NSBitmapImageRep, left: Int, path: String) throws -> Int {
        // Restrict the scan to the Bluetooth side of the icon so the status
        // indicator above it does not change the alignment reference.
        let columns = left..<min(image.pixelsWide, left + image.pixelsWide / 5)
        for y in 0..<image.pixelsHigh {
            if columns.contains(where: { (image.colorAt(x: $0, y: y)?.alphaComponent ?? 0) > 0.1 }) { return y }
        }
        throw AlignmentError("No Bluetooth glyph found in \(path).")
    }

    var reference: [String: (width: Int, height: Int, left: Int, top: Int)] = [:]
    for theme in ["light", "dark"] {
        let path = "docs/images/readme-idle-\(theme).png"
        guard paths.contains(path), let image = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: path))) else {
            throw AlignmentError("Missing reference status icon: \(path).")
        }
        let left = try glyphLeft(in: image, path: path)
        reference[theme] = (image.pixelsWide, image.pixelsHigh, left, try glyphTop(in: image, left: left, path: path))
    }
    for path in paths {
        let theme = path.hasSuffix("-light.png") ? "light" : "dark"
        let url = URL(fileURLWithPath: path)
        let original = try Data(contentsOf: url)
        guard let image = NSBitmapImageRep(data: original), image.hasAlpha, !image.isPlanar,
              image.bitsPerPixel == 32, let pixels = image.bitmapData, let target = reference[theme],
              image.pixelsWide == target.width, image.pixelsHigh == target.height else {
            throw AlignmentError("Expected a status PNG matching the reference canvas: \(path).")
        }
        let left = try glyphLeft(in: image, path: path)
        guard try glyphTop(in: image, left: left, path: path) == target.top else {
            throw AlignmentError("\(path) has a vertically misaligned Bluetooth glyph. Re-export its artwork.")
        }
        let shift = target.left - left
        guard shift != 0 else { continue }
        guard abs(shift) < image.pixelsWide else { throw AlignmentError("Invalid shift for \(path).") }
        let discarded = shift > 0 ? (image.pixelsWide - shift)..<image.pixelsWide : 0..<(-shift)
        for x in discarded {
            for y in 0..<image.pixelsHigh where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0 {
                throw AlignmentError("Aligning \(path) would clip visible pixels.")
            }
        }
        guard write else { throw AlignmentError("\(path) has a misaligned Bluetooth glyph (\(shift) pixels).") }
        let bytesPerPixel = image.bitsPerPixel / 8
        let movedBytes = abs(shift) * bytesPerPixel
        let keptBytes = image.pixelsWide * bytesPerPixel - movedBytes
        for y in 0..<image.pixelsHigh {
            let row = pixels + y * image.bytesPerRow
            memmove(row + max(0, shift) * bytesPerPixel, row + max(0, -shift) * bytesPerPixel, keptBytes)
            memset(shift > 0 ? row : row + keptBytes, 0, movedBytes)
        }
        guard let png = image.representation(using: .png, properties: [:]) else {
            throw AlignmentError("Could not encode \(path).")
        }
        try replacingPixelData(in: original, with: png, path: path).write(to: url, options: .atomic)
    }
    print("Checked Bluetooth alignment in \(paths.count) README status icon variants.")
}

func alignIcons(write: Bool) throws {
    let readme = try String(contentsOfFile: "README.md", encoding: .utf8)
    let paths = try inlineIconPaths(in: readme).sorted()
    let statusPaths = Set(try statusIconPaths(in: readme))
    let statusImages = try statusPaths.sorted().map { path -> (image: NSBitmapImageRep, path: String) in
        guard let image = NSBitmapImageRep(data: try Data(contentsOf: URL(fileURLWithPath: path))) else {
            throw AlignmentError("Could not read status icon \(path).")
        }
        return (image, path)
    }
    // Keep the Bluetooth glyph at one height in every state, including those
    // whose indicators add more artwork above it.
    let statusShift = try rowShift(for: statusImages)
    var pending: [(url: URL, data: Data)] = []
    for path in paths {
        let url = URL(fileURLWithPath: path)
        let original = try Data(contentsOf: url)
        guard let image = NSBitmapImageRep(data: original),
              image.hasAlpha, !image.isPlanar, let pixels = image.bitmapData else {
            throw AlignmentError("Expected a PNG with transparency at \(path).")
        }
        let shift = statusPaths.contains(path) ? statusShift : try rowShift(for: [(image, path)])
        // Drawing the color-check CGImage can cache the representation. Use a
        // separate bitmap so subsequent pixel moves are actually encoded.
        guard let colorImage = NSBitmapImageRep(data: original) else {
            throw AlignmentError("Could not read the icon color at \(path).")
        }
        try validateIconColor(colorImage, path: path)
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
        pending.append((url, try replacingPixelData(in: original, with: png, path: path)))
    }
    for item in pending { try item.data.write(to: item.url, options: .atomic) }
    print("Checked \(paths.count) inline README icon variants.")
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments {
    case ["--check"]: try alignIcons(write: false); try alignStatusIcons(write: false)
    case ["--write"]: try alignIcons(write: true); try alignStatusIcons(write: true)
    case ["--check-status"]: try alignStatusIcons(write: false)
    case ["--write-status"]: try alignStatusIcons(write: true)
    default: throw AlignmentError("Usage: swift scripts/align-readme-icons.swift --check|--write|--check-status|--write-status")
    }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
