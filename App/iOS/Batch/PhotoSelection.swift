import SwiftUI
import PhotosUI

/// 批次裡多選照片：一個切換鈕、縮圖上的勾、底部「移出 N 張」。
/// 選錯一堆時不用一張一張長按。
struct SelectToggle: View {
    @Environment(PhoneFlow.self) private var flow

    var body: some View {
        Button { withAnimation(Tokens.Motion.fade) { flow.selecting.toggle(); flow.picked = [] }; Haptics.snap() } label: {
            HStack(spacing: 5) {
                Image(systemName: flow.selecting ? "xmark.circle.fill" : "checkmark.circle").font(.system(size: 18))
                Text(flow.selecting ? "完成" : "選取").font(Tokens.Font.caption)
            }
            .foregroundStyle(Tokens.Palette.textPrimary)
            .padding(.horizontal, 8).frame(height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(flow.selecting ? "結束選取" : "選取").accessibilityIdentifier("select.toggle")
    }
}

/// 縮圖右下角的勾（選取模式才顯示）。
struct PickMark: View {
    let id: UUID
    @Environment(PhoneFlow.self) private var flow

    var body: some View {
        if flow.selecting {
            let on = flow.picked.contains(id)
            Image(systemName: on ? "checkmark.circle.fill" : "circle").symbolRenderingMode(.palette)
                .foregroundStyle(on ? Color.black : Color.white, on ? Color.white : Color.white.opacity(0.7))
                .font(.system(size: 22)).padding(5)
                .shadow(color: .black.opacity(0.4), radius: 2)
        }
    }
}

/// 選取模式的底部列：清掉差異、移出。
struct SelectionBar: View {
    let session: EditSession
    @Environment(PhoneFlow.self) private var flow

    private var canRemove: Bool { !flow.picked.isEmpty && flow.picked.count < session.photos.count }

    var body: some View {
        if flow.selecting {
            HStack(spacing: 10) {
                Text("\(flow.picked.count)").font(Tokens.Font.value).frame(minWidth: 28)
                    .accessibilityIdentifier("select.count")
                Button { session.clearDelta(flow.picked); flow.picked = [] } label: {
                    Image(systemName: "xmark.circle").font(.system(size: 18)).frame(width: 52, height: 44)
                }
                .buttonStyle(.plain).disabled(flow.picked.isEmpty)
                .accessibilityLabel("清掉差異").accessibilityIdentifier("select.clear")
                Button(role: .destructive) {
                    session.removePhotos(flow.picked); flow.picked = []; flow.selecting = false; Haptics.commit()
                } label: {
                    Label("移出", systemImage: "minus.circle").font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain).foregroundStyle(canRemove ? Tokens.Palette.clipHighlight : Tokens.Palette.textTertiary)
                .disabled(!canRemove)
                .accessibilityIdentifier("select.remove")
            }
            .foregroundStyle(Tokens.Palette.textPrimary)
            .padding(.horizontal, 14)
            .glassEffect(.regular, in: Capsule())
            .padding(.horizontal, 12).padding(.bottom, 6)
        }
    }
}

/// 編輯到一半再加幾張：用現有工作階段的快照加上新照片重建，已調的校正與差異都保留。
struct AddPhotosButton: View {
    let session: EditSession
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var picked: [PhotosPickerItem] = []

    var body: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: max(200 - session.photos.count, 1), matching: .images) {
            Image(systemName: "photo.badge.plus").font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("加照片").accessibilityIdentifier("add.photos")
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task {
                let urls = await PhotoImporter.load(items)
                picked = []
                model.addToSession(urls: urls)
            }
        }
    }
}
