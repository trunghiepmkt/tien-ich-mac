// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Bộ tính năng cài sẵn của "Tiện Ích Mac" (bản tiếng Việt tự build): mở lần đầu là
/// có ngay đúng bộ tính năng chủ bản build đang dùng, không còn bước "Dùng để làm gì?".
enum TienIchPreset {
    static let featureIDs = [
        "autoQuit", "bluetoothSleep", "brightness", "clipboardHistory", "dockClick", "dockPreview",
        "finderCutPaste", "focusFollowsMouse", "keepAwake", "linearScroll", "middleClick", "mixer",
        "monitorCPU", "monitorDisk", "monitorGPU", "monitorMemory", "monitorNetwork", "monitorPower",
        "mouseNavigation", "quitApps", "screenshot", "scrollHorizontal", "scrollInverter", "scrollZoom",
        "smoothScroll", "spacesOrder", "switcher", "urlCleaner", "windowLayout", "windowMaximizer",
    ]

    static var features: Set<AppFeature> {
        Set(featureIDs.compactMap(AppFeature.init(rawValue:)))
    }

    /// Công tắc bật sẵn bên trong các tính năng trên.
    static let enableKeys = [
        DefaultsKey.autoQuitEnabled, DefaultsKey.bluetoothSleepEnabled, DefaultsKey.brightnessControlEnabled,
        DefaultsKey.clipboardHistoryEnabled, DefaultsKey.dockClickMinimize, DefaultsKey.dockPreviewEnabled,
        DefaultsKey.finderCutPasteEnabled, DefaultsKey.focusFollowsMouseEnabled, DefaultsKey.launchAtLoginWanted,
        DefaultsKey.linearScrollEnabled, DefaultsKey.middleClickEnabled, DefaultsKey.mouseNavigationEnabled,
        DefaultsKey.pinchZoomEnabled, DefaultsKey.quitAppsShortcutEnabled, DefaultsKey.screenshotShortcutEnabled,
        DefaultsKey.scrollInverterEnabled, DefaultsKey.scrollInverterHorizontalEnabled,
        DefaultsKey.smoothScrollEnabled, DefaultsKey.spacesOrderEnabled, DefaultsKey.switcherEnabled,
        DefaultsKey.urlCleanerEnabled, DefaultsKey.windowLayoutShortcutsEnabled, DefaultsKey.windowMaximizeEnabled,
        MiddleAutoscrollService.enabledKey,
    ]

    /// Lần mở đầu tiên: cài bộ tính năng + bật công tắc. Đã chạy rồi thì thôi.
    static func applyOnFirstRun() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: DefaultsKey.hasOnboarded),
              !defaults.bool(forKey: appliedKey) else { return }
        FeatureRuntime.shared.replaceAvailable(with: features, enabling: enableKeys)
        defaults.set(true, forKey: appliedKey)
    }

    private static let appliedKey = "tienIchPresetApplied"
}
