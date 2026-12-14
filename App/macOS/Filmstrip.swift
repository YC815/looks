import SwiftUI
import LooksEngine

/// 左欄：依分組分段，沒把握的排最上面並帶原因。
struct Filmstrip: View {
    let session: EditSession

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                    ForEach(session.sections) { section in
                        Section {
                            ForEach(section.photos) { e in FilmstripRow(session: session, entry: e) }
                        } header: {
                            header(section)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .onChange(of: session.currentID) { _, id in reveal(id, proxy) }
            .onAppear { reveal(session.currentID, proxy) }
        }
        .accessibilityIdentifier("filmstrip")
    }

    /// 捲到目前這張。不用動畫、不在版面計算當下呼叫：懶載入容器在動畫與版面同時進行時
    /// 重複估高，會讓主執行緒卡在 placeSubviews（開關縮圖牆後選畫面外的縮圖會觸發）。
    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
    }

    private func header(_ s: EhSection) -> some View {
        HStack(spacing: 6) {
            Image(systemName: s.symbol).font(.system(size: 12, weight: .semibold))
            Text("\(s.photos.count)").font(Tokens.Font.value)
            if let d = s.detail {
                Text(d).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary).lineLimit(1)
            } else if s.groupIndex != nil, s.title.contains(" ") {
                Text(s.title.split(separator: " ").last.map(String.init) ?? "")
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            }
            Spacer()
            if let g = s.groupIndex {
                Label("\(Int(session.groupStrengthBinding(g).wrappedValue))%", systemImage: "dial.low")
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            }
        }
        .foregroundStyle(s.id == "review" ? Tokens.Palette.warning : Tokens.Palette.textSecondary)
        .padding(.vertical, 6).padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.title)
        .accessibilityValue("\(s.photos.count) 張")
        .accessibilityIdentifier("section.\(s.id)")
    }
}

/// 一列自己讀 currentID，換張時只有它自己重繪（懶載入容器內的 closure 不會可靠追蹤）。
private struct FilmstripRow: View {
    let session: EditSession
    let entry: PhotoEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            PhotoThumb(session: session, entry: entry, selected: entry.id == session.currentID)
            if entry.needsReview, let flag = entry.reason {
                FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
            }
        }
        .onTapGesture { session.select(entry.id) }
        .photoMenu(session, [entry.id])
    }
}

typealias EhSection = EditSession.Section
