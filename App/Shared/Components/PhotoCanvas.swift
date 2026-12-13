import SwiftUI

/// 顯示一張影像，支援縮放、平移、點擊、按住、分隔線比較。
struct PhotoCanvas: View {
    let image: CGImage
    var overlay: CGImage?
    /// 範圍疊層的不透明度。拖滑桿時要看得到實際調色結果，不宜太濃。
    var overlayOpacity: Double = 0.5
    /// 有值時進入分隔線比較：左邊 image、右邊 comparison。
    var comparison: CGImage?
    @Binding var split: Double
    var onTap: (CGPoint) -> Void = { _ in }
    var onHoldBegan: (_ fingers: Int) -> Void = { _ in }
    var onHoldEnded: (_ fingers: Int) -> Void = { _ in }
    var onHoldDrag: (CGSize) -> Void = { _ in }
    var onHover: (CGPoint?) -> Void = { _ in }
    /// 分隔線兩側的短標籤（左、右）。
    var splitLabels: (String, String)?

    @State private var state: PhotoCanvasState
    @State private var splitStart: Double?

    init(image: CGImage, overlay: CGImage? = nil, overlayOpacity: Double = 0.5, comparison: CGImage? = nil, split: Binding<Double> = .constant(0.5),
         onTap: @escaping (CGPoint) -> Void = { _ in },
         onHoldBegan: @escaping (Int) -> Void = { _ in },
         onHoldEnded: @escaping (Int) -> Void = { _ in },
         onHoldDrag: @escaping (CGSize) -> Void = { _ in },
         onHover: @escaping (CGPoint?) -> Void = { _ in },
         canvasState: PhotoCanvasState? = nil, splitLabels: (String, String)? = nil) {
        self.splitLabels = splitLabels
        self._state = State(initialValue: canvasState ?? PhotoCanvasState())
        self.image = image
        self.overlay = overlay
        self.overlayOpacity = overlayOpacity
        self.comparison = comparison
        self._split = split
        self.onTap = onTap
        self.onHoldBegan = onHoldBegan
        self.onHoldEnded = onHoldEnded
        self.onHoldDrag = onHoldDrag
        self.onHover = onHover
    }

    var body: some View {
        GeometryReader { geo in
            let fit = state.fitRect
            ZStack {
                content(fit: fit)
                    .scaleEffect(state.scale)
                    .offset(state.offset)
                CanvasInput(state: state)
                if comparison != nil { divider(fit: fit) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .onAppear { sync(geo.size) }
            .onChange(of: geo.size) { _, new in sync(new) }
            .onChange(of: image.width) { _, _ in sync(geo.size) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("照片")
        .accessibilityValue("縮放 \(String(format: "%.1f", state.scale)) 倍")
        .accessibilityIdentifier("photo.canvas")
        .accessibilityAdjustableAction { dir in
            state.zoom(by: dir == .increment ? 1.5 : 1 / 1.5, anchor: CGPoint(x: state.viewSize.width / 2, y: state.viewSize.height / 2))
        }
    }

    private func sync(_ size: CGSize) {
        state.viewSize = size
        state.imageSize = CGSize(width: image.width, height: image.height)
        state.onTap = onTap
        state.onHoldBegan = onHoldBegan
        state.onHoldEnded = onHoldEnded
        state.onHoldDrag = onHoldDrag
        state.onHover = onHover
    }

    private func content(fit: CGRect) -> some View {
        ZStack {
            Image(decorative: image, scale: 1).resizable()
            if let other = comparison {
                Image(decorative: other, scale: 1).resizable()
                    .mask(alignment: .trailing) { Rectangle().frame(width: fit.width * (1 - split)) }
            }
            if let o = overlay {
                Image(decorative: o, scale: 1).resizable().opacity(overlayOpacity).allowsHitTesting(false)
            }
        }
        .frame(width: fit.width, height: fit.height)
        .position(x: state.viewSize.width / 2, y: state.viewSize.height / 2)
    }

    private var splitTags: some View {
        HStack(spacing: 14) {
            if let (l, r) = splitLabels {
                tag(l).fixedSize().frame(width: 0, alignment: .trailing)
                tag(r).fixedSize().frame(width: 0, alignment: .leading)
            }
        }
        .padding(.top, 8)
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textPrimary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.black.opacity(0.45)))
            .allowsHitTesting(false)
    }

    /// 分隔線只畫在影像範圍內：高度是縮放後的影像高，位置跟著平移。
    private func divider(fit: CGRect) -> some View {
        let x = state.viewSize.width / 2 + state.offset.width + (split - 0.5) * fit.width * state.scale
        let y = state.viewSize.height / 2 + state.offset.height
        let height = fit.height * state.scale
        return ZStack {
            Rectangle().fill(.white).frame(width: 2)
                .shadow(color: .black.opacity(0.4), radius: 2)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 40, height: 40)
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .frame(width: Tokens.Size.touch, height: height)
        .overlay(alignment: .top) { splitTags }
        .contentShape(Rectangle())
        .position(x: x, y: y)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let start = splitStart ?? split
                    splitStart = start
                    let w = max(fit.width * state.scale, 1)
                    split = min(max(start + Double(g.translation.width / w), 0), 1)
                }
                .onEnded { _ in splitStart = nil }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("分隔線")
        .accessibilityValue("\(Int(split * 100))%")
        .accessibilityIdentifier("photo.split")
        .accessibilityAdjustableAction { dir in
            split = min(max(split + (dir == .increment ? 0.05 : -0.05), 0), 1)
        }
    }
}
