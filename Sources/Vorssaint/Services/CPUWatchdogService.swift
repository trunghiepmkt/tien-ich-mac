// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin
import os.log
import UserNotifications

/// Canh app ngốn CPU (bản tiếng Việt "Tiện Ích Mac").
/// Cứ 30 giây đo CPU từng tiến trình của người dùng; tiến trình nào ≥ 80% (một nhân)
/// liền 5 phút thì báo kèm nút "Mở lại" — sinh ra từ vụ Finder kẹt vẽ biểu tượng
/// thư mục Google Drive làm nóng máy cả ngày.
final class CPUWatchdogService {
    static let shared = CPUWatchdogService()

    static let enabledKey = "cpuWatchdogEnabled"
    static let relaunchActionIdentifier = "vn.tienichmac.cpu-watchdog.relaunch"
    private static let categoryIdentifier = "vn.tienichmac.cpu-watchdog"
    private static let pidKey = "pid"

    private static let sampleInterval: TimeInterval = 30
    private static let threshold = 80.0
    /// 10 lần đo liên tiếp × 30 giây = 5 phút.
    private static let samplesNeeded = 10
    /// Đã báo một tiến trình thì 30 phút sau mới báo lại tiến trình đó.
    private static let cooldown: TimeInterval = 30 * 60

    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "tienichmac",
                             category: "cpu-watchdog")
    private let queue = DispatchQueue(label: "vn.tienichmac.cpu-watchdog", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var lastCPU: [pid_t: UInt64] = [:]
    private var lastSampleTime: UInt64 = 0
    private var streak: [pid_t: Int] = [:]
    private var notifiedAt: [pid_t: Date] = [:]
    private let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(info.denom, 1)))
    }()

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    func syncWithPreferences() {
        if isEnabled { start() } else { stop() }
    }

    func stop() {
        queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.lastCPU = [:]
            self.streak = [:]
        }
    }

    private func start() {
        Notifier.requestPermission()
        queue.async {
            guard self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + Self.sampleInterval,
                           repeating: Self.sampleInterval, leeway: .seconds(5))
            timer.setEventHandler { [weak self] in self?.sample() }
            self.timer = timer
            timer.resume()
        }
    }

    // MARK: - Đo

    private func sample() {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let elapsed = lastSampleTime == 0 ? 0 : now - lastSampleTime
        lastSampleTime = now
        var current: [pid_t: UInt64] = [:]
        let own = getpid()
        for pid in Self.allPIDs() where pid > 0 && pid != own {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            // Tiến trình của user khác/hệ thống trả lỗi -> bỏ qua (không cần quyền root).
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            let ticks = info.pti_total_user + info.pti_total_system
            let ns = ticks * timebase.numer / timebase.denom
            current[pid] = ns
            guard elapsed > 0, let before = lastCPU[pid], ns >= before else { continue }
            let percent = Double(ns - before) / Double(elapsed) * 100
            if percent >= Self.threshold {
                let count = (streak[pid] ?? 0) + 1
                streak[pid] = count
                if count >= Self.samplesNeeded { report(pid: pid, percent: percent) }
            } else {
                streak[pid] = 0
            }
        }
        lastCPU = current
        streak = streak.filter { current[$0.key] != nil }
        notifiedAt = notifiedAt.filter { current[$0.key] != nil }
    }

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return Array(pids.prefix(Int(max(filled, 0))))
    }

    // MARK: - Báo

    private func report(pid: pid_t, percent: Double) {
        if let last = notifiedAt[pid], Date().timeIntervalSince(last) < Self.cooldown { return }
        notifiedAt[pid] = Date()
        let app = NSRunningApplication(processIdentifier: pid)
        let name = app?.localizedName ?? Self.processName(pid) ?? "pid \(pid)"
        let canRelaunch = app?.bundleURL != nil
        let vi = L10n.shared.language == .vi
        let title = vi ? "\(name) đang ngốn CPU" : "\(name) is hogging the CPU"
        let body = vi
            ? "\(name) dùng khoảng \(Int(percent))% CPU suốt 5 phút, máy dễ nóng."
                + (canRelaunch ? " Bấm “Mở lại” để khởi động lại app này." : "")
            : "\(name) has used about \(Int(percent))% CPU for 5 minutes."
                + (canRelaunch ? " Click Relaunch to restart it." : "")
        log.notice("cpu hog \(name, privacy: .public) \(Int(percent))%")
        post(title: title, body: body, pid: pid, withAction: canRelaunch,
             actionTitle: vi ? "Mở lại" : "Relaunch")
    }

    private static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    private func post(title: String, body: String, pid: pid_t, withAction: Bool, actionTitle: String) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            // Giữ nguyên các nhóm thông báo app đã đăng ký (vd. Hoàn tác WhatsApp).
            var categories = existing.filter { $0.identifier != Self.categoryIdentifier }
            let relaunch = UNNotificationAction(identifier: Self.relaunchActionIdentifier,
                                                title: actionTitle, options: [])
            categories.insert(UNNotificationCategory(identifier: Self.categoryIdentifier,
                                                     actions: [relaunch],
                                                     intentIdentifiers: [], options: []))
            center.setNotificationCategories(categories)
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            if withAction { content.categoryIdentifier = Self.categoryIdentifier }
            content.userInfo = [Self.pidKey: Int(pid)]
            center.add(UNNotificationRequest(identifier: "cpu-\(pid)", content: content, trigger: nil)) {
                if let error = $0 {
                    self.log.error("cpu notification failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    // MARK: - Mở lại

    /// Trả về true nếu thông báo này là của bộ canh CPU (đã xử lý).
    @discardableResult
    func handle(response: UNNotificationResponse) -> Bool {
        let info = response.notification.request.content.userInfo
        guard response.notification.request.content.categoryIdentifier == Self.categoryIdentifier
                || response.actionIdentifier == Self.relaunchActionIdentifier,
              let raw = info[Self.pidKey] as? Int else { return false }
        if response.actionIdentifier == Self.relaunchActionIdentifier
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            relaunch(pid: pid_t(raw))
        }
        return true
    }

    private func relaunch(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let url = app.bundleURL else { return }
        let isFinder = app.bundleIdentifier == "com.apple.finder"
        app.terminate()
        DispatchQueue.global(qos: .userInitiated).async {
            // Chờ app tự thoát tối đa 5 giây, quá thì buộc thoát.
            for _ in 0..<50 where !app.isTerminated { usleep(100_000) }
            if !app.isTerminated { app.forceTerminate() }
            for _ in 0..<30 where !app.isTerminated { usleep(100_000) }
            DispatchQueue.main.async {
                // Finder được macOS tự mở lại; app khác thì mở lại từ đúng chỗ cài.
                let config = NSWorkspace.OpenConfiguration()
                config.activates = isFinder
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
        }
    }
}
