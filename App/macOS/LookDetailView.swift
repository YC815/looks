import SwiftUI
import UniformTypeIdentifiers
import LooksEngine

/// Look 詳情：大預覽、名稱、按鈕列。內建的不能改名、不能刪。
struct LookDetailView: View {
    let lookID: UUID
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var preview: CGImage?
    @State private var confirmDelete = false
    @FocusState private var nameFocused: Bool

    private var item: LookItem? { model.library.item(lookID) }

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Spacer()
                Button { model.sheet = nil } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("關閉").accessibilityIdentifier("detail.close")
            }
            Group {
                if let preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(1.5, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .frame(maxHeight: 380)
            nameField
            actions
        }
        .padding(24)
        .frame(width: 560)
        .task(id: lookID) {
            name = item?.name ?? ""
            preview = nil
            await render()
        }
        .onDisappear { commitName() }
        .confirmationDialog("刪除「\(item?.name ?? "")」？", isPresented: $confirmDelete) {
            Button("刪除", role: .destructive) {
                try? model.library.delete(lookID)
                model.sheet = nil
            }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder private var nameField: some View {
        if item?.isBuiltin == false {
            TextField("名稱", text: $name)
                .textFieldStyle(.plain).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                .focused($nameFocused)
                .onSubmit { commitName() }
                .onChange(of: nameFocused) { if !$1 { commitName() } }
                .accessibilityIdentifier("detail.name")
        } else {
            Text(item?.name ?? "").font(.title2.weight(.semibold)).accessibilityIdentifier("detail.name")
        }
    }

    /// 名稱改了就存；空白不存。按 Enter、點到別處、關閉視窗都會存。
    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let item, !item.isBuiltin, !trimmed.isEmpty, trimmed != item.name else { return }
        try? model.library.rename(lookID, to: trimmed)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            button("套到照片", "photo.on.rectangle", id: "apply") { apply(edit: false) }
            button("編輯", "slider.horizontal.3", id: "edit") { apply(edit: true) }
            button("複製", "plus.square.on.square", id: "duplicate") {
                commitName()
                if let new = try? model.library.duplicate(lookID) {
                    model.library.refreshThumbnails(sample: model.sample)
                    model.sheet = .lookDetail(new.id)
                }
            }
            button("匯出", "square.and.arrow.up", id: "export") {
                commitName()
                if let url = FilePicker.save(name: item?.name ?? "Look", type: .lookFile) {
                    try? model.library.exportFile(lookID, to: url)
                }
            }
            if item?.isBuiltin == false {
                button("刪除", "trash", id: "delete") { confirmDelete = true }
            }
        }
    }

    private func button(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 18))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(title)
        .accessibilityIdentifier("detail.\(id)")
    }

    private func render() async {
        guard let look = item?.look else { return }
        let sample = model.sample
        preview = await Task.detached { RenderEngine.shared.thumbnail(of: sample, look: look, edge: 760) }.value
    }

    private func apply(edit: Bool) {
        guard let item else { return }
        if let s = model.session {
            s.applyLook(item)
            s.step = .look
            model.sheet = nil
            return
        }
        let urls = FilePicker.openPhotos()
        guard !urls.isEmpty else { return }
        var o = LaunchOptions(arguments: [])
        o.look = item.name
        o.step = .look
        model.sheet = nil
        model.open(urls: urls, applying: o)
    }
}
