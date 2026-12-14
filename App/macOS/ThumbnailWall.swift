import SwiftUI
import AppKit
import LooksEngine

/// 縮圖牆：整批即時跟著 Look 變。單擊選取（⌘、⇧ 多選），雙擊進單張。
struct ThumbnailWall: View {
    let session: EditSession
    @State private var size: Double = 190
    @State private var anchor: UUID?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
                    ForEach(session.sections) { section in
                        Section {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size * 1.4), spacing: 12)], spacing: 12) {
                                ForEach(section.photos) { e in cell(e) }
                            }
                        } header: {
                            header(section)
                        }
                    }
                }
                .padding(16)
            }
            sizeBar
        }
        .accessibilityIdentifier("wall")
    }

    private func header(_ s: EhSection) -> some View {
        HStack(spacing: 12) {
            Image(systemName: s.symbol).font(.system(size: 14, weight: .semibold)).accessibilityHidden(true)
            Text("\(s.photos.count)").font(Tokens.Font.value)
            if let d = s.detail {
                Text(d).font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary).lineLimit(1)
            } else if s.groupIndex != nil, s.title.contains(" ") {
                Text(s.title.split(separator: " ").last.map(String.init) ?? "")
                    .font(Tokens.Font.caption).foregroundStyle(Tokens.Palette.textTertiary)
            }
            if let g = s.groupIndex, session.step == .look {
                LooksSlider(value: session.groupStrengthBinding(g), range: 0...100, label: .icon("dial.low"),
                            title: "\(s.title)強度", format: { "\(Int($0))%" },
                            onEditingChanged: { if !$0 { session.endEditing() } })
                    .frame(width: 220)
            }
            Spacer()
        }
        .foregroundStyle(s.id == "review" ? Tokens.Palette.warning : Tokens.Palette.textSecondary)
        .padding(.vertical, 4).padding(.horizontal, 6)
        .background(Tokens.Palette.background)
        .accessibilityIdentifier("wall.header.\(s.id)")
    }

    private func cell(_ e: PhotoEntry) -> some View {
        WallCell(session: session, entry: e, onClick: click)
    }

    private func click(_ e: PhotoEntry) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if session.selection.contains(e.id), session.selection.count > 1 {
                session.selection.remove(e.id)
            } else {
                session.selection.insert(e.id)
            }
            session.currentID = e.id
        } else if flags.contains(.shift), let a = anchor ?? session.currentID {
            let list = session.orderedPhotos.map(\.id)
            if let i = list.firstIndex(of: a), let j = list.firstIndex(of: e.id) {
                session.selection = Set(list[min(i, j)...max(i, j)])
                session.currentID = e.id
            }
        } else {
            session.select(e.id)
            anchor = e.id
        }
    }

    private var sizeBar: some View {
        HStack(spacing: 10) {
            if session.selection.count > 1 {
                Text("\(session.selection.count)").font(Tokens.Font.value)
                    .padding(.horizontal, 10).padding(.vertical, 4).glassEffect(.regular, in: Capsule())
                    .accessibilityLabel("已選 \(session.selection.count) 張")
            }
            Spacer()
            Image(systemName: "square.grid.3x3").font(.system(size: 11)).foregroundStyle(Tokens.Palette.textTertiary)
            Slider(value: $size, in: 120...320).frame(width: 140)
                .accessibilityLabel("縮圖大小").accessibilityIdentifier("wall.size")
            Image(systemName: "square.grid.2x2").font(.system(size: 13)).foregroundStyle(Tokens.Palette.textTertiary)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

/// 一格自己讀選取狀態，換選取時只有它自己重繪。
private struct WallCell: View {
    let session: EditSession
    let entry: PhotoEntry
    let onClick: (PhotoEntry) -> Void

    var body: some View {
        let selected = session.selection.contains(entry.id)
        VStack(spacing: 4) {
            PhotoThumb(session: session, entry: entry, selected: selected)
            if entry.needsReview, let flag = entry.reason {
                FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
            }
        }
        .onTapGesture(count: 2) {
            session.select(entry.id)
            session.showWall = false
        }
        .onTapGesture { onClick(entry) }
        .photoMenu(session, selected ? session.selection : [entry.id])
    }
}
