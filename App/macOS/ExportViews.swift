import SwiftUI
import AppKit
import LooksEngine

/// 存檔頁中間的版面。單張顯示整張成品（原比例、預覽解析度）；多張用縮圖格，張數少時格子放大。
enum ExportLayout: Equatable {
    case single
    case grid(tile: CGFloat)

    init(photoCount: Int) {
        switch photoCount {
        case ...1: self = .single
        case 2...4: self = .grid(tile: 300)
        default: self = .grid(tile: 160)
        }
    }
}

/// 步驟三中間：成品與每張存檔狀態。按住看原圖。
struct ExportOverview: View {
    let session: EditSession
    @State private var peek: UUID?

    var body: some View {
        Group {
            switch ExportLayout(photoCount: session.orderedPhotos.count) {
            case .single: single
            case .grid(let tile): grid(tile)
            }
        }
        .accessibilityIdentifier("export.overview")
        .task { session.scheduleRender() }
    }

    /// 單張：用編輯畫面同一張全幅預覽，不裁切。
    @ViewBuilder private var single: some View {
        if let e = session.orderedPhotos.first {
            let preview = session.preview
            let shown = peek == e.id && preview.originalPhotoID == e.id ? preview.original : nil
            ZStack {
                if let img = shown ?? (preview.photoID == e.id ? preview.image : nil) {
                    Image(decorative: img, scale: 1).resizable().interpolation(.high).scaledToFit()
                        .overlay { statusMark(session.currentExport?.statuses[e.id]) }
                } else {
                    ProgressView()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { peek = $0 ? e.id : nil })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(e.name)
            .accessibilityValue(statusText(session.currentExport?.statuses[e.id]))
        }
    }

    private func grid(_ tile: CGFloat) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tile, maximum: tile * 1.5), spacing: 12)], spacing: 12) {
                ForEach(session.orderedPhotos) { e in cell(e) }
            }
            .padding(16)
        }
    }

    private func cell(_ e: PhotoEntry) -> some View {
        let status = session.currentExport?.statuses[e.id]
        return ZStack {
            PhotoThumb(session: session, entry: e)
            if peek == e.id, let small = e.small, let cg = RenderEngine.shared.cgImage(small) {
                Image(decorative: cg, scale: 1).resizable().scaledToFill()
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .overlay { statusMark(status) }
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(Tokens.Palette.clipHighlight, lineWidth: isFailed(status) ? 2.5 : 0))
        .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { peek = $0 ? e.id : nil })
    }

    private func statusText(_ s: ExportJob.Status?) -> String {
        switch s {
        case .running: "存檔中"
        case .done: "已存"
        case .failed: "失敗"
        default: ""
        }
    }

    private func isFailed(_ s: ExportJob.Status?) -> Bool { if case .failed = s { true } else { false } }

    @ViewBuilder private func statusMark(_ s: ExportJob.Status?) -> some View {
        switch s {
        case .running: ProgressView().controlSize(.small).padding(10).glassEffect(.regular, in: Circle())
        case .done:
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.black, Tokens.Palette.green).font(.system(size: 28))
        case .failed:
            Image(systemName: "exclamationmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.white, Tokens.Palette.clipHighlight).font(.system(size: 28))
        default: EmptyView()
        }
    }
}

/// 步驟三右欄：張數、去向、進度、主按鈕。
struct ExportInspector: View {
    let session: EditSession
    @Environment(AppModel.self) private var model

    private var count: Int { session.readyPhotos.count }
    /// 只認跟現在畫面一致的那一份；改過就當作還沒存。執行中的照常顯示進度。
    private var job: ExportJob? { session.export?.isRunning == true ? session.export : session.currentExport }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(count)").font(.system(size: 44, weight: .semibold).monospacedDigit())
                Text("張").foregroundStyle(Tokens.Palette.textSecondary)
                Spacer()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("張數").accessibilityValue("\(count)")
            .accessibilityIdentifier("export.count")
            destination
            if let item = session.library.item(session.activeSourceID) {
                Label(item.name, systemImage: "camera.filters").foregroundStyle(Tokens.Palette.textSecondary)
            }
            if session.lookModified {
                Button { model.sheet = .saveLook } label: {
                    Label("存成 Look", systemImage: "plus.square.on.square").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered).accessibilityIdentifier("export.saveLook")
            }
            Spacer()
            controls
        }
        .padding(20)
        .onChange(of: job?.isFinished ?? false) { _, done in if done { model.finishedExport() } }
    }

    /// 即將寫出的資料夾：指定過就是它，否則各張原資料夾旁的 `Looks`。
    private var destinationDirs: [URL] {
        if let dir = session.exportDirectory { return [dir] }
        let dirs = Set(session.readyPhotos.map {
            $0.url.deletingLastPathComponent().appendingPathComponent("Looks", isDirectory: true).path
        })
        return dirs.sorted().map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// 整列是按鈕：點了選別的資料夾（選過之後之後都寫到那裡）。存檔中不能改。
    private var destination: some View {
        let dirs = destinationDirs
        let title = dirs.count == 1 ? dirs[0].lastPathComponent : "Looks"
        return Button { session.chooseExportFolder() } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Label(title, systemImage: "folder")
                        .font(.system(size: 15, weight: .medium))
                    ForEach(dirs.prefix(3), id: \.self) { d in
                        Text((d.path as NSString).abbreviatingWithTildeInPath).font(Tokens.Font.caption)
                            .foregroundStyle(Tokens.Palette.textTertiary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.textTertiary).padding(.top, 4)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.m).fill(.quaternary.opacity(0.4)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(job?.isRunning == true)
        .accessibilityLabel("存檔位置")
        .accessibilityValue(dirs.map { ($0.path as NSString).abbreviatingWithTildeInPath }.joined(separator: "、"))
        .accessibilityHint("選擇別的資料夾")
        .accessibilityIdentifier("export.destination")
    }

    @ViewBuilder private var controls: some View {
        if let job, job.isRunning {
            VStack(spacing: 12) {
                ProgressView(value: job.progress)
                    .accessibilityLabel("存檔進度").accessibilityValue("\(job.doneCount)/\(job.items.count)")
                    .accessibilityIdentifier("export.progress")
                HStack {
                    Text("\(job.doneCount)/\(job.items.count)").font(Tokens.Font.value)
                    Spacer()
                    Button("取消") { job.stop() }.accessibilityIdentifier("export.cancel")
                }
            }
        } else if let job, !job.failedIDs.isEmpty {
            PrimaryButton(title: "重試 \(job.failedIDs.count) 張", symbol: "arrow.clockwise") { job.retryFailed() }
                .accessibilityIdentifier("export.retry")
        } else if let job, job.isFinished {
            VStack(spacing: 12) {
                Label("完成", systemImage: "checkmark.circle.fill").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.green).accessibilityIdentifier("export.done")
                Button { reveal(job) } label: {
                    Label("在 Finder 顯示", systemImage: "magnifyingglass").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered).accessibilityIdentifier("export.reveal")
            }
        } else {
            PrimaryButton(title: "存 \(count) 張", symbol: nil) { session.beginExport() }
                .disabled(count == 0 || session.isAnalyzing)
                .accessibilityIdentifier("export.start")
        }
    }

    private func reveal(_ job: ExportJob) {
        NSWorkspace.shared.activateFileViewerSelecting(job.items.prefix(1).map(\.output))
    }
}
