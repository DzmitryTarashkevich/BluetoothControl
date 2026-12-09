import AppKit

/// What the menu-bar icon conveys, highest priority first.
enum TrayState: CaseIterable {
    case unauthorized      // no Bluetooth permission: the app can't see or block anything
    case off               // controller powered off
    case blockedRecently   // a blocked auto-connect was just disconnected (transient)
    case lowBattery        // a connected device is at or below BatteryInfo.lowThreshold
    case connected         // at least one device connected
    case idle              // on, nothing connected

    func accessibilityDescription(connectedCount: Int, affectedDevices: [String] = []) -> String {
        let count = countSuffix(connectedCount)
        switch self {
        case .unauthorized:    return "Bluetooth Control — Bluetooth access not allowed"
        case .off:             return "Bluetooth Control — Bluetooth off"
        case .blockedRecently, .lowBattery:
            return "Bluetooth Control — " + warning(affectedDevices: affectedDevices) + count
        case .connected:       return "Bluetooth Control" + count
        case .idle:            return "Bluetooth Control — No devices connected"
        }
    }

    func toolTip(connectedCount: Int, affectedDevices: [String] = []) -> String {
        let count = countSuffix(connectedCount)
        switch self {
        case .unauthorized:    return "Bluetooth access not allowed — allow it in System Settings › Privacy & Security."
        case .off:             return "Bluetooth off"
        case .blockedRecently, .lowBattery:
            return warning(affectedDevices: affectedDevices) + count
        case .connected:       return "Bluetooth Control" + count
        case .idle:            return "Bluetooth Control — No devices connected"
        }
    }

    private func warning(affectedDevices: [String]) -> String {
        let status = self == .lowBattery ? "Low battery" : "Auto-connect blocked"
        return affectedDevices.isEmpty ? status : status + ": " + affectedDevices.joined(separator: ", ")
    }

    func affectedDevices(in connectedDevices: [BTDevice], lastBlockedName: String?) -> [String] {
        switch self {
        case .blockedRecently:
            return lastBlockedName.map { [$0] } ?? []
        case .lowBattery:
            return connectedDevices.compactMap { device -> String? in
                guard device.battery?.isLow == true, !device.name.isEmpty, device.name != device.address else { return nil }
                return device.name
            }
        default:
            return []
        }
    }

    fileprivate var baseAlpha: CGFloat { self == .off || self == .unauthorized ? 0.65 : 1 }

    private func countSuffix(_ count: Int) -> String {
        guard count > 0 else { return "" }
        return " — \(count) device\(count == 1 ? "" : "s") connected"
    }
}

enum TraySettingsPreview {
    static let states: [TrayState] = [.connected, .lowBattery, .blockedRecently, .off, .unauthorized, .idle]
    static func next(after state: TrayState) -> TrayState {
        guard let index = states.firstIndex(of: state) else { return states[0] }
        return states[(index + 1) % states.count]
    }
}

enum TrayIndicator: Hashable {
    case count(Int)
    case symbol(String)
    case none
}

/// Compose the system Bluetooth glyph with the hand and align the indicators.
@MainActor
enum TrayIcon {
    private static let height: CGFloat = 17
    // The hand is cropped from this rectangle in the 644 × 589px source artwork.
    private static let handSource = NSRect(x: 370, y: 0, width: 274, height: 259)
    private static let artworkHeight: CGFloat = 589
    static let indicatorHeight: CGFloat = 7

    private static let bluetoothGlyph = NSImage(named: NSImage.bluetoothTemplateName)?
        .withSymbolConfiguration(.init(pointSize: 11, weight: .bold))

    static func indicatorOriginX(handCenter: CGFloat, indicatorWidth: CGFloat, minimumX: CGFloat) -> CGFloat {
        max(handCenter - indicatorWidth / 2, minimumX)
    }

    private struct HandArtwork {
        let image: NSImage
        // Visible bounds as fractions of the source image width.
        let visibleLeft: CGFloat
        let visibleRight: CGFloat
        var visibleCenter: CGFloat { (visibleLeft + visibleRight) / 2 }
    }

    private static let handArtwork: HandArtwork? = {
        guard let url = Bundle.main.url(forResource: "trayHand", withExtension: "png"),
              let image = NSImage(contentsOf: url),
              let data = try? Data(contentsOf: url),
              let bitmap = NSBitmapImageRep(data: data) else { return nil }
        var left = bitmap.pixelsWide, right = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                left = min(left, x)
                right = max(right, x)
            }
        }
        guard right >= left else { return nil }
        return HandArtwork(image: image,
                           visibleLeft: CGFloat(left) / CGFloat(bitmap.pixelsWide),
                           visibleRight: CGFloat(right + 1) / CGFloat(bitmap.pixelsWide))
    }()

    static func alignedOrigin(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }

    @MainActor private struct IndicatorDrawing {
        let indicator: TrayIndicator
        let bounds: NSRect
        let size: NSSize

        func draw(in rect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            context.clip(to: rect)
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / bounds.width, y: rect.height / bounds.height)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            TrayIcon.drawIndicatorSource(indicator)
            context.restoreGState()
        }
    }

    private struct InkBounds {
        // Pixel edges relative to the pixel-aligned drawing origin.
        let left: Int
        let right: Int
        let opticalCenter: CGFloat
    }

    private struct IndicatorInkKey: Hashable {
        let indicator: TrayIndicator
        let scale: Int
        let quarterPixelPhase: Int
    }

    private struct HandInkKey: Hashable {
        let scale: Int
        let dimmed: Bool
        let originPixel: Int
    }

    private static var indicatorInkCache: [IndicatorInkKey: InkBounds] = [:]
    private static var handInkCache: [HandInkKey: InkBounds] = [:]

    /// Measure the actual painted pixels at the destination density. The bitmap
    /// is used only for layout; the final glyphs are still drawn as vector artwork.
    private static func inkBounds(size: NSSize, scale: Int, originX: CGFloat = 4,
                                  draw: (NSRect) -> Void) -> InkBounds? {
        let padding = 4
        let width = Int(ceil(originX + size.width)) + padding
        let height = Int(ceil(size.height)) + padding * 2
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width * scale,
                    pixelsHigh: height * scale, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        bitmap.size = NSSize(width: width, height: height)
        guard let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        draw(NSRect(origin: NSPoint(x: originX, y: CGFloat(padding)), size: size))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        var left = bitmap.pixelsWide, right = -1
        var opacity: CGFloat = 0
        var weightedX: CGFloat = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                guard alpha > 0.05 else { continue }
                left = min(left, x)
                right = max(right, x)
                opacity += alpha
                weightedX += (CGFloat(x) + 0.5) * alpha
            }
        }
        guard right >= left, opacity > 0 else { return nil }
        // The integer anchor is stable for both the aligned and half-pixel phase.
        let originPixel = Int((originX * CGFloat(scale)).rounded(.down))
        return InkBounds(left: left - originPixel, right: right + 1 - originPixel,
                         opticalCenter: weightedX / opacity - CGFloat(originPixel))
    }

    private static func indicatorInk(_ drawing: IndicatorDrawing, scale: Int,
                                     quarterPixelPhase: Int) -> InkBounds? {
        let key = IndicatorInkKey(indicator: drawing.indicator, scale: scale,
                                  quarterPixelPhase: quarterPixelPhase)
        if let bounds = indicatorInkCache[key] { return bounds }
        let origin = 4 + CGFloat(quarterPixelPhase) / (4 * CGFloat(scale))
        guard let bounds = inkBounds(size: drawing.size, scale: scale, originX: origin,
                                     draw: { drawing.draw(in: $0) }) else { return nil }
        // Device counts are dynamic; keep the cache bounded even for unusual values.
        if indicatorInkCache.count >= 128 { indicatorInkCache.removeAll() }
        indicatorInkCache[key] = bounds
        return bounds
    }

    private static func handInk(_ hand: HandArtwork, size: NSSize, scale: Int,
                                originX: CGFloat, dimmed: Bool) -> InkBounds? {
        let key = HandInkKey(scale: scale, dimmed: dimmed,
                             originPixel: Int((originX * CGFloat(scale)).rounded()))
        if let bounds = handInkCache[key] { return bounds }
        guard let bounds = inkBounds(size: size, scale: scale, originX: originX, draw: {
            hand.image.draw(in: $0, from: .zero, operation: .sourceOver, fraction: dimmed ? 0.65 : 1)
        }) else { return nil }
        handInkCache[key] = bounds
        return bounds
    }

    /// Return the nearest pixel-aligned origin that centers the visible indicator
    /// over the visible hand without allowing its left edge to cross the hand.
    static func indicatorPixelOrigin(handLeft: Int, handRight: Int, markLeft: Int, markRight: Int) -> Int {
        let centered = (Double(handLeft + handRight - markLeft - markRight) / 2).rounded()
        return max(Int(centered), handLeft - markLeft)
    }

    static func indicatorPixelPlacement(handLeft: Int, handRight: Int,
        candidates: [(left: Int, right: Int, phase: CGFloat, opticalCenter: CGFloat)]) -> CGFloat? {
        var best: (x: CGFloat, error: Int, opticalError: CGFloat)?
        for candidate in candidates {
            let ideal = CGFloat(handLeft + handRight - candidate.left - candidate.right) / 2
            // Compositing the complete template at a fractional screen position can
            // spread an edge across one device pixel. Keep a pixel of clearance for
            // indicators that are too wide to be centered above the hand.
            let clearance = candidate.right - candidate.left > handRight - handLeft ? 1 : 0
            let minimum = handLeft - candidate.left + clearance
            for rounded in [ideal.rounded(.down), ideal.rounded(.up)] {
                let pixel = max(Int(rounded), minimum)
                let x = CGFloat(pixel) + candidate.phase
                let error = abs(2 * pixel + candidate.left + candidate.right - handLeft - handRight)
                let opticalError = abs(CGFloat(pixel) + candidate.opticalCenter -
                                       CGFloat(handLeft + handRight) / 2)
                if let current = best,
                   current.error < error || (current.error == error && current.opticalError <= opticalError) {
                    continue
                }
                best = (x, error, opticalError)
            }
        }
        return best?.x
    }

    private static func indicatorDeviceX(_ drawing: IndicatorDrawing, scale: Int,
                                         handLeft: Int, handRight: Int) -> CGFloat? {
        var candidates: [(left: Int, right: Int, phase: CGFloat, opticalCenter: CGFloat)] = []
        // A half-pixel or quarter-pixel placement can align visible contours when
        // their pixel widths have different parity. Prefer the sharp pixel-aligned
        // placement when multiple phases produce the same result.
        for phase in 0..<4 {
            guard let bounds = indicatorInk(drawing, scale: scale, quarterPixelPhase: phase) else { continue }
            candidates.append((bounds.left, bounds.right, CGFloat(phase) / 4, bounds.opticalCenter))
        }
        return indicatorPixelPlacement(handLeft: handLeft, handRight: handRight, candidates: candidates)
    }

    private static func drawIndicatorSource(_ indicator: TrayIndicator) {
        switch indicator {
        case .none: break
        case .count(let n):
            (String(n) as NSString).draw(at: NSPoint(x: 1, y: 1), withAttributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .bold), .foregroundColor: NSColor.black])
        case .symbol(let name):
            if let glyph = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 9,
                                                weight: (name == "exclamationmark" || name == "nosign") ? .black : .bold)) {
                let factor = min(14 / max(glyph.size.width, 1), 14 / max(glyph.size.height, 1))
                glyph.draw(in: NSRect(x: 1, y: 1, width: glyph.size.width * factor,
                                      height: glyph.size.height * factor),
                           from: .zero, operation: .sourceOver, fraction: 1)
            }
        }
    }

    // Measure contours for layout; draw the original symbol or text directly into
    // the final image rather than scaling an intermediate rendered image.
    private static func indicatorDrawing(_ indicator: TrayIndicator) -> IndicatorDrawing? {
        guard indicator != .none else { return nil }
        let sourceSize = NSSize(width: 32, height: 16)
        let source = NSImage(size: sourceSize, flipped: false) { _ in
            drawIndicatorSource(indicator)
            return true
        }
        let scale: CGFloat = 4
        let pixelWidth = 128, pixelHeight = 64
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelHeight,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        bitmap.size = sourceSize
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: scale, y: scale)
        source.draw(in: NSRect(origin: .zero, size: sourceSize))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        var left = pixelWidth, right = -1, top = pixelHeight, bottom = -1
        for y in 0..<pixelHeight {
            for x in 0..<pixelWidth where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return nil }
        let bounds = NSRect(x: CGFloat(left) / scale, y: CGFloat(pixelHeight - bottom - 1) / scale,
                            width: CGFloat(right-left+1) / scale, height: CGFloat(bottom-top+1) / scale)
        let size = NSSize(width: indicatorHeight * bounds.width / bounds.height, height: indicatorHeight)
        return IndicatorDrawing(indicator: indicator, bounds: bounds, size: size)
    }

    static func indicatorArtwork(_ indicator: TrayIndicator) -> NSImage? {
        guard let drawing = indicatorDrawing(indicator) else { return nil }
        return NSImage(size: drawing.size, flipped: false) { _ in
            drawing.draw(in: NSRect(origin: .zero, size: drawing.size))
            return true
        }
    }

    static func indicator(for state: TrayState, connectedCount: Int) -> TrayIndicator {
        switch state {
        case .unauthorized:    return .symbol("exclamationmark")
        case .off, .idle:      return .none
        case .blockedRecently: return .symbol("nosign")
        case .lowBattery:      return .symbol("battery.25percent")
        case .connected:
            let count = max(0, connectedCount)
            return count > 0 ? .count(count) : .none
        }
    }

    private static func drawUpdateArrow(center: CGFloat, bottom: CGFloat, width: CGFloat) {
        let halfWidth = width / 2
        let stemHalfWidth = width / 5
        let shoulder = bottom + 3.2
        let stemBottom = bottom + 0.75
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: center, y: bottom + 7))
        arrow.line(to: NSPoint(x: center + halfWidth, y: shoulder))
        arrow.line(to: NSPoint(x: center + stemHalfWidth, y: shoulder))
        arrow.line(to: NSPoint(x: center + stemHalfWidth, y: stemBottom))
        arrow.line(to: NSPoint(x: center - stemHalfWidth, y: stemBottom))
        arrow.line(to: NSPoint(x: center - stemHalfWidth, y: shoulder))
        arrow.line(to: NSPoint(x: center - halfWidth, y: shoulder))
        arrow.close()
        NSColor.black.setFill()
        arrow.fill()
    }

    static func image(for state: TrayState, connectedCount: Int, dynamic: Bool, updateAvailable: Bool = false) -> NSImage? {
        guard let (base, hasArtwork) = baseImage() else { return nil }
        let glyph = hasArtwork ? bluetoothGlyph : nil
        let hand = handArtwork
        let canvasHeight: CGFloat = 19
        let mark = dynamic ? indicatorDrawing(indicator(for: state, connectedCount: max(0, connectedCount))) : nil
        let handX = height * handSource.minX / artworkHeight
        let handWidth = height * handSource.width / artworkHeight
        let handCenter = handX + handWidth * (hand?.visibleCenter ?? 0.5)
        let minimumX = handX + handWidth * (hand?.visibleLeft ?? 0)
        let initialMarkX = mark.map { indicatorOriginX(handCenter: handCenter, indicatorWidth: $0.size.width,
                                                       minimumX: minimumX) } ?? 0
        // Allow for pixel-grid adjustment of both the hand and the indicator.
        let width = mark.map { max(base.size.width, ceil(initialMarkX + $0.size.width + 1)) } ?? base.size.width
        let image = NSImage(size: NSSize(width: width, height: canvasHeight), flipped: false) { _ in
            let alpha = dynamic ? state.baseAlpha : 1
            var actualHandX = handX
            if let glyph, let context = NSGraphicsContext.current?.cgContext {
                if let hand {
                    let handOrigin = context.convertToDeviceSpace(CGPoint(x: handX, y: 0))
                    let alignedHandOrigin = context.convertToUserSpace(
                        CGPoint(x: handOrigin.x.rounded(), y: handOrigin.y.rounded()))
                    actualHandX = alignedHandOrigin.x
                    if updateAvailable {
                        // Keep the hand's footprint and the same anchor for the indicators above it.
                        Self.drawUpdateArrow(center: alignedHandOrigin.x + handWidth * hand.visibleCenter,
                                             bottom: alignedHandOrigin.y,
                                             width: handWidth * (hand.visibleRight - hand.visibleLeft))
                    } else {
                        hand.image.draw(in: NSRect(x: alignedHandOrigin.x, y: alignedHandOrigin.y,
                                             width: handWidth,
                                             height: height * handSource.height / artworkHeight),
                                  from: .zero, operation: .sourceOver, fraction: alpha)
                    }
                } else {
                    context.saveGState()
                    context.clip(to: CGRect(x: height * handSource.minX / artworkHeight, y: 0,
                                            width: base.size.width, height: height))
                    base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: height),
                              from: .zero, operation: .sourceOver, fraction: alpha)
                    context.restoreGState()
                }
                glyph.draw(in: NSRect(origin: NSPoint(x: -2.5, y: 0.5), size: glyph.size),
                           from: .zero, operation: .sourceOver, fraction: alpha)
            } else {
                base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: height),
                          from: .zero, operation: .sourceOver, fraction: alpha)
            }
            if let mark {
                let center = actualHandX + handWidth * (hand?.visibleCenter ?? 0.5)
                let leftEdge = actualHandX + handWidth * (hand?.visibleLeft ?? 0)
                var origin = NSPoint(x: indicatorOriginX(handCenter: center, indicatorWidth: mark.size.width,
                                                        minimumX: leftEdge), y: canvasHeight - indicatorHeight)
                if let cg = NSGraphicsContext.current?.cgContext {
                    let zero = cg.convertToDeviceSpace(CGPoint.zero)
                    let unit = cg.convertToDeviceSpace(CGPoint(x: 1, y: 0))
                    let scale = Int(abs(unit.x - zero.x).rounded())
                    let deviceY = cg.convertToDeviceSpace(origin).y.rounded()
                    if let hand, glyph != nil, (1...3).contains(scale),
                       let handBounds = handInk(hand, size: NSSize(width: handWidth,
                           height: height * handSource.height / artworkHeight), scale: scale,
                           originX: actualHandX, dimmed: alpha < 1) {
                        let handDeviceX = Int(cg.convertToDeviceSpace(CGPoint(x: actualHandX, y: 0)).x.rounded())
                        if let markDeviceX = indicatorDeviceX(mark, scale: scale,
                            handLeft: handDeviceX + handBounds.left, handRight: handDeviceX + handBounds.right) {
                            origin = cg.convertToUserSpace(CGPoint(x: markDeviceX, y: deviceY))
                        }
                    } else {
                        let device = cg.convertToDeviceSpace(origin)
                        origin = cg.convertToUserSpace(CGPoint(x: device.x.rounded(), y: deviceY))
                    }
                }
                mark.draw(in: NSRect(x: origin.x, y: origin.y,
                                     width: mark.size.width, height: indicatorHeight))
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = dynamic ? state.accessibilityDescription(connectedCount: connectedCount) : "Bluetooth Control"
        return image
    }

    /// Combine the AppKit Bluetooth template with the hand in the bundled artwork.
    /// The bundled artwork is also the fallback when the AppKit image is unavailable.
    private static func baseImage() -> (NSImage, Bool)? {
        let reps: [NSImageRep] = ["trayTemplate", "trayTemplate@2x", "trayTemplate@3x"]
            .compactMap { Bundle.main.url(forResource: $0, withExtension: "png") }
            .compactMap { NSImage(contentsOf: $0)?.representations.first }

        if let first = reps.first {
            let image = NSImage()
            let aspect = CGFloat(first.pixelsWide) / CGFloat(first.pixelsHigh)
            let logicalSize = NSSize(width: height * aspect, height: height)
            reps.forEach { $0.size = logicalSize; image.addRepresentation($0) }
            image.size = logicalSize
            image.isTemplate = true
            return (image, true)
        }

        let symbol = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right",
                             accessibilityDescription: "Bluetooth Control")
        symbol?.size = NSSize(width: height, height: height)
        symbol?.isTemplate = true
        return symbol.map { ($0, false) }
    }
}
