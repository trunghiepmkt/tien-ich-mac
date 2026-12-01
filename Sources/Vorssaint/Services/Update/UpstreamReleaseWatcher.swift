// SPDX-License-Identifier: GPL-3.0-or-later
// Tiện Ích Mac: chỉ bản --dev (máy chủ dự án) báo khi Vorssaint gốc ra bản mới.
// Bản phát cho người khác (--fork) không bao giờ chạy phần này.

import Foundation

enum UpstreamReleaseWatcher {
    private static let endpoint = URL(string: "https://api.github.com/repos/vorssaint/vorssaint-utils/releases/latest")!
    private static let lastNotifiedKey = "upstreamReleaseLastNotified"
    private static var timer: Timer?

    static func start() {
        guard AppInfo.isDeveloperBuild, timer == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { check() }
        let t = Timer(timeInterval: 6 * 60 * 60, repeats: true) { _ in check() }
        t.tolerance = 15 * 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private static func check() {
        var request = URLRequest(url: endpoint)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("TienIchMac/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String else { return }
            let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            DispatchQueue.main.async {
                guard UpdateServiceSupport.isNewer(version, than: AppInfo.version),
                      UserDefaults.standard.string(forKey: lastNotifiedKey) != version else { return }
                UserDefaults.standard.set(version, forKey: lastNotifiedKey)
                Notifier.post(title: "Vorssaint gốc có bản \(version)",
                              body: "Bản đang dựa trên \(AppInfo.version). Xem: github.com/vorssaint/vorssaint-utils/releases")
            }
        }.resume()
    }
}
