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
                            ForEach(section.photos) { e in row(e).id(e.id) }
                        } header: {
                            header(section)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .onChange(of: session.currentID) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .accessibilityIdentifier("filmstrip")
    }

    private func header(_ s: EhSection) -> some View {
        HStack(spacing: 6) {
            Image(systemName: s.symbol).font(.system(size: 12, weight: .semibold))
            Text("\(s.photos.count)").font(Tokens.Font.value)
            Spacer()
            if let g = s.groupIndex {
                Text("\(Int(session.groupStrengthBinding(g).wrappedValue))%")
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            }
        }
        .foregroundStyle(s.id == "review" ? Tokens.Palette.warning : Tokens.Palette.textSecondary)
        .padding(.vertical, 6).padding(.horizontal, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.background.opacity(0.92))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.title)
        .accessibilityValue("\(s.photos.count) 張")
        .accessibilityIdentifier("section.\(s.id)")
    }

    private func row(_ e: PhotoEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            PhotoThumb(session: session, entry: e, selected: e.id == session.currentID)
            if e.needsReview, let flag = e.reason {
                FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
            }
        }
        .onTapGesture { session.select(e.id) }
        .photoMenu(session, [e.id])
    }
}

typealias EhSection = EditSession.Section
