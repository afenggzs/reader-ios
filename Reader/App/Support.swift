import UIKit

/// 壳里用到的几块颜色，和页面设计稿保持一致（日间纸底 + 失败提示条）。
enum Palette {
    static let paper = UIColor(hex: 0xEFE6CE)
    static let bannerBg = UIColor(hex: 0xF6E2C8)
    static let bannerInk = UIColor(hex: 0x7A2E1E)
}

extension UIColor {

    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                  green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                  blue: CGFloat(hex & 0xFF) / 255.0,
                  alpha: 1.0)
    }

    /// 接受 `#RRGGBB` 或 `RRGGBB`；页面 meta theme-color 给的就是这个格式。
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    /// 相对亮度（0 黑 ~ 1 白），只用来决定状态栏文字用深色还是浅色。
    var relativeLuma: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}
