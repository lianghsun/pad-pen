import AppKit

/// Drawing-tablet mode: turns pen samples from the tablet into the same events a Wacom tablet
/// sends (tablet proximity + mouse events carrying pressure), so drawing apps and PowerPoint's
/// slide-show pen receive real pen input that they draw and save themselves.
/// Posting events needs the Accessibility permission.
final class VirtualTablet {
    private let src = CGEventSource(stateID: .hidSystemState)
    private let deviceID: Int64 = 0x51
    private var inProximity = false
    private var eraser = false
    private var down = false
    private var last = CGPoint.zero
    /// Normalized (0..1, top-left origin) → global CG coordinates on `screen`.
    var screen: () -> NSScreen

    init(screen: @escaping () -> NSScreen) { self.screen = screen }

    private func global(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let f = screen().frame
        let primaryH = NSScreen.screens.first?.frame.height ?? f.height
        let cx = min(max(x, 0), 0.9999), cy = min(max(y, 0), 0.9999)
        return CGPoint(x: f.minX + cx * f.width, y: (primaryH - f.maxY) + cy * f.height)
    }

    private func proximity(_ enter: Bool) {
        guard let e = CGEvent(source: src) else { return }
        e.type = .tabletProximity
        e.setIntegerValueField(.tabletProximityEventVendorID, value: 0x056A)
        e.setIntegerValueField(.tabletProximityEventTabletID, value: 1)
        e.setIntegerValueField(.tabletProximityEventPointerID, value: 1)
        e.setIntegerValueField(.tabletProximityEventDeviceID, value: deviceID)
        e.setIntegerValueField(.tabletProximityEventSystemTabletID, value: 1)
        e.setIntegerValueField(.tabletProximityEventVendorPointerType, value: eraser ? 0x080A : 0x0802)
        e.setIntegerValueField(.tabletProximityEventPointerType, value: eraser ? 3 : 1)  // NSPointingDeviceType pen / eraser
        // device id, abs x, abs y, buttons, pressure
        e.setIntegerValueField(.tabletProximityEventCapabilityMask, value: 0x0001 | 0x0002 | 0x0004 | 0x0040 | 0x0400)
        e.setIntegerValueField(.tabletProximityEventEnterProximity, value: enter ? 1 : 0)
        e.post(tap: .cghidEventTap)
        inProximity = enter
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, pressure: Double) {
        guard let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
        e.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
        e.setDoubleValueField(.mouseEventPressure, value: pressure)
        e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
        e.setIntegerValueField(.tabletEventDeviceID, value: deviceID)
        e.setIntegerValueField(.tabletEventPointX, value: Int64(p.x * 10))
        e.setIntegerValueField(.tabletEventPointY, value: Int64(p.y * 10))
        e.setIntegerValueField(.tabletEventPointButtons, value: down ? 1 : 0)
        if type == .leftMouseDown || type == .leftMouseUp { e.setIntegerValueField(.mouseEventClickState, value: 1) }
        e.post(tap: .cghidEventTap)
    }

    private func enter(eraser er: Bool) {
        if inProximity && eraser != er { proximity(false) }
        eraser = er
        if !inProximity { proximity(true) }
    }

    func begin(_ x: CGFloat, _ y: CGFloat, _ p: CGFloat, eraser er: Bool) {
        enter(eraser: er)
        last = global(x, y)
        mouse(.mouseMoved, last, pressure: 0)
        down = true
        mouse(.leftMouseDown, last, pressure: Double(max(p, 0.05)))
    }

    func move(_ x: CGFloat, _ y: CGFloat, _ p: CGFloat) {
        guard down else { return }
        last = global(x, y)
        mouse(.leftMouseDragged, last, pressure: Double(max(p, 0.05)))
    }

    func end() {
        guard down else { return }
        down = false
        mouse(.leftMouseUp, last, pressure: 0)
    }

    func hover(_ x: CGFloat, _ y: CGFloat) {
        if x < 0 { if inProximity && !down { proximity(false) }; return }
        guard !down else { return }
        enter(eraser: false)
        last = global(x, y)
        mouse(.mouseMoved, last, pressure: 0)
    }

    func reset() { end(); if inProximity { proximity(false) } }
}
