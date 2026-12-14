import SwiftUI
import PhotosUI
import LooksEngine

/// 新增 Look 的四條路。
struct NewLookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var m = PhoneNewLookModel()
    @State private var scratch: [PhotosPickerItem] = []
    @State private var similarItem: [PhotosPickerItem] = []
    @State private var beforeItems: [PhotosPickerItem] = []
    @State private var afterItems: [PhotosPickerItem] = []
    @State private var haldItem: [PhotosPickerItem] = []
    @State private var cubePicker = false

    var body: some View {
        VStack(spacing: 18) {
            header
            switch m.mode {
            case .menu: menu
            case .similar: similar
            case .paired: paired
            case .hald: hald
            }
            if m.look != nil { saveBar }
            Spacer(minLength: 0)
        }
        .padding(20)
        .animation(Tokens.Motion.fade, value: m.mode)
        .onAppear { m.uniqueName = model.library.uniqueName }
        .presentationDetents([.medium, .large])
        .onChange(of: scratch) { _, items in run(items) { urls in startScratch(urls) } }
        .onChange(of: similarItem) { _, items in
            run(items) { urls in if let u = urls.first { await m.similar(url: u, sample: model.sample) } }
        }
        .onChange(of: beforeItems) { _, items in run(items) { m.before = $0 } }
        .onChange(of: afterItems) { _, items in run(items) { m.after = $0 } }
        .onChange(of: haldItem) { _, items in
            run(items) { urls in if let u = urls.first { await m.hald(url: u, sample: model.sample) } }
        }
        .fileImporter(isPresented: $cubePicker, allowedContentTypes: [.cubeLUT, .plainText]) { result in
            if case .success(let url) = result { Task { await m.cube(url: url, sample: model.sample) } }
        }
    }

    private func run(_ items: [PhotosPickerItem], _ body: @escaping ([URL]) async -> Void) {
        guard !items.isEmpty else { return }
        Task {
            let urls = await PhotoImporter.load(items)
            await body(urls)
        }
    }

    private func startScratch(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var o = LaunchOptions(arguments: [])
        o.step = .look
        model.sheet = nil
        flow.lookEditSessionID = nil
        model.open(urls: urls, applying: o)
    }

    private var header: some View {
        HStack {
            if m.mode != .menu {
                Button { m.mode = .menu; m.reset() } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("返回").accessibilityIdentifier("new.back")
            }
            Text("新增 Look").font(.system(size: 20, weight: .semibold))
            Spacer()
            Button { model.sheet = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 26)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("關閉").accessibilityIdentifier("new.close")
        }
        .buttonStyle(.plain)
    }

    // MARK: 選單

    private var menu: some View {
        VStack(spacing: 10) {
            PhotosPicker(selection: $scratch, maxSelectionCount: 200, matching: .images, photoLibrary: .shared()) {
                row("從照片開始調", "slider.horizontal.3")
            }.accessibilityIdentifier("new.scratch")
            Button { m.mode = .similar } label: { row("單張相近", "photo") }.accessibilityIdentifier("new.similar")
            Button { m.mode = .paired } label: { row("成對前後圖", "square.split.2x1") }.accessibilityIdentifier("new.paired")
            Button { m.mode = .hald } label: { row("色卡往返或 .cube", "square.grid.3x3") }.accessibilityIdentifier("new.hald")
        }
        .buttonStyle(.plain)
    }

    nonisolated private func row(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 20)).frame(width: 32)
            Text(title).font(.system(size: 17, weight: .medium))
            Spacer()
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 18).frame(height: 62)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.quaternary.opacity(0.5)))
        .contentShape(Rectangle())
    }

    // MARK: 單張相近

    private var similar: some View {
        VStack(spacing: 14) {
            if m.look == nil {
                PhotosPicker(selection: $similarItem, maxSelectionCount: 1, matching: .images, photoLibrary: .shared()) {
                    tile("photo.badge.plus", height: 150)
                }.accessibilityIdentifier("similar.pick")
            } else {
                HStack(spacing: 10) { picture(m.reference); picture(m.result) }
            }
            status
        }
    }

    // MARK: 成對前後圖

    private var paired: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                PhotosPicker(selection: $beforeItems, maxSelectionCount: 10, matching: .images, photoLibrary: .shared()) {
                    pairColumn("調色前", m.before.count)
                }.accessibilityIdentifier("paired.before")
                PhotosPicker(selection: $afterItems, maxSelectionCount: 10, matching: .images, photoLibrary: .shared()) {
                    pairColumn("調色後", m.after.count)
                }.accessibilityIdentifier("paired.after")
            }
            if m.look == nil {
                Button { Task { await m.paired(sample: model.sample) } } label: {
                    Text("建立").font(.system(size: 17, weight: .semibold)).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent).disabled(m.before.isEmpty || m.busy)
                .accessibilityIdentifier("paired.fit")
            } else {
                picture(m.result)
                if let r = m.report { patches(r) }
            }
            status
        }
    }

    nonisolated private func pairColumn(_ title: String, _ n: Int) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(n == 0 ? "—" : "\(n)").font(.system(size: 30, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.quaternary.opacity(0.5)))
        .contentShape(Rectangle())
    }

    /// 擬合結果的色塊對照：上實際、下預測。
    private func patches(_ r: FitReport) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(Array((r.pairs.first?.patches ?? []).enumerated()), id: \.offset) { _, p in
                    VStack(spacing: 0) {
                        Rectangle().fill(Self.color(p.target)).frame(height: 22)
                        Rectangle().fill(Self.color(p.predicted)).frame(height: 22)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            Text(String(format: "ΔE %.1f", r.leaveOutMeanDeltaE)).font(Tokens.Font.value).foregroundStyle(.secondary)
                .accessibilityIdentifier("paired.deltaE")
        }
    }

    static func color(_ lab: SIMD3<Float>) -> Color {
        let c = Double((lab.y * lab.y + lab.z * lab.z).squareRoot())
        var h = Double(atan2(lab.z, lab.y)) * 180 / .pi
        if h < 0 { h += 360 }
        return Oklch.color(l: Double(lab.x), c: c, hDegrees: h)
    }

    // MARK: 色卡往返與 .cube

    private var hald: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                Button { Task { await saveHald() } } label: { step("square.and.arrow.down", "1") }
                    .accessibilityLabel("存色卡到相簿").accessibilityIdentifier("hald.save")
                Image(systemName: m.haldSaved ? "checkmark" : "wand.and.stars").foregroundStyle(.secondary)
                PhotosPicker(selection: $haldItem, maxSelectionCount: 1, matching: .images, photoLibrary: .shared()) {
                    step("photo", "2")
                }
                .accessibilityLabel("選回色卡").accessibilityIdentifier("hald.load")
                Divider().frame(height: 40)
                Button { cubePicker = true } label: { step("doc.text", ".cube") }
                    .accessibilityLabel("選 .cube 檔").accessibilityIdentifier("hald.cube")
            }
            .buttonStyle(.plain)
            if m.look != nil { picture(m.result) }
            if !m.warnings.isEmpty {
                HStack { ForEach(m.warnings, id: \.self) { FlagBadge(text: $0, symbol: "exclamationmark.triangle", tone: .caution) } }
            }
            status
        }
    }

    private func saveHald() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Hald.png")
        try? HaldCLUT.writeIdentityPNG(to: url)
        do { try await PhotoLibrarySaver.save(url, toAlbum: false); m.haldSaved = true } catch { m.error = "存不進相簿" }
    }

    nonisolated private func step(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 24))
            Text(text).font(.system(size: 14, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 90)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.quaternary.opacity(0.5)))
        .contentShape(Rectangle())
    }

    // MARK: 共用

    nonisolated private func tile(_ symbol: String, height: CGFloat) -> some View {
        Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.quaternary.opacity(0.5)))
            .contentShape(Rectangle())
    }

    @ViewBuilder private func picture(_ image: CGImage?) -> some View {
        if let image {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 14)).frame(maxHeight: 240)
        } else {
            RoundedRectangle(cornerRadius: 14).fill(.quaternary).frame(height: 140)
        }
    }

    @ViewBuilder private var status: some View {
        if m.busy { ProgressView().controlSize(.regular) }
        if let e = m.error {
            Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Tokens.Palette.warning)
                .accessibilityIdentifier("new.error")
        }
    }

    private var saveBar: some View {
        @Bindable var m = m
        return HStack {
            TextField("名稱", text: $m.name).submitLabel(.done)
                .font(.system(size: 17)).foregroundStyle(Tokens.Palette.textPrimary)
                .padding(.horizontal, 14).frame(height: 48)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.m, style: .continuous).fill(Tokens.Palette.surfaceRaised))
                .accessibilityIdentifier("new.name")
            let valid = !m.name.trimmingCharacters(in: .whitespaces).isEmpty
            Button { save() } label: {
                Text("儲存").font(Tokens.Font.button).foregroundStyle(.black)
                    .padding(.horizontal, 22).frame(height: 48)
                    .background(Capsule().fill(Tokens.Palette.fill.opacity(valid ? 1 : 0.35))).contentShape(Capsule())
            }
            .buttonStyle(.plain).disabled(!valid)
            .accessibilityIdentifier("new.save")
        }
    }

    private func save() {
        guard var look = m.look else { return }
        look.id = UUID()
        look.name = model.library.uniqueName(m.name.trimmingCharacters(in: .whitespaces))
        guard let item = try? model.library.save(look) else { return }
        model.library.refreshThumbnails(sample: model.sample)
        model.sheet = .lookDetail(item.id)
    }
}
