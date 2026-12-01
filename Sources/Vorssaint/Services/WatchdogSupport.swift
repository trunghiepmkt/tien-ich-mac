// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Darwin
import os.log
import UserNotifications

/// Helper dùng chung cho các bộ canh (CPU, Nhập an toàn) để gửi thông báo
/// có nút "Mở lại" và khởi động lại ứng dụng bị kẹt.
enum WatchdogSupport {
    private static let pidKey = "pid"

    static func processName(_ pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func postRelaunchNotification(identifier: String,
                                         categoryIdentifier: String,
                                         actionIdentifier: String,
                                         title: String,
                                         body: String,
                                         pid: pid_t,
                                         withAction: Bool,
                                         actionTitle: String,
                                         log: Logger) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            var categories = existing.filter { $0.identifier != categoryIdentifier }
            let relaunch = UNNotificationAction(identifier: actionIdentifier,
                                                title: actionTitle,
                                                options: [])
            categories.insert(UNNotificationCategory(identifier: categoryIdentifier,
                                                     actions: [relaunch],
                                                     intentIdentifiers: [],
                                                     options: []))
            center.setNotificationCategories(categories)
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            if withAction { content.categoryIdentifier = categoryIdentifier }
            content.userInfo = [pidKey: Int(pid)]
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil)) { error in
                if let error {
                    log.error("watchdog notification failed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    static func handleRelaunchResponse(_ response: UNNotificationResponse,
                                       categoryIdentifier: String,
                                       actionIdentifier: String) -> Bool {
        let info = response.notification.request.content.userInfo
        guard response.notification.request.content.categoryIdentifier == categoryIdentifier
                || response.actionIdentifier == actionIdentifier,
              let raw = info[pidKey] as? Int else { return false }
        if response.actionIdentifier == actionIdentifier
            || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            relaunch(pid: pid_t(raw))
        }
        return true
    }

    static func relaunch(pid: pid_t) {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let url = app.bundleURL else { return }
        let isFinder = app.bundleIdentifier == "com.apple.finder"
        app.terminate()
        DispatchQueue.global(qos: .userInitiated).async {
            for _ in 0..<50 where !app.isTerminated { usleep(100_000) }
            if !app.isTerminated { app.forceTerminate() }
            for _ in 0..<30 where !app.isTerminated { usleep(100_000) }
            DispatchQueue.main.async {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = isFinder
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
        }
    }
}
