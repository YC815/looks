import SwiftUI
import UniformTypeIdentifiers
import LooksEngine

extension UTType {
    static let looksFile = UTType(exportedAs: "app.looks.look", conformingTo: .json)
    static let cubeLUT = UTType(filenameExtension: "cube") ?? .plainText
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
        if !photoMasks.isEmpty { out.insert(.masks) }
        if photoLightModified { out.insert(.basic) }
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
    /// 有值時格子固定這個高度（寬度由欄決定），不再用長寬比。
    var height: CGFloat?

    var body: some View {
        Color.clear
            .modifier(CellShape(aspect: aspect, height: height))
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

private struct CellShape: ViewModifier {
    let aspect: CGFloat
    let height: CGFloat?

    func body(content: Content) -> some View {
        if let height { content.frame(maxWidth: .infinity).frame(height: height) } else { content.aspectRatio(aspect, contentMode: .fit) }
    }
}

/// 兩三頁切換用的圖示頁籤。
struct PanelTabs<T: Hashable>: View {
    let items: [(value: T, symbol: String, title: String)]
    var showsTitles = false
    @Binding var selection: T

    var body: some View {
        HStack(spacing: showsTitles ? 4 : 8) {
            ForEach(items, id: \.value) { item in
                Button { withAnimation(Tokens.Motion.fade) { selection = item.value } } label: {
                    VStack(spacing: 1) {
                        Image(systemName: item.symbol).font(.system(size: 14, weight: .medium))
                        if showsTitles { Text(item.title.replacingOccurrences(of: "調", with: "")).font(.system(size: 10, weight: .medium)) }
                    }
                        .foregroundStyle(selection == item.value ? Color.black : Tokens.Palette.textSecondary)
                        .frame(width: showsTitles ? 48 : 56, height: showsTitles ? 40 : 36)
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
    /// 綁 Look 的參數；或用 `photo` 綁這張照片的第一段（光線）。
    var path: WritableKeyPath<Look, Double>?
    var photo: WritableKeyPath<Correction, Double>?
    var scale: Double = 100
    var range: ClosedRange<Double> = -100...100
    var name: String
    var title: String?
    var safe: ClosedRange<Double>?
    var gradient: [Color]?
    var format: (Double) -> String = { String(Int($0.rounded())) }
    var pulse = false
    @State private var editing = false

    var body: some View {
        let binding = photo.map { session.bindPhoto($0, scale: scale, key: title ?? name) }
            ?? session.bindLook(path!, scale: scale, key: "look.\(title ?? name)")
        LooksSlider(
            value: Binding(get: { binding.wrappedValue }, set: { new in
                let old = binding.wrappedValue
                binding.wrappedValue = new
                if editing, (old < 0 && new >= 0) || (old > 0 && new <= 0) { Haptics.snap() }
                if pulse { session.pulseArea() }
            }),
            range: range, title: title ?? name, safeRange: safe, gradient: gradient, format: format,
            onEditingChanged: { editing = $0; session.editingChanged($0) })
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
