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

enum TrayIndicator: Equatable {
    case count(Int)
    case symbol(String)
    case none
}

/// Draw the untouched artwork and align the visible indicator contours.
@MainActor
enum TrayIcon {
    private static let height: CGFloat = 17
    static let indicatorHeight: CGFloat = 7

    static func alignedOrigin(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        (value * scale).rounded() / scale
    }

    // Measure visible bounds at high resolution, then draw the original vector text or
    // symbol at the final size. The measurement bitmap is never used as the artwork.
    static func indicatorArtwork(_ indicator: TrayIndicator) -> NSImage? {
        guard indicator != .none else { return nil }
        let sourceSize = NSSize(width: 32, height: 16)
        let source = NSImage(size: sourceSize, flipped: false) { _ in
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
        return NSImage(size: size, flipped: false) { _ in
            source.draw(in: NSRect(origin: .zero, size: size), from: bounds,
                        operation: .sourceOver, fraction: 1)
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

    static func image(for state: TrayState, connectedCount: Int, dynamic: Bool) -> NSImage? {
        guard let base = baseImage() else { return nil }
        let canvasHeight: CGFloat = 19
        let mark = dynamic ? indicatorArtwork(indicator(for: state, connectedCount: max(0, connectedCount))) : nil
        let x = base.size.width * 0.77
        // Allow for up to half a point of pixel-grid adjustment on a 1x display.
        let width = mark.map { max(base.size.width, ceil(x + $0.size.width + 0.5)) } ?? base.size.width
        let image = NSImage(size: NSSize(width: width, height: canvasHeight), flipped: false) { _ in
            base.draw(in: NSRect(x: 0, y: 0, width: base.size.width, height: height),
                      from: .zero, operation: .sourceOver, fraction: dynamic ? state.baseAlpha : 1)
            if let mark {
                var origin = NSPoint(x: x, y: canvasHeight - indicatorHeight)
                if let cg = NSGraphicsContext.current?.cgContext {
                    let device = cg.convertToDeviceSpace(origin)
                    origin = cg.convertToUserSpace(CGPoint(x: device.x.rounded(), y: device.y.rounded()))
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

    /// Custom template PNGs from Resources (`trayTemplate.png` + `@2x`/`@3x`), kept at the
    /// glyph's natural aspect ratio, 17pt tall. Falls back to a system SF Symbol.
    private static func baseImage() -> NSImage? {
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
            return image
        }

        let symbol = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right",
                             accessibilityDescription: "Bluetooth Control")
        symbol?.size = NSSize(width: height, height: height)
        symbol?.isTemplate = true
        return symbol
    }
}
