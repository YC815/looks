import SwiftUI
import LooksEngine

/// 存檔：單張直接存；批次先看總覽。存進相簿「Looks」，完成後可直接分享。
struct ExportScreen: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var peek: UUID?

    private var count: Int { session.readyPhotos.count }
    /// 只認跟現在畫面一致的那一份；改過就當作還沒存。執行中的照常顯示進度。
    private var job: ExportJob? { session.export?.isRunning == true ? session.export : session.currentExport }

    var body: some View {
        VStack(spacing: 10) {
            if session.isBatch { grid } else { single }
            controls.padding(.horizontal, 12).padding(.bottom, 6)
        }
        .task(id: "\(count)-\(session.revision)-\(session.isAnalyzing)") { autoStartSingle() }
        .task { session.scheduleRender() }
        .onChange(of: job?.isFinished ?? false) { _, done in
            if done { model.finishedExport(); Haptics.commit() }
        }
        .alert("沒有照片權限", isPresented: Binding(get: { job?.permissionDenied ?? false }, set: { if !$0 { job?.dismissPermissionAlert() } })) {
            Button("開啟設定") { PhotoLibrarySaver.openSettings() }
            Button("取消", role: .cancel) {}
        }
    }

    /// 單張第一次進存檔頁就直接存；存過又改了就先顯示「已存過」，由使用者按「再存」。
    private func autoStartSingle() {
        // 存過又改了：不自動再存，讓使用者看到「已存過」再決定。
        guard !session.isBatch, count > 0, !session.isAnalyzing, job == nil, session.export == nil else { return }
        begin()
    }

    /// 建立一份跟現在內容一致的存檔工作並開始寫。
    private func begin() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LooksExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        session.beginExport(directory: dir) { job in
            job.authorize = { await PhotoLibrarySaver.authorize() }
            job.deliver = { try await PhotoLibrarySaver.save($0.output) }
        }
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
            if let id = session.currentID { statusMark(job?.statuses[id], size: 56) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("export.overview")
    }

    // MARK: 批次

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(session.photos.filter(\.needsReview) + session.photos.filter { !$0.needsReview }) { cell($0) }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("export.overview")
    }

    private func cell(_ e: PhotoEntry) -> some View {
        let status = job?.statuses[e.id]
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

    private func isFailed(_ s: ExportJob.Status?) -> Bool { if case .failed = s { true } else { false } }

    private func label(_ s: ExportJob.Status?) -> String {
        switch s {
        case .done: "已存"
        case .running: "存檔中"
        case .failed: "失敗"
        default: ""
        }
    }

    @ViewBuilder private func statusMark(_ s: ExportJob.Status?, size: CGFloat) -> some View {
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
        if let job {
            if job.isRunning {
                running(job)
            } else if job.isFinished {
                finished(job)
            } else if !job.failedIDs.isEmpty {
                PrimaryButton(title: "重試 \(job.failedIDs.count) 張", symbol: "arrow.clockwise") { job.retryFailed() }
                    .accessibilityIdentifier("export.retry")
            } else {
                idle(remaining: job.items.count - job.doneCount, empty: job.items.isEmpty) { job.start() }
            }
        } else if session.isAnalyzing {
            ProgressView().frame(height: 52)
        } else {
            idle(remaining: count, empty: count == 0, start: begin)
        }
    }

    /// 之前存過、但畫面之後又改了：再存會在相簿另外多一份。
    private var prior: Int { session.exportIsStale ? (session.export?.doneCount ?? 0) : 0 }

    private func idle(remaining: Int, empty: Bool, start: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            if session.lookModified {
                Button { flow.beginNamingLook(session, model: model, thenExport: false) } label: {
                    Label("存成 Look", systemImage: "plus.square.on.square").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Tokens.Palette.textPrimary).frame(maxWidth: .infinity, minHeight: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityIdentifier("export.saveLook")
            }
            if prior > 0 {
                Label("已存過 \(prior) 張", systemImage: "checkmark.circle").font(Tokens.Font.value)
                    .foregroundStyle(Tokens.Palette.textSecondary).accessibilityIdentifier("export.alreadySaved")
            }
            PrimaryButton(title: prior > 0 ? "再存 \(remaining) 張" : "存 \(remaining) 張", symbol: nil, action: start)
                .disabled(empty)
                .accessibilityIdentifier("export.start")
        }
    }

    private func running(_ job: ExportJob) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: job.progress).tint(.white)
                .accessibilityLabel("存檔進度").accessibilityValue("\(job.doneCount)/\(job.items.count)")
                .accessibilityIdentifier("export.progress")
            Text("\(job.doneCount)/\(job.items.count)").font(Tokens.Font.value)
            Button("取消") { job.stop() }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Tokens.Palette.textPrimary)
                .padding(.horizontal, 16).frame(height: 44)
                .glassEffect(.regular.interactive(), in: Capsule())
                .accessibilityIdentifier("export.cancel")
        }
        .frame(height: 52)
    }

    private func finished(_ job: ExportJob) -> some View {
        VStack(spacing: 8) {
            Label("已存進相簿「Looks」", systemImage: "photo.on.rectangle").font(Tokens.Font.value)
                .foregroundStyle(Tokens.Palette.textSecondary).accessibilityIdentifier("export.album")
        HStack(spacing: 10) {
            ShareLink(items: job.items.map(\.output)) {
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
}
