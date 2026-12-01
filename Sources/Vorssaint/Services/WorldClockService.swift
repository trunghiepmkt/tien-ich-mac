// SPDX-License-Identifier: GPL-3.0-or-later
// Bản tiếng Việt "Tiện Ích Mac": đồng hồ giờ nước ngoài trên thanh menu.
// Ngân sách Meta Ads chốt theo nửa đêm giờ tài khoản (thường giờ Mỹ) -> nhìn là biết.
// Khu vực đầu danh sách hiện trên thanh menu; bấm vào hiện giờ mọi khu vực đã chọn.

import AppKit

final class WorldClockService: NSObject, NSMenuDelegate {
    static let shared = WorldClockService()

    static let enabledKey = "worldClockEnabled"
    static let zonesKey = "worldClockZones"
    static let defaultZones = ["America/New_York", "America/Los_Angeles"]

    struct Zone {
        let id: String
        let short: String
        let vi: String
        let en: String
    }

    /// Khu vực hay dùng khi bán hàng nước ngoài; khu vực khác chọn qua "Khu vực khác…".
    static let common: [Zone] = [
        Zone(id: "America/New_York", short: "NY", vi: "Mỹ – Miền Đông (New York)", en: "US Eastern (New York)"),
        Zone(id: "America/Chicago", short: "CHI", vi: "Mỹ – Miền Trung (Chicago)", en: "US Central (Chicago)"),
        Zone(id: "America/Denver", short: "DEN", vi: "Mỹ – Miền Núi (Denver)", en: "US Mountain (Denver)"),
        Zone(id: "America/Phoenix", short: "AZ", vi: "Mỹ – Arizona (Phoenix)", en: "US Arizona (Phoenix)"),
        Zone(id: "America/Los_Angeles", short: "LA", vi: "Mỹ – Bờ Tây (Los Angeles)", en: "US Pacific (Los Angeles)"),
        Zone(id: "America/Anchorage", short: "AK", vi: "Mỹ – Alaska", en: "US Alaska"),
        Zone(id: "Pacific/Honolulu", short: "HI", vi: "Mỹ – Hawaii", en: "US Hawaii"),
        Zone(id: "America/Toronto", short: "TOR", vi: "Canada – Toronto", en: "Canada (Toronto)"),
        Zone(id: "America/Vancouver", short: "VAN", vi: "Canada – Vancouver", en: "Canada (Vancouver)"),
        Zone(id: "Europe/London", short: "UK", vi: "Anh (London)", en: "UK (London)"),
        Zone(id: "Europe/Paris", short: "FR", vi: "Pháp (Paris)", en: "France (Paris)"),
        Zone(id: "Europe/Berlin", short: "DE", vi: "Đức (Berlin)", en: "Germany (Berlin)"),
        Zone(id: "Australia/Sydney", short: "SYD", vi: "Úc – Sydney", en: "Australia (Sydney)"),
        Zone(id: "Australia/Perth", short: "PER", vi: "Úc – Perth", en: "Australia (Perth)"),
        Zone(id: "Pacific/Auckland", short: "NZ", vi: "New Zealand", en: "New Zealand"),
        Zone(id: "Asia/Tokyo", short: "JP", vi: "Nhật Bản", en: "Japan"),
        Zone(id: "Asia/Singapore", short: "SG", vi: "Singapore", en: "Singapore"),
        Zone(id: "Asia/Ho_Chi_Minh", short: "VN", vi: "Việt Nam", en: "Vietnam"),
    ]

    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var vi: Bool { L10n.shared.language == .vi }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    var zones: [String] {
        get {
            let stored = UserDefaults.standard.stringArray(forKey: Self.zonesKey) ?? Self.defaultZones
            let valid = stored.filter { TimeZone(identifier: $0) != nil }
            return valid.isEmpty ? Self.defaultZones : valid
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.zonesKey)
            refresh()
        }
    }

    func syncWithPreferences() {
        if isEnabled { start() } else { stop() }
    }

    private func start() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "vn.tienichmac.world-clock"
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
        }
        refresh()
        scheduleTimer()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    /// Cập nhật đúng lúc sang phút mới.
    private func scheduleTimer() {
        timer?.invalidate()
        let now = Date()
        let next = Calendar.current.nextDate(after: now, matching: DateComponents(second: 0),
                                             matchingPolicy: .nextTime) ?? now.addingTimeInterval(60)
        let timer = Timer(fire: next, interval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // MARK: - Hiển thị

    static func zoneInfo(_ id: String) -> Zone {
        if let zone = common.first(where: { $0.id == id }) { return zone }
        let city = id.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? id
        let short = String(city.prefix(3)).uppercased()
        return Zone(id: id, short: short, vi: city, en: city)
    }

    private func timeString(_ date: Date, in zone: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        f.locale = Locale(identifier: vi ? "vi_VN" : "en_US")
        f.dateFormat = vi ? "HH:mm" : "h:mm a"
        return f.string(from: date)
    }

    /// "hôm qua"/"ngày mai" so với giờ máy.
    private func dayNote(_ date: Date, in zone: TimeZone) -> String {
        var there = Calendar(identifier: .gregorian)
        there.timeZone = zone
        let a = there.dateComponents([.year, .month, .day], from: date)
        let b = Calendar.current.dateComponents([.year, .month, .day], from: date)
        guard let da = there.date(from: a), let db = Calendar.current.date(from: b) else { return "" }
        let diff = Calendar.current.dateComponents([.day], from: db, to: da).day ?? 0
        if diff < 0 { return vi ? " · hôm qua" : " · yesterday" }
        if diff > 0 { return vi ? " · ngày mai" : " · tomorrow" }
        return ""
    }

    private func offsetNote(_ zone: TimeZone, at date: Date) -> String {
        let hours = Double(zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 3600
        if hours == 0 { return "" }
        let text = hours == hours.rounded() ? String(Int(hours)) : String(format: "%.1f", hours)
        return " (\(hours > 0 ? "+" : "")\(text)h)"
    }

    private func refresh() {
        guard let button = statusItem?.button, let first = zones.first,
              let zone = TimeZone(identifier: first) else { return }
        let info = Self.zoneInfo(first)
        button.title = "\(info.short) \(timeString(Date(), in: zone))"
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.toolTip = vi ? info.vi : info.en
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()
        let selected = zones
        for (index, id) in selected.enumerated() {
            guard let zone = TimeZone(identifier: id) else { continue }
            let info = Self.zoneInfo(id)
            let title = "\(timeString(now, in: zone))  \(vi ? info.vi : info.en)"
                + dayNote(now, in: zone) + offsetNote(zone, at: now)
            let item = NSMenuItem(title: title, action: index == 0 ? nil : #selector(makePrimary(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.representedObject = id
            if index == 0 { item.state = .on }
            item.toolTip = index == 0 ? nil : (vi ? "Bấm để hiện khu vực này trên thanh menu" : "Show this one in the menu bar")
            menu.addItem(item)
        }
        menu.addItem(.separator())

        let pick = NSMenuItem(title: vi ? "Chọn khu vực" : "Choose regions", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for zone in Self.common {
            let item = NSMenuItem(title: vi ? zone.vi : zone.en, action: #selector(toggleZone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = zone.id
            item.state = selected.contains(zone.id) ? .on : .off
            sub.addItem(item)
        }
        // Khu vực ngoài danh sách đã chọn trước đó vẫn hiện để bỏ được.
        for id in selected where !Self.common.contains(where: { $0.id == id }) {
            let item = NSMenuItem(title: Self.zoneInfo(id).vi, action: #selector(toggleZone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = id
            item.state = .on
            sub.addItem(item)
        }
        sub.addItem(.separator())
        let other = NSMenuItem(title: vi ? "Khu vực khác…" : "Other region…", action: #selector(addOther), keyEquivalent: "")
        other.target = self
        sub.addItem(other)
        pick.submenu = sub
        menu.addItem(pick)

        let off = NSMenuItem(title: vi ? "Tắt đồng hồ này" : "Turn off this clock", action: #selector(turnOff), keyEquivalent: "")
        off.target = self
        menu.addItem(off)
    }

    @objc private func makePrimary(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var list = zones.filter { $0 != id }
        list.insert(id, at: 0)
        zones = list
    }

    @objc private func toggleZone(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        var list = zones
        if list.contains(id) {
            guard list.count > 1 else { return } // phải còn ít nhất 1 khu vực
            list.removeAll { $0 == id }
        } else {
            list.append(id)
        }
        zones = list
    }

    @objc private func addOther() {
        let alert = NSAlert()
        alert.messageText = vi ? "Thêm khu vực" : "Add region"
        alert.informativeText = vi ? "Gõ tên thành phố bằng tiếng Anh (vd. Dallas → chọn America/Chicago)."
                                   : "Type a city or time zone name."
        let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        box.addItems(withObjectValues: TimeZone.knownTimeZoneIdentifiers.sorted())
        box.completes = true
        box.numberOfVisibleItems = 15
        alert.accessoryView = box
        alert.addButton(withTitle: vi ? "Thêm" : "Add")
        alert.addButton(withTitle: vi ? "Huỷ" : "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let typed = box.stringValue.trimmingCharacters(in: .whitespaces)
        let id = TimeZone.knownTimeZoneIdentifiers.first { $0.caseInsensitiveCompare(typed) == .orderedSame }
            ?? TimeZone.knownTimeZoneIdentifiers.first {
                $0.split(separator: "/").last?.replacingOccurrences(of: "_", with: " ")
                    .caseInsensitiveCompare(typed) == .orderedSame
            }
        guard let id else {
            NSSound.beep()
            return
        }
        if !zones.contains(id) { zones = zones + [id] }
    }

    @objc private func turnOff() {
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        stop()
    }
}
