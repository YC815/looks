import SwiftUI
import LooksEngine

/// 一個可調參數：圖示、兩字名稱、滑桿。
struct Param: Identifiable {
    var id: String
    var icon: String
    var name: String
    var modified: Bool
    var slider: () -> AnyView
}

/// 抽屜的通用版型：一列參數鈕加一根滑桿。照片區因此只被拿走約 100 點。
/// 參數 3 個以內時鈕與滑桿同一列。
struct ParamPanel: View {
    let key: String
    let params: [Param]
    var stacked = false
    @Environment(PhoneFlow.self) private var flow

    private var selected: Param { params.first { $0.id == flow.param[key] } ?? params[0] }
    private var inline: Bool { params.count <= 3 && !stacked }

    var body: some View {
        Group {
            if inline {
                HStack(spacing: 4) { chips; sliderRow }
            } else {
                VStack(spacing: 2) { chips; sliderRow }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("panel.\(key)")
    }

    /// 目前調的是哪一個，永遠寫在滑桿左邊（參數鈕捲出畫面也看得到）。
    private var sliderRow: some View {
        HStack(spacing: 4) {
            Text(selected.name).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textSecondary)
                .lineLimit(1).fixedSize().frame(minWidth: 28, alignment: .leading)
                .accessibilityHidden(true)
            selected.slider().id(selected.id)
        }
    }

    @ViewBuilder private var chips: some View {
        if params.count > 6 {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 2) { chipList } }
                    .scrollClipDisabled()
                    .onAppear { proxy.scrollTo(selected.id, anchor: .center) }
                    .onChange(of: selected.id) { _, id in withAnimation(Tokens.Motion.fade) { proxy.scrollTo(id, anchor: .center) } }
            }
        } else {
            HStack(spacing: 2) { chipList }
        }
    }

    private var chipList: some View {
        ForEach(params) { p in
            let on = p.id == selected.id
            Button { withAnimation(Tokens.Motion.fade) { flow.param[key] = p.id }; Haptics.snap() } label: {
                VStack(spacing: 2) {
                    Image(systemName: p.icon).font(.system(size: 16)).frame(height: 18)
                        .overlay(alignment: .topTrailing) {
                            if p.modified {
                                Circle().fill(on ? Color.black : Tokens.Palette.textPrimary).frame(width: 5, height: 5).offset(x: 5, y: -2)
                            }
                        }
                    if !inline { Text(p.name).font(.system(size: 10, weight: .medium)).lineLimit(1) }
                }
                .foregroundStyle(on ? Color.black : Tokens.Palette.textSecondary)
                .frame(minWidth: inline ? 40 : 46, maxWidth: inline ? 40 : .infinity)
                .frame(height: inline ? 40 : 44)
                .background { if on { Capsule().fill(Tokens.Palette.fill) } }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(p.name)
            .accessibilityValue(p.modified ? "已調整" : "")
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("param.\(p.name)")
        }
    }
}

extension Param {
    /// 綁到這張照片第一段（光線）的一根滑桿；跟 app 自動給的值不同時算「已調整」。
    @MainActor
    static func photo(_ session: EditSession, _ path: WritableKeyPath<Correction, Double>, _ name: String, icon: String,
                      scale: Double = 100, range: ClosedRange<Double> = -100...100, safe: ClosedRange<Double>? = nil,
                      format: @escaping (Double) -> String = { String(Int($0.rounded())) }) -> Param {
        Param(id: name, icon: icon, name: name,
              modified: abs(session.photoCorrection[keyPath: path] - session.photoAuto[keyPath: path]) > 1e-9,
              slider: {
                  AnyView(PanelSlider(session: session, photo: path, scale: scale, range: range, name: name,
                                      safe: safe, format: format))
              })
    }

    /// 綁到目前編輯中的 Look 的一根滑桿。
    @MainActor
    static func look(_ session: EditSession, _ path: WritableKeyPath<Look, Double>, _ name: String, icon: String,
                     scale: Double = 100, range: ClosedRange<Double> = -100...100, safe: ClosedRange<Double>? = nil,
                     gradient: [Color]? = nil, title: String? = nil, pulse: Bool = false,
                     format: @escaping (Double) -> String = { String(Int($0.rounded())) }) -> Param {
        Param(id: name, icon: icon, name: name,
              modified: abs(session.activeLook[keyPath: path]) > 1e-9,
              slider: {
                  AnyView(PanelSlider(session: session, path: path, scale: scale, range: range, name: name, title: title,
                                      safe: safe, gradient: gradient, format: format, pulse: pulse))
              })
    }
}
