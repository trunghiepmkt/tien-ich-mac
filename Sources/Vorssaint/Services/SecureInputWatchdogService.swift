// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics
import Darwin
import IOKit
import os.log
import UserNotifications

/// Canh lỗi kẹt "Nhập an toàn" (Secure Input): khi app (thường là Chrome sau ô mật khẩu)
/// giữ kCGSSessionSecureInputPID quá 1 phút khiến GoTiengViet và ⌘Tab ngừng hoạt động,
/// dịch vụ hiện thông báo kèm nút "Mở lại" để người dùng khởi động lại app đó.
final class SecureInputWatchdogService {
    static let shared = SecureInputWatchdogService()

    static let enabledKey = "secureInputWatchdogEnabled"
    static let relaunchActionIdentifier = "vn.tienichmac.secure-input-watchdog.relaunch"
    private static let categoryIdentifier = "vn.tienichmac.secure-input-watchdog"

    private static let sampleInterval: TimeInterval = 15
    /// 4 lần đo liên tiếp × 15 giây = 60 giây.
    private static let samplesNeeded = 4
    private static let cooldown: TimeInterval = 15 * 60

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "tienichmac",
                             category: "secure-input-watchdog")
    private let queue = DispatchQueue(label: "vn.tienichmac.secure-input-watchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var heldPID: pid_t = 0
    private var streak = 0
    private var notifiedAt: [pid_t: Date] = [:]

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func syncWithPreferences() {
        if isEnabled { start() } else { stop() }
    }

    func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.heldPID = 0
            self.streak = 0
        }
    }

    private func start() {
        Notifier.requestPermission()
        queue.async {
            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + Self.sampleInterval,
                           repeating: Self.sampleInterval, leeway: .seconds(3))
            timer.setEventHandler { [weak self] in self?.sample() }
            self.timer = timer
            timer.resume()
        }
    }

    // MARK: - Đo

    private func sample() {
        guard let pid = Self.currentSecureInputHolderPID() else {
            heldPID = 0
            streak = 0
            return
        }
        if pid == heldPID {
            streak += 1
        } else {
            heldPID = pid
            streak = 1
        }
        if streak >= Self.samplesNeeded {
            report(pid: pid)
        }
    }

    /// Trả về PID đang giữ Secure Input của phiên console hiện tại (bỏ qua khi khoá màn hình / loginwindow).
    static func currentSecureInputHolderPID() -> pid_t? {
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           let locked = session["CGSSessionScreenIsLocked"] as? Bool, locked {
            return nil
        }
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let users = IORegistryEntryCreateCFProperty(
            root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] else {
            return nil
        }
        let uid = Int(getuid())
        let activeUser = users.first { ($0["kCGSSessionUserIDKey"] as? Int) == uid }
            ?? users.first { ($0["kCGSSessionOnConsoleKey"] as? Bool) == true }
        guard let rawPID = activeUser?["kCGSSessionSecureInputPID"] as? Int, rawPID > 0 else {
            return nil
        }
        let pid = pid_t(rawPID)
        guard pid != getpid() else { return nil }
        if NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.loginwindow" {
            return nil
        }
        return pid
    }

    // MARK: - Báo

    private func report(pid: pid_t) {
        if let last = notifiedAt[pid], Date().timeIntervalSince(last) < Self.cooldown { return }
        notifiedAt[pid] = Date()
        let app = NSRunningApplication(processIdentifier: pid)
        let name = app?.localizedName ?? WatchdogSupport.processName(pid) ?? "pid \(pid)"
        let canRelaunch = app?.bundleURL != nil
        let vi = L10n.shared.language == .vi
        let title = vi ? "\(name) đang khoá Nhập an toàn" : "\(name) is holding Secure Input"
        let body = vi
            ? "\(name) giữ chế độ Nhập an toàn hơn 1 phút (dễ làm mất gõ dấu & ⌘Tab)."
                + (canRelaunch ? " Bấm “Mở lại” để khởi động lại app này." : "")
            : "\(name) has kept Secure Input active for over 1 minute, which can block input methods and ⌘Tab."
                + (canRelaunch ? " Click Relaunch to restart it." : "")
        log.notice("secure input held by \(name, privacy: .public) pid=\(pid)")
        WatchdogSupport.postRelaunchNotification(
            identifier: "secure-input-\(pid)",
            categoryIdentifier: Self.categoryIdentifier,
            actionIdentifier: Self.relaunchActionIdentifier,
            title: title,
            body: body,
            pid: pid,
            withAction: canRelaunch,
            actionTitle: vi ? "Mở lại" : "Relaunch",
            log: log)
    }

    // MARK: - Mở lại

    @discardableResult
    func handle(response: UNNotificationResponse) -> Bool {
        WatchdogSupport.handleRelaunchResponse(
            response,
            categoryIdentifier: Self.categoryIdentifier,
            actionIdentifier: Self.relaunchActionIdentifier)
    }
}
