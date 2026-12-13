import SwiftUI
import LooksEngine

/// 全部元件的展示畫面，假資料、可互動。以啟動參數 -gallery 顯示。
struct ComponentGallery: View {
    @State private var exposure = 0.0
    @State private var contrast = 35.0
    @State private var vibrance = -20.0
    @State private var grain = 30.0
    @State private var temperature = 12.0
    @State private var tint = -8.0
    @State private var hueSlider = 40.0
    @State private var curves = {
        var c = Curves()
        c.luma = CurveMath.Preset.sCurve.points
        c.blue = CurveMath.Preset.liftBlacks.points
        return c
    }()
    @State private var hue = 52.0
    @State private var amount = 0.55
    @State private var band: ColorBand = .orange
    @State private var tool: EditTool? = .curves
    @State private var split = 0.5
    @State private var probe: Double? = 0.62
    @State private var lookSelection = 1
    @State private var groupSelection = 0

    private let photo = FakeData.scene()
    private let graded = FakeData.scene(warm: 1)

    var body: some View {
        ScrollViewReader { proxy in scroller.onAppear {
            let n = UserDefaults.standard.integer(forKey: "gallery-section")
            if n > 0 { proxy.scrollTo(n, anchor: .top) }
        } }
    }

    private var scroller: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.xxl) {
                section(1, "滑桿") { sliders }
                section(2, "曲線") { CurveEditor(curves: $curves, histograms: FakeData.histograms, probeX: probe, initialChannel: UserDefaults.standard.integer(forKey: "gallery-blue") == 1 ? .blue : .luma).frame(maxWidth: 360) }
                section(3, "色環") { wheel }
                section(4, "照片（點、按住、捏合、分隔線）") { canvas }
                section(5, "混色色點") { BandPicker(selection: $band, modified: [.orange, .blue]) }
                section(6, "工具列") { LooksToolBar(selection: $tool, modified: [.basic, .curves]) }
                section(7, "Look 縮圖") { looks }
                section(8, "標籤與分組") { chips }
                section(9, "主按鈕") {
                    PrimaryButton(title: "可以，下一步", symbol: "arrow.right") {}
                    PrimaryButton(title: "停用", symbol: nil) {}.disabled(true)
                }
            }
            .padding(Tokens.Space.l)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Tokens.Palette.background.ignoresSafeArea())
        .looksDarkSurface()
    }

    private func section<C: View>(_ n: Int, _ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            Text(title).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            content()
        }
        .id(n)
    }

    private var sliders: some View {
        VStack(spacing: 0) {
            LooksSlider(value: $exposure, range: -200...200, label: .name("曝光"), title: "曝光",
                        suggested: 40, safeRange: -60...90, format: { String(format: "%+.2f", $0 / 100) })
            LooksSlider(value: $contrast, label: .name("對比"), title: "對比", suggested: 10, safeRange: -20...50)
            LooksSlider(value: $temperature, label: .icon("thermometer.medium"), title: "色溫",
                        suggested: 20, gradient: Tokens.Palette.temperature)
            LooksSlider(value: $tint, label: .icon("drop.halffull"), title: "色調", gradient: Tokens.Palette.tint)
            LooksSlider(value: $hueSlider, label: .name("色相"), title: "色相",
                        gradient: (0...6).map { Oklch.color(l: 0.72, c: 0.14, hDegrees: 20 + Double($0) * 10) })
            LooksSlider(value: $grain, range: 0...100, label: .name("顆粒"), title: "顆粒", safeRange: 0...50)
            LooksSlider(value: $vibrance, label: .icon("sparkles"), title: "鮮豔度")
        }
    }

    private var wheel: some View {
        HStack(spacing: Tokens.Space.xl) {
            ColorWheel(hue: $hue, amount: $amount, title: "中間調", samples: FakeData.samples)
                .frame(maxWidth: 260)
            VStack(alignment: .leading, spacing: Tokens.Space.s) {
                Text("\(Int(hue))°").font(Tokens.Font.value)
                Text("\(Int(amount * 100))").font(Tokens.Font.value).foregroundStyle(Tokens.Palette.textSecondary)
            }
        }
    }

    private var canvas: some View {
        PhotoCanvas(image: photo, comparison: graded, split: $split,
                    onTap: { probe = $0.x },
                    onHoldBegan: { _ in }, onHoldEnded: { _ in }, onHoldDrag: { _ in })
            .aspectRatio(1.5, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.m))
    }

    private var looks: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Tokens.Space.m) {
                LookThumbnail(image: nil, name: "無", selected: lookSelection == 0).onTapGesture { lookSelection = 0 }
                ForEach(Array(["清晨騎行", "夜騎", "逆光暖調", "海岸藍"].enumerated()), id: \.offset) { i, name in
                    LookThumbnail(image: FakeData.scene(width: 240, height: 240, warm: Double(i) / 2), name: name,
                                  selected: lookSelection == i + 1, modified: i == 1)
                        .onTapGesture { lookSelection = i + 1 }
                }
            }
        }
    }

    private var chips: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.m) {
            HStack {
                FlagBadge(text: "逆光，已救", symbol: "sun.max")
                FlagBadge(text: "過曝", symbol: "exclamationmark.triangle", tone: .caution)
                FlagBadge(text: "夜景，沒拉亮", symbol: "moon")
            }
            HStack {
                ForEach(Array([("sun.max", 14, 100), ("cloud", 9, 85), ("moon", 4, 60)].enumerated()), id: \.offset) { i, g in
                    GroupChip(symbol: g.0, count: g.1, percent: g.2, selected: groupSelection == i)
                        .onTapGesture { groupSelection = i }
                }
            }
        }
    }
}
