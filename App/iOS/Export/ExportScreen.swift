import SwiftUI
import LooksEngine

/// 存檔：單張直接存；批次先看總覽。存進相簿「Looks」，完成後可直接分享。
struct ExportScreen: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var runner: PhoneExport?
    @State private var peek: UUID?

    private var count: Int { session.readyPhotos.count }

    var body: some View {
        VStack(spacing: 10) {
            if session.isBatch { grid } else { single }
            controls.padding(.horizontal, 12).padding(.bottom, 6)
        }
        .task(id: count) { await begin() }
        .task { session.scheduleRender() }
        .onChange(of: runner?.isFinished ?? false) { _, done in
            if done { model.finishedExport(); Haptics.commit() }
        }
        .alert("沒有照片權限", isPresented: Binding(get: { runner?.permissionDenied ?? false }, set: { if !$0 { runner?.dismissPermissionAlert() } })) {
            Button("開啟設定") { PhotoLibrarySaver.openSettings() }
            Button("取消", role: .cancel) {}
        }
    }

    private func begin() async {
        guard runner == nil, count > 0, !session.isAnalyzing else { return }
        let r = PhoneExport(session: session)
        runner = r
        if !session.isBatch { r.start() }
    }

    // MARK: 單張

    private var single: some View {
        ZStack {
            if let image = session.preview.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal, 8)
            } else {
                ProgressView()
            }
            if let id = session.currentID { statusMark(runner?.statuses[id], size: 56) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("export.overview")
    }

    // MARK: 批次

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(session.orderedPhotos) { cell($0) }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("export.overview")
    }

    private func cell(_ e: PhotoEntry) -> some View {
        let status = runner?.statuses[e.id]
        return PhotoCell(image: peek == e.id ? original(e) : session.preview.thumbs[e.id], radius: 8)
            .overlay { statusMark(status, size: 26) }
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(Tokens.Palette.clipHighlight, lineWidth: isFailed(status) ? 2.5 : 0))
            .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { peek = $0 ? e.id : nil })
            .accessibilityLabel("照片 \(e.name)")
            .accessibilityValue(label(status))
            .accessibilityIdentifier("export.cell.\(e.name)")
    }

    private func original(_ e: PhotoEntry) -> CGImage? {
        e.small.flatMap { RenderEngine.shared.cgImage($0) }
    }

    private func isFailed(_ s: PhoneExport.Status?) -> Bool { if case .failed = s { true } else { false } }

    private func label(_ s: PhoneExport.Status?) -> String {
        switch s {
        case .done: "已存"
        case .running: "存檔中"
        case .failed: "失敗"
        default: ""
        }
    }

    @ViewBuilder private func statusMark(_ s: PhoneExport.Status?, size: CGFloat) -> some View {
        switch s {
        case .running:
            ProgressView().padding(size / 3).glassEffect(.regular, in: Circle())
        case .done:
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.black, Tokens.Palette.green).font(.system(size: size))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, Tokens.Palette.clipHighlight).font(.system(size: size))
        default: EmptyView()
        }
    }

    // MARK: 底部

    @ViewBuilder private var controls: some View {
        if let r = runner {
            if r.isRunning {
                running(r)
            } else if r.isFinished {
                finished(r)
            } else if !r.failedIDs.isEmpty {
                PrimaryButton(title: "重試 \(r.failedIDs.count) 張", symbol: "arrow.clockwise") { r.retryFailed() }
                    .accessibilityIdentifier("export.retry")
            } else {
                idle(r)
            }
        } else {
            ProgressView().frame(height: 52)
        }
    }

    private func idle(_ r: PhoneExport) -> some View {
        VStack(spacing: 8) {
            if session.lookModified {
                Button { model.sheet = .saveLook } label: {
                    Label("存成 Look", systemImage: "plus.square.on.square").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Tokens.Palette.textPrimary).frame(maxWidth: .infinity, minHeight: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityIdentifier("export.saveLook")
            }
            PrimaryButton(title: "存 \(r.items.count - r.doneCount) 張", symbol: nil) { r.start() }
                .disabled(r.items.isEmpty)
                .accessibilityIdentifier("export.start")
        }
    }

    private func running(_ r: PhoneExport) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: r.progress).tint(.white)
                .accessibilityLabel("存檔進度").accessibilityValue("\(r.doneCount)/\(r.items.count)")
                .accessibilityIdentifier("export.progress")
            Text("\(r.doneCount)/\(r.items.count)").font(Tokens.Font.value)
            Button("取消") { r.stop() }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Tokens.Palette.textPrimary)
                .padding(.horizontal, 16).frame(height: 44)
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityIdentifier("export.cancel")
        }
        .frame(height: 52)
    }

    private func finished(_ r: PhoneExport) -> some View {
        HStack(spacing: 10) {
            ShareLink(items: r.outputs) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.textPrimary).frame(width: 52, height: 52).contentShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel("分享").accessibilityIdentifier("export.share")
            PrimaryButton(title: "完成", symbol: "checkmark") { flow.finishSession(model: model) }
                .accessibilityIdentifier("export.done")
        }
    }
}
