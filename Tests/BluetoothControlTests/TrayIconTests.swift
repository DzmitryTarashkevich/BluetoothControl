import AppKit
import Testing
@testable import BluetoothControl

@MainActor
struct TrayIconTests {
    @Test func settingsPreviewCyclesOnlyThroughUsefulExamples() {
        #expect(TraySettingsPreview.states == [.connected, .lowBattery, .blockedRecently, .off, .unauthorized, .idle])
        #expect(TraySettingsPreview.next(after: .connected) == .lowBattery)
        #expect(TraySettingsPreview.next(after: .lowBattery) == .blockedRecently)
        #expect(TraySettingsPreview.next(after: .blockedRecently) == .off)
        #expect(TraySettingsPreview.next(after: .off) == .unauthorized)
        #expect(TraySettingsPreview.next(after: .unauthorized) == .idle)
        #expect(TraySettingsPreview.next(after: .idle) == .connected)
    }

    @Test func exclamationIndicatorHasReadableStrokeWidth() throws {
        let mark = try #require(TrayIcon.indicatorArtwork(.symbol("exclamationmark")))
        #expect(mark.size.width >= 2)
        #expect(mark.size.height == TrayIcon.indicatorHeight)
    }
    @Test func indicatorOriginAlignsToDisplayPixels() {
        #expect(TrayIcon.alignedOrigin(13.48, scale: 2) == 13.5)
        #expect(TrayIcon.alignedOrigin(13.48, scale: 1) == 13)
    }

    @Test func indicatorsCenterOverHandWithoutCrossingItsLeftEdge() throws {
        let handCenter: CGFloat = 15
        let minimumX: CGFloat = 11
        for indicator in [TrayIndicator.count(2), .count(12), .symbol("battery.25percent"),
                          .symbol("nosign"), .symbol("exclamationmark")] {
            let width = try #require(TrayIcon.indicatorArtwork(indicator)).size.width
            for scale: CGFloat in [1, 2, 3] {
                let edge = (minimumX * scale).rounded(.up) / scale
                let x = TrayIcon.indicatorOriginX(handCenter: handCenter, indicatorWidth: width, minimumX: edge)
                let aligned = TrayIcon.alignedOrigin(x, scale: scale)
                #expect(aligned >= minimumX)
                if handCenter - width / 2 >= edge {
                    #expect(abs(aligned + width / 2 - handCenter) <= 0.5 / scale + 0.001)
                } else {
                    #expect(aligned == edge)
                }
            }
        }
    }

    @Test func pixelPlacementCentersVisibleInkAndKeepsTheHandBoundary() throws {
        // The shifted phase has an odd visible width, so it can exactly share
        // the center of the odd-width hand without blurring every indicator.
        let centered = try #require(TrayIcon.indicatorPixelPlacement(handLeft: 22, handRight: 37,
            candidates: [(left: 0, right: 4, phase: 0, opticalCenter: 2),
                         (left: 0, right: 5, phase: 0.5, opticalCenter: 2.5)]))
        #expect(centered == 27.5)

        // When pixel-width parity prevents an exact bounding-box center, select
        // the phase whose visible ink is optically closest to the hand's center.
        let halfPixel = try #require(TrayIcon.indicatorPixelPlacement(handLeft: 22, handRight: 37,
            candidates: [(left: 0, right: 4, phase: 0, opticalCenter: 2),
                         (left: 0, right: 4, phase: 0.5, opticalCenter: 2.5)]))
        #expect(halfPixel == 27.5)

        // A wide indicator cannot share that center without crossing the hand.
        // Reserve one device pixel for antialiasing when the final template is composited.
        let wide = try #require(TrayIcon.indicatorPixelPlacement(handLeft: 22, handRight: 37,
            candidates: [(left: 0, right: 25, phase: 0, opticalCenter: 12.5)]))
        #expect(wide == 23)
    }
    @Test func visibleIndicatorArtworkHasConsistentHeight() throws {
        var visibleHeights: [Int] = []
        for indicator in [TrayIndicator.count(2), .symbol("battery.25percent"), .symbol("nosign"), .symbol("exclamationmark")] {
            let artwork = try #require(TrayIcon.indicatorArtwork(indicator))
            #expect(artwork.size.height == TrayIcon.indicatorHeight)
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 40,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = NSSize(width: 40, height: 10)
            let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context.cgContext.scaleBy(x: 4, y: 4)
            artwork.draw(in: NSRect(x: 0, y: 0, width: artwork.size.width, height: artwork.size.height))
            context.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            let rows = (0..<40).filter { y in
                (0..<160).contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 }
            }
            visibleHeights.append((rows.last ?? 0) - (rows.first ?? 0) + 1)
        }
        #expect((visibleHeights.max() ?? 0) - (visibleHeights.min() ?? 0) <= 2)
        let battery = try #require(TrayIcon.indicatorArtwork(.symbol("battery.25percent")))
        #expect(battery.size.width > battery.size.height)
        let icon = try #require(TrayIcon.image(for: .connected, connectedCount: 2, dynamic: true))
        #expect(icon.size.height == 19)
    }
    @Test func oneIndicatorIsChosenForEachTrayState() {
        #expect(TrayIcon.indicator(for: .connected, connectedCount: 2) == .count(2))
        #expect(TrayIcon.indicator(for: .connected, connectedCount: 0) == .none)
        #expect(TrayIcon.indicator(for: .blockedRecently, connectedCount: 2) == .symbol("nosign"))
        #expect(TrayIcon.indicator(for: .lowBattery, connectedCount: 2) == .symbol("battery.25percent"))
        #expect(TrayIcon.indicator(for: .unauthorized, connectedCount: 2) == .symbol("exclamationmark"))
        #expect(TrayIcon.indicator(for: .off, connectedCount: 2) == .none)
        #expect(TrayIcon.indicator(for: .idle, connectedCount: 0) == .none)
    }

    @Test func doubleDigitCountExpandsToAvoidClipping() throws {
        let one = try #require(TrayIcon.image(for: .connected, connectedCount: 1, dynamic: true))
        let many = try #require(TrayIcon.image(for: .connected, connectedCount: 12, dynamic: true))
        #expect(many.size.width > one.size.width)
    }

    @Test func warningIndicatorReplacesCountWithoutChangingWidthByCount() throws {
        let blockedOne = try #require(TrayIcon.image(for: .blockedRecently, connectedCount: 1, dynamic: true))
        let blockedMany = try #require(TrayIcon.image(for: .blockedRecently, connectedCount: 12, dynamic: true))
        let batteryOne = try #require(TrayIcon.image(for: .lowBattery, connectedCount: 1, dynamic: true))
        let batteryMany = try #require(TrayIcon.image(for: .lowBattery, connectedCount: 12, dynamic: true))

        #expect(blockedOne.size == blockedMany.size)
        #expect(batteryOne.size == batteryMany.size)
        #expect(TrayState.blockedRecently.toolTip(connectedCount: 2)
                == "Auto-connect blocked — 2 devices connected")
        #expect(TrayState.lowBattery.accessibilityDescription(connectedCount: 1)
                == "Bluetooth Control — Low battery — 1 device connected")
    }

    @Test func warningsNameAllAffectedDevicesAndKeepTheTotalConnectionCount() {
        let devices = ["AirPods", "Magic Mouse", "Keyboard"]
        #expect(TrayState.lowBattery.toolTip(connectedCount: 4, affectedDevices: devices)
                == "Low battery: AirPods, Magic Mouse, Keyboard — 4 devices connected")
        #expect(TrayState.lowBattery.accessibilityDescription(connectedCount: 4, affectedDevices: devices)
                == "Bluetooth Control — Low battery: AirPods, Magic Mouse, Keyboard — 4 devices connected")
        #expect(TrayState.blockedRecently.toolTip(connectedCount: 0, affectedDevices: ["Headphones"])
                == "Auto-connect blocked: Headphones")
        #expect(TrayState.idle.toolTip(connectedCount: 0) == "Bluetooth Control — No devices connected")
    }

    @Test func bluetoothOffIconIsDimmerButReadable() throws {
        func opacity(_ state: TrayState) throws -> CGFloat {
            let image = try #require(TrayIcon.image(for: state, connectedCount: 0, dynamic: true))
            let data = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            return (0..<bitmap.pixelsHigh).reduce(CGFloat.zero) { sum, y in
                sum + (0..<bitmap.pixelsWide).reduce(CGFloat.zero) { $0 + (bitmap.colorAt(x: $1, y: y)?.alphaComponent ?? 0) }
            }
        }
        let ratio = try opacity(.off) / opacity(.idle)
        #expect(ratio > 0.5 && ratio < 0.85)
    }

    @Test func bluetoothOffAndMissingPermissionHaveSameBaseOpacity() throws {
        func bitmap(_ state: TrayState) throws -> NSBitmapImageRep {
            let image = try #require(TrayIcon.image(for: state, connectedCount: 0, dynamic: true))
            let data = try #require(image.tiffRepresentation)
            return try #require(NSBitmapImageRep(data: data))
        }
        let off = try bitmap(.off)
        let unauthorized = try bitmap(.unauthorized)
        let width = min(off.pixelsWide, unauthorized.pixelsWide) / 2
        var opacity: CGFloat = 0
        var difference: CGFloat = 0
        for y in 0..<min(off.pixelsHigh, unauthorized.pixelsHigh) {
            for x in 0..<width {
                let offAlpha = off.colorAt(x: x, y: y)?.alphaComponent ?? 0
                let unauthorizedAlpha = unauthorized.colorAt(x: x, y: y)?.alphaComponent ?? 0
                opacity += offAlpha
                difference += abs(offAlpha - unauthorizedAlpha)
            }
        }
        #expect(opacity > 0)
        #expect(difference < 0.01)
    }

    @Test func idleOffAndUnauthorizedIndicatorsHaveExpectedAppearance() throws {
        let idle = try #require(TrayIcon.image(for: .idle, connectedCount: 0, dynamic: true))
        let off = try #require(TrayIcon.image(for: .off, connectedCount: 0, dynamic: true))
        let unauthorized = try #require(TrayIcon.image(for: .unauthorized, connectedCount: 0, dynamic: true))

        #expect(idle.size == off.size)
        #expect(unauthorized.size.width >= idle.size.width)
    }

    @Test func disablingDynamicIconReturnsThePlainIconRegardlessOfStateAndCount() throws {
        let connected = try #require(TrayIcon.image(for: .connected, connectedCount: 1, dynamic: false))
        let blocked = try #require(TrayIcon.image(for: .blockedRecently, connectedCount: 12, dynamic: false))

        #expect(connected.size == blocked.size)
        #expect(connected.accessibilityDescription == "Bluetooth Control")
        #expect(blocked.accessibilityDescription == "Bluetooth Control")
    }
}
