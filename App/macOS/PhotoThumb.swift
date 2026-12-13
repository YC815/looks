import SwiftUI
import LooksEngine

/// 左欄與縮圖牆共用的縮圖：4:3 框、選中外框、差異與已看記號。
struct PhotoThumb: View {
    let session: EditSession
    let entry: PhotoEntry
    var selected = false
    var height: CGFloat? = nil

    var body: some View {
        Color.clear.aspectRatio(4 / 3, contentMode: .fit).overlay { ZStack {
            Rectangle().fill(Tokens.Palette.surface)
            if let img = session.preview.thumbs[entry.id] {
                Image(decorative: img, scale: 1).resizable().scaledToFill()
                    .transition(.opacity)
            } else if entry.status == .failed {
                Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Tokens.Palette.textTertiary)
            } else {
                ProgressView().controlSize(.small)
            }
        }.clipped() }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(selected ? Color.white : Tokens.Palette.hairline, lineWidth: selected ? 2.5 : 1))
        .overlay(alignment: .topTrailing) { topMark.padding(6) }
        .overlay(alignment: .bottomLeading) {
            if session.isEdited(entry.id) {
                Image(systemName: "pencil.circle.fill")
                    .symbolRenderingMode(.palette).foregroundStyle(.black, .white)
                    .font(.system(size: 16)).padding(6)
                    .accessibilityLabel("有差異")
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.name)
        .accessibilityValue([selected ? "已選" : nil, entry.needsReview ? entry.reason?.label : nil,
                             session.isEdited(entry.id) ? "有差異" : nil].compactMap { $0 }.joined(separator: "，"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { session.select(entry.id) }
        .accessibilityIdentifier("photo.\(entry.name)")
    }

    @ViewBuilder private var topMark: some View {
        if entry.needsReview && session.reviewed.contains(entry.id) {
            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.black, Tokens.Palette.green).font(.system(size: 16))
        } else if entry.needsReview {
            Image(systemName: "eye.circle.fill").symbolRenderingMode(.palette)
                .foregroundStyle(.black, Tokens.Palette.warning).font(.system(size: 16))
        }
    }
}

struct PhotoContextMenu: ViewModifier {
    let session: EditSession
    let ids: Set<UUID>

    func body(content: Content) -> some View {
        content.contextMenu {
            Button("清掉差異") { session.clearDelta(ids) }
                .disabled(!ids.contains { session.isEdited($0) })
            Button("移出這批", role: .destructive) { session.removePhotos(ids) }
                .disabled(session.photos.count <= ids.count)
        }
    }
}

extension View {
    func photoMenu(_ session: EditSession, _ ids: Set<UUID>) -> some View {
        modifier(PhotoContextMenu(session: session, ids: ids))
    }
}
