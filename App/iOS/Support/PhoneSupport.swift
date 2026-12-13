import SwiftUI
import UniformTypeIdentifiers
import LooksEngine

extension UTType {
    static let looksFile = UTType(exportedAs: "app.looks.look", conformingTo: .json)
    static let cubeLUT = UTType(filenameExtension: "cube") ?? .plainText
}

extension ColorMixer {
    var bandList: [BandAdjustment] { [red, orange, yellow, green, aqua, blue, purple, magenta] }

    mutating func updateBand(_ i: Int, _ body: (inout BandAdjustment) -> Void) {
        var b = bandList[i]
        body(&b)
        switch i {
        case 0: red = b
        case 1: orange = b
        case 2: yellow = b
        case 3: green = b
        case 4: aqua = b
        case 5: blue = b
        case 6: purple = b
        default: magenta = b
        }
    }
}

extension EditSession {
    /// 這個 Look（或這張的差異 Look）動過的工具，工具列圖示下會有小點。
    var phoneModifiedTools: Set<EditTool> {
        let l = activeLook
        var out = Set<EditTool>()
        if l.basic != BasicAdjustments() || l.baseLUT != nil { out.insert(.basic) }
        if l.curves != Curves() { out.insert(.curves) }
        if l.mixer != ColorMixer() { out.insert(.mixer) }
        if l.grading != ColorGrading() { out.insert(.wheels) }
        if !l.masks.isEmpty { out.insert(.masks) }
        if l.texture != Texture() { out.insert(.texture) }
        return out
    }
}

/// 固定長寬比的縮圖格。填滿或完整顯示，沒有影像時顯示進度。
struct PhotoCell: View {
    var image: CGImage?
    var aspect: CGFloat = 1
    var fill = true
    var radius: CGFloat = Tokens.Radius.s

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .background(Tokens.Palette.surface)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

/// 兩三頁切換用的圖示頁籤。
struct PanelTabs<T: Hashable>: View {
    let items: [(value: T, symbol: String, title: String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.value) { item in
                Button { withAnimation(Tokens.Motion.fade) { selection = item.value } } label: {
                    Image(systemName: item.symbol).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selection == item.value ? Color.black : Tokens.Palette.textSecondary)
                        .frame(width: 56, height: 36)
                        .background { if selection == item.value { Capsule().fill(Tokens.Palette.fill) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(selection == item.value ? .isSelected : [])
                .accessibilityIdentifier("tab.\(item.title)")
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 工具面板的滑桿：綁到目前編輯中的 Look，過中性點時震動，放開結束一個復原步驟。
struct PanelSlider: View {
    let session: EditSession
    let path: WritableKeyPath<Look, Double>
    var scale: Double = 100
    var range: ClosedRange<Double> = -100...100
    var name: String
    var title: String?
    var icon: String?
    var safe: ClosedRange<Double>?
    var gradient: [Color]?
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var pulse = false
    @State private var editing = false

    var body: some View {
        let binding = session.bindLook(path, scale: scale, key: "look.\(name)")
        LooksSlider(
            value: Binding(get: { binding.wrappedValue }, set: { new in
                let old = binding.wrappedValue
                binding.wrappedValue = new
                if editing, (old < 0 && new >= 0) || (old > 0 && new <= 0) { Haptics.snap() }
                if pulse { session.pulseArea() }
            }),
            range: range, label: icon.map { .icon($0) } ?? .name(name),
            title: title ?? name, safeRange: safe, gradient: gradient, format: format,
            onEditingChanged: { editing = $0; if !$0 { session.endEditing() } })
    }
}

extension View {
    /// 底部抽屜的玻璃底。
    func drawerGlass() -> some View {
        self.padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
            .glassEffect(.regular, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
    }
}

/// 內容多高就多高，超過上限才捲動。
struct FittedScroll<Content: View>: View {
    var maxHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: height == 0 ? nil : min(height, maxHeight))
    }
}
