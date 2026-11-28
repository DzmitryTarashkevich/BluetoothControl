import AppKit

/// The system picker includes saved pairs and exposes its rows through a Cocoa binding.
/// Hide those rows at the view level so macOS still owns discovery, selection and pairing.
enum PairingDeviceList {
    @MainActor
    static func giveDeviceListMoreRoom(in window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        var frame = window.frame
        // AppKit can restore the previous frame when it creates a new picker.
        // Use a fixed starting height so opening the window again never grows it.
        let height = max(window.minSize.height, min(464, screen.visibleFrame.height - 24))
        guard height != frame.height else { return }
        frame.size.height = height
        window.setFrame(frame, display: false)
        window.center()
    }

    @MainActor
    static func hidePairedDevices(in view: NSView?) -> NSKeyValueObservation? {
        guard let view else { return nil }
        if let table = view as? NSTableView,
           let binding = table.infoForBinding(.content),
           let controller = binding[.observedObject] as? NSArrayController,
           binding[.observedKeyPath] as? String == "arrangedObjects" {
            table.allowsEmptySelection = true
            return controller.observe(\.arrangedObjects, options: [.initial]) { [weak table] _, _ in
                // Let the table's own binding apply the new row indexes first. Common modes
                // also run while the system picker is modal.
                RunLoop.main.perform(inModes: [.common]) { [weak table] in
                    MainActor.assumeIsolated {
                        guard let table,
                              let controller = table.infoForBinding(.content)?[.observedObject] as? NSArrayController,
                              let rows = controller.arrangedObjects as? [[String: Any]],
                              table.numberOfRows == rows.count else { return }
                        let hidden = rowsToHide(in: rows)
                        let shown = table.hiddenRowIndexes.subtracting(hidden)
                        for row in table.selectedRowIndexes.intersection(hidden) { table.deselectRow(row) }
                        if !shown.isEmpty { table.unhideRows(at: shown, withAnimation: []) }
                        let newlyHidden = hidden.subtracting(table.hiddenRowIndexes)
                        if !newlyHidden.isEmpty { table.hideRows(at: newlyHidden, withAnimation: []) }
                        if table.numberOfSelectedRows == 0 { table.window?.defaultButtonCell?.isEnabled = false }
                    }
                }
            }
        }
        for subview in view.subviews {
            if let observation = hidePairedDevices(in: subview) { return observation }
        }
        return nil
    }

    static func rowsToHide(in rows: [[String: Any]]) -> IndexSet {
        IndexSet(rows.indices.filter { rows[$0]["paired"] as? Bool == true && rows[$0]["pairing"] as? Bool != true })
    }
}
