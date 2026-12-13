import SwiftUI

enum ColorBand: Int, CaseIterable, Identifiable {
    case red, orange, yellow, green, aqua, blue, purple, magenta
    var id: Int { rawValue }

    var title: String {
        ["紅", "橙", "黃", "綠", "青", "藍", "紫", "洋紅"][rawValue]
    }
    var color: Color {
        [Tokens.Palette.red, Tokens.Palette.orange, Tokens.Palette.yellow, Tokens.Palette.green,
         Tokens.Palette.cyan, Tokens.Palette.blue, Tokens.Palette.purple, Tokens.Palette.magenta][rawValue]
    }
}

/// 8 個色帶的色點。已調過的色點下方有小點。
struct BandPicker: View {
    @Binding var selection: ColorBand
    var modified: Set<ColorBand> = []
    /// 游標正指著照片上的哪個色帶；沒選中時畫淡環。
    var hover: ColorBand?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ColorBand.allCases) { band in
                Button { withAnimation(Tokens.Motion.fade) { selection = band } } label: {
                    Circle().fill(band.color)
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(.white, lineWidth: selection == band ? 2.5 : 0).padding(-5))
                        .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: hover == band && selection != band ? 1.5 : 0).padding(-5))
                        .overlay(alignment: .bottom) {
                            if modified.contains(band) {
                                Circle().fill(Tokens.Palette.textSecondary).frame(width: 4, height: 4).offset(y: 14)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: Tokens.Size.touch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(band.title)
                .accessibilityValue(modified.contains(band) ? "已調整" : "")
                .accessibilityAddTraits(selection == band ? .isSelected : [])
                .accessibilityIdentifier("band.\(band.rawValue)")
            }
        }
    }
}
