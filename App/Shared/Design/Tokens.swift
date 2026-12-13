import SwiftUI

/// 設計語彙。編輯畫面固定深色、中性近黑；顏色只用在「顏色有意義」的地方。
enum Tokens {
    enum Palette {
        /// 不帶色偏的近黑。
        static let background = Color(white: 0.055)
        static let surface = Color(white: 0.11)
        static let surfaceRaised = Color(white: 0.16)

        static let textPrimary = Color.white.opacity(0.92)
        static let textSecondary = Color.white.opacity(0.62)
        static let textTertiary = Color.white.opacity(0.38)
        static let hairline = Color.white.opacity(0.12)
        static let track = Color.white.opacity(0.16)
        static let fill = Color.white.opacity(0.85)

        // 通道色（顏色有意義）
        static let red = Color(red: 1.0, green: 0.30, blue: 0.28)
        static let green = Color(red: 0.25, green: 0.85, blue: 0.40)
        static let blue = Color(red: 0.30, green: 0.52, blue: 1.0)
        static let cyan = Color(red: 0.20, green: 0.85, blue: 0.90)
        static let magenta = Color(red: 0.95, green: 0.30, blue: 0.80)
        static let yellow = Color(red: 1.0, green: 0.84, blue: 0.20)
        static let orange = Color(red: 1.0, green: 0.58, blue: 0.16)
        static let purple = Color(red: 0.62, green: 0.40, blue: 0.95)

        // 警示
        static let warning = Color(red: 1.0, green: 0.72, blue: 0.20)
        static let clipHighlight = Color(red: 1.0, green: 0.25, blue: 0.25)
        static let clipShadow = Color(red: 0.25, green: 0.45, blue: 1.0)

        // 色溫軌道：冷到暖
        static let temperature = [Color(red: 0.35, green: 0.60, blue: 1.0), Color(white: 0.92), Color(red: 1.0, green: 0.70, blue: 0.25)]
        // 色調軌道：綠到洋紅
        static let tint = [Color(red: 0.30, green: 0.80, blue: 0.40), Color(white: 0.92), Color(red: 0.92, green: 0.35, blue: 0.82)]
    }

    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 20
    }

    enum Size {
        /// 觸控目標下限。
        static let touch: CGFloat = 44
        static let thumb: CGFloat = 22
    }

    enum Font {
        static let label = SwiftUI.Font.system(size: 13, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 11, weight: .medium)
        static let value = SwiftUI.Font.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()
        static let button = SwiftUI.Font.system(size: 17, weight: .semibold)
        static let title = SwiftUI.Font.system(size: 20, weight: .semibold)
    }

    enum Motion {
        static let quick: Double = 0.15
        static let standard: Double = 0.25
        static let spring = Animation.spring(response: 0.28, dampingFraction: 0.82)
        static let fade = Animation.easeOut(duration: quick)
    }
}

extension View {
    /// 編輯畫面的深色環境。
    func looksDarkSurface() -> some View {
        self.environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}
