// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics

/// Tự lướt bằng nút giữa kiểu Windows (bản tiếng Việt tự build).
/// Bấm nút giữa một lần: hiện dấu neo tại con trỏ; rê con trỏ ra xa dấu neo thì trang
/// tự lướt theo hướng đó, càng xa càng nhanh. Bấm phím chuột bất kỳ hoặc Esc để dừng.
/// Giữ nút giữa rồi kéo xa rồi nhả cũng dừng luôn (giống Windows).
final class MiddleAutoscrollService: ObservableObject {
    static let shared = MiddleAutoscrollService()

    static let enabledKey = "middleAutoscrollEnabled"
    static let speedKey = "middleAutoscrollSpeed"
    static let speedRange = 1...10
    static let defaultSpeed = 4

    /// Vùng chết quanh dấu neo (điểm): rê trong vùng này thì đứng yên.
    private static let deadZone: CGFloat = 12
    /// Kéo xa hơn chừng này khi đang giữ nút = chế độ giữ-kéo, nhả là dừng.
    private static let dragThreshold: CGFloat = 24
    private static let frameInterval: TimeInterval = 1.0 / 120.0

    @Published private(set) var isRunning = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var timer: Timer?
    private var anchorPanel: NSPanel?

    private var active = false
    private var anchor: CGPoint = .zero
    private var middleHeld = false
    private var movedWhileHeld = false
    private var carryY: Double = 0
    private var carryX: Double = 0
    private var lastFrame: TimeInterval = 0
    /// Nút chuột đã bị nuốt lúc nhấn: nuốt luôn lúc nhả cho khỏi lệch.
    private var swallowUp: Set<CGEventType> = []

    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    private var speed: Int {
        let raw = UserDefaults.standard.integer(forKey: Self.speedKey)
        return Self.speedRange.contains(raw) ? raw : Self.defaultSpeed
    }

    func syncWithPreferences() {
        if isEnabled { start() } else { suspend() }
    }

    func suspend() {
        stopScrolling()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        tap = nil
        runLoopSource = nil
        isRunning = false
    }

    private func start() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
            isRunning = true
            return
        }
        let types: [CGEventType] = [.otherMouseDown, .otherMouseUp, .otherMouseDragged,
                                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<MiddleAutoscrollService>.fromOpaque(userInfo).takeUnretainedValue()
                return service.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            // Chưa có quyền Trợ năng: thử lại khi người dùng bật lại công tắc.
            app_logWarning("Tự lướt nút giữa: không tạo được event tap (thiếu quyền Trợ năng?)")
            isRunning = false
            return
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    private func app_logWarning(_ message: String) {
        NSLog("%@", message)
    }

    // MARK: - Sự kiện

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Bỏ qua sự kiện do chính Vorssaint giả lập (vd. nhấp giữa bằng trackpad của app khác vẫn nhận).
        if event.getIntegerValueField(.eventSourceUserData) == ScrollWheelSupport.syntheticTag {
            return Unmanaged.passUnretained(event)
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)

        switch type {
        case .otherMouseDown where button == 2:
            if active {
                stopScrolling()
            } else if shouldAutoscroll(at: event.location) {
                startScrolling(at: event.location)
                middleHeld = true
                movedWhileHeld = false
            } else {
                // Bấm vào link / nút / tab / ô nhập: giữ nguyên nút giữa cũ.
                return Unmanaged.passUnretained(event)
            }
            swallowUp.insert(.otherMouseUp)
            return nil
        case .otherMouseDragged where button == 2 && active:
            if hypot(event.location.x - anchor.x, event.location.y - anchor.y) > Self.dragThreshold {
                movedWhileHeld = true
            }
            return nil
        case .otherMouseUp where button == 2:
            middleHeld = false
            if active && movedWhileHeld { stopScrolling() }
            if swallowUp.remove(.otherMouseUp) != nil { return nil }
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            if active {
                stopScrolling()
                swallowUp.insert(type == .leftMouseDown ? .leftMouseUp
                                 : type == .rightMouseDown ? .rightMouseUp : .otherMouseUp)
                return nil
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if swallowUp.remove(type) != nil { return nil }
        case .keyDown:
            if active {
                stopScrolling()
                // Esc chỉ để dừng, không gửi tiếp vào app.
                if event.getIntegerValueField(.keyboardEventKeycode) == 53 { return nil }
            }
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    // MARK: - Nhận biết chỗ bấm (qua Trợ năng)

    private let systemWide = AXUIElementCreateSystemWide()
    /// App đã được bật cây Trợ năng cho nội dung web (Chrome, Electron…).
    private var manualAccessibilityPIDs: Set<pid_t> = []
    /// Hỏi Trợ năng tối đa chừng này giây; quá thì coi như "không chắc".
    private static let axTimeout: Float = 0.12

    /// Bấm vào những thứ này thì giữ nút giữa cũ (mở link ở tab mới, đóng tab…).
    private static let clickableRoles: Set<String> = [
        "AXLink", "AXButton", "AXRadioButton", "AXCheckBox", "AXPopUpButton",
        "AXMenuButton", "AXMenuItem", "AXMenuBarItem", "AXTextField", "AXTextArea",
        "AXComboBox", "AXDisclosureTriangle", "AXIncrementor", "AXSlider", "AXTab",
    ]
    /// Chỉ tự lướt khi chỗ bấm nằm trong vùng cuộn được.
    private static let scrollRoles: Set<String> = ["AXScrollArea", "AXWebArea"]

    /// true = vùng trống trong vùng cuộn được -> tự lướt.
    /// false = link/nút/ô nhập, ngoài vùng cuộn, hoặc không hỏi được -> nút giữa cũ.
    private func shouldAutoscroll(at point: CGPoint) -> Bool {
        AXUIElementSetMessagingTimeout(systemWide, Self.axTimeout)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return false }
        enableWebAccessibilityIfNeeded(for: hit)
        var current: AXUIElement? = hit
        for _ in 0..<15 {
            guard let element = current else { break }
            AXUIElementSetMessagingTimeout(element, Self.axTimeout)
            let role = stringAttribute(element, kAXRoleAttribute as String) ?? ""
            if Self.clickableRoles.contains(role) { return false }
            if Self.scrollRoles.contains(role) { return true }
            current = parent(of: element)
        }
        return false
    }

    /// Chrome/Electron chỉ dựng cây Trợ năng cho nội dung web khi được yêu cầu.
    /// Lần bấm đầu trong app đó có thể vẫn là nút giữa cũ; từ lần sau nhận ra link.
    private func enableWebAccessibilityIfNeeded(for element: AXUIElement) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              pid != getpid(), !manualAccessibilityPIDs.contains(pid) else { return }
        manualAccessibilityPIDs.insert(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.axTimeout)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    // MARK: - Lướt

    private func startScrolling(at point: CGPoint) {
        active = true
        anchor = point
        carryX = 0
        carryY = 0
        lastFrame = ProcessInfo.processInfo.systemUptime
        showAnchor(at: point)
        let timer = Timer(timeInterval: Self.frameInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopScrolling() {
        active = false
        middleHeld = false
        movedWhileHeld = false
        timer?.invalidate()
        timer = nil
        anchorPanel?.orderOut(nil)
    }

    /// Tốc độ (điểm/giây) theo khoảng cách tới dấu neo, giống Windows: xa thì nhanh dần.
    private func velocity(_ distance: CGFloat) -> Double {
        let d = abs(distance) - Self.deadZone
        guard d > 0 else { return 0 }
        let gain = 0.5 * Double(speed)
        let v = gain * pow(Double(d), 1.25)
        return distance > 0 ? v : -v
    }

    private func tick() {
        guard active, let location = CGEvent(source: nil)?.location else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(now - lastFrame, 0.05)
        lastFrame = now
        // Toạ độ CG: y tăng xuống dưới. Con trỏ dưới dấu neo -> lướt xuống (wheel âm).
        carryY += -velocity(location.y - anchor.y) * elapsed
        carryX += -velocity(location.x - anchor.x) * elapsed
        let dy = carryY.rounded(.towardZero)
        let dx = carryX.rounded(.towardZero)
        carryY -= dy
        carryX -= dx
        guard dy != 0 || dx != 0,
              let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                   wheel1: Int32(clamping: Int(dy)), wheel2: Int32(clamping: Int(dx)),
                                   wheel3: 0) else { return }
        // Đánh dấu để Đảo chiều cuộn / Cuộn mượt không xử lý lại.
        scroll.setIntegerValueField(.eventSourceUserData, value: ScrollWheelSupport.syntheticTag)
        scroll.location = location
        scroll.post(tap: .cgSessionEventTap)
    }

    // MARK: - Dấu neo

    private func showAnchor(at cgPoint: CGPoint) {
        let size: CGFloat = 30
        // Đổi toạ độ CG (gốc trên-trái màn hình chính) sang Cocoa (gốc dưới-trái).
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let origin = NSPoint(x: cgPoint.x - size / 2, y: primaryHeight - cgPoint.y - size / 2)
        let panel = anchorPanel ?? makeAnchorPanel(size: size)
        anchorPanel = panel
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
    }

    private func makeAnchorPanel(size: CGFloat) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: size, height: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let config = NSImage.SymbolConfiguration(pointSize: size - 4, weight: .regular)
            .applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.7)]))
        let image = NSImage(systemSymbolName: "arrow.up.and.down.circle.fill",
                            accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        view.image = image
        panel.contentView = view
        return panel
    }
}
