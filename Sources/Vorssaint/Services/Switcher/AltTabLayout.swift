// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Kích thước bố cục ⌘Tab kiểu AltTab (bản tiếng Việt tự build).
/// Số đo lấy theo AltTab kiểu "ảnh thu nhỏ": ô sát nhau, dòng biểu tượng + tên ở trên ảnh.
enum AltTabLayout {
    static let tilePadding: CGFloat = 5
    static let tileSpacing: CGFloat = 2
    static let rowSpacing: CGFloat = 2
    static let headerHeight: CGFloat = 18
    static let headerGap: CGFloat = 4
    static let headerIconSize: CGFloat = 16
    static let headerFontSize: CGFloat = 12
    static let panelPadding: CGFloat = 16
    static let tileCornerRadius: CGFloat = 14
    static let panelCornerRadius: CGFloat = 30
    static let highlightBorderWidth: CGFloat = 3
    static let minAspect: CGFloat = 0.6
    static let maxAspect: CGFloat = 2.0

    /// Chiều cao ảnh theo phần trăm chiều cao màn hình, theo cỡ xem trước đang chọn.
    static var thumbHeightFraction: CGFloat {
        switch UserDefaults.standard.string(forKey: DefaultsKey.switcherPreviewSize) ?? "normal" {
        case "small": return 0.085
        case "large": return 0.115
        case "xlarge": return 0.15
        default: return 0.10
        }
    }

    static var showsHeader: Bool {
        !UserDefaults.standard.bool(forKey: DefaultsKey.minimalWindowPreviews)
    }

    static func tileWidth(_ thumbWidth: CGFloat) -> CGFloat {
        thumbWidth + tilePadding * 2
    }

    static func tileHeight(_ thumbHeight: CGFloat) -> CGFloat {
        thumbHeight + tilePadding * 2 + (showsHeader ? headerHeight + headerGap : 0)
    }
}
