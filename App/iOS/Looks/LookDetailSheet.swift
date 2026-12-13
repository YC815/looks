import SwiftUI
import PhotosUI
import LooksEngine

/// Look 詳情：大預覽、名稱、按鈕列。內建的不能改名、不能刪。
struct LookDetailSheet: View {
    let lookID: UUID
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var name = ""
    @State private var preview: CGImage?
    @State private var confirmDelete = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var shareURL: URL?
    @FocusState private var nameFocused: Bool

    private var item: LookItem? { model.library.item(lookID) }

    var body: some View {
        VStack(spacing: 18) {
            Group {
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(1.5, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxHeight: 360)
            .accessibilityIdentifier("detail.preview")
            nameField
            actions
            Spacer(minLength: 0)
        }
        .padding(20).padding(.top, 8)
        .presentationDetents([.large])
        .task {
            name = item?.name ?? ""
            await render()
            shareURL = makeShareFile()
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { await open(items) }
        }
        .confirmationDialog("刪除「\(item?.name ?? "")」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                try? model.library.delete(lookID)
                model.sheet = nil
            }
        }
    }

    @ViewBuilder private var nameField: some View {
        if item?.isBuiltin == false {
            TextField("名稱", text: $name)
                .font(.system(size: 22, weight: .semibold)).multilineTextAlignment(.center)
                .focused($nameFocused).submitLabel(.done)
                .onSubmit { try? model.library.rename(lookID, to: name.trimmingCharacters(in: .whitespaces)) }
                .accessibilityIdentifier("detail.name")
        } else {
            Text(item?.name ?? "").font(.system(size: 22, weight: .semibold)).accessibilityIdentifier("detail.name")
        }
    }

    // MARK: 按鈕列

    private var actions: some View {
        HStack(spacing: 10) {
            if let s = model.session, let item {
                Button { s.applyLook(item); s.step = .look; model.sheet = nil } label: { label("套用", "photo.on.rectangle") }
                    .accessibilityLabel("套到照片").accessibilityIdentifier("detail.apply")
            } else {
                PhotosPicker(selection: $picked, maxSelectionCount: 200, matching: .images, photoLibrary: .shared()) {
                    label("套用", "photo.on.rectangle")
                }
                .accessibilityLabel("套到照片").accessibilityIdentifier("detail.apply")
            }
            Button { edit() } label: { label("編輯", "slider.horizontal.3") }
                .accessibilityLabel("編輯").accessibilityIdentifier("detail.edit")
            Button { duplicate() } label: { label("複製", "plus.square.on.square") }
                .accessibilityLabel("複製").accessibilityIdentifier("detail.duplicate")
            if let shareURL {
                ShareLink(item: shareURL) { label("分享", "square.and.arrow.up") }
                    .accessibilityLabel("分享").accessibilityIdentifier("detail.share")
            }
            if item?.isBuiltin == false {
                Button { confirmDelete = true } label: { label("刪除", "trash") }
                    .accessibilityLabel("刪除").accessibilityIdentifier("detail.delete")
            }
        }
        .buttonStyle(.plain)
    }

    nonisolated private func label(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 20))
            Text(title).font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.quaternary.opacity(0.6)))
        .contentShape(Rectangle())
    }

    // MARK: 動作

    private func render() async {
        guard let look = item?.look else { return }
        let sample = model.sample
        preview = await Task.detached { RenderEngine.shared.thumbnail(of: sample, look: look, edge: 760) }.value
    }

    private func makeShareFile() -> URL? {
        guard let item else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("LookShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(item.name).\(LookFile.fileExtension)")
        try? model.library.exportFile(lookID, to: url)
        return url
    }

    private func duplicate() {
        if let new = try? model.library.duplicate(lookID) {
            model.library.refreshThumbnails(sample: model.sample)
            model.sheet = .lookDetail(new.id)
        }
    }

    private func edit() {
        guard let item else { return }
        if let s = model.session {
            s.applyLook(item)
            s.step = .look
            s.tool = .basic
            model.sheet = nil
        } else {
            model.sheet = nil
            flow.startLookEdit(item, model: model)
        }
    }

    private func open(_ items: [PhotosPickerItem]) async {
        guard let item else { return }
        let urls = await PhotoImporter.load(items)
        picked = []
        guard !urls.isEmpty else { return }
        var o = LaunchOptions(arguments: [])
        o.look = item.name
        o.step = .look
        model.sheet = nil
        flow.lookEditSessionID = nil
        model.open(urls: urls, applying: o)
    }
}
