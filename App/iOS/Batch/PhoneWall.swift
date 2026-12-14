import SwiftUI
import LooksEngine

/// 縮圖牆：整批同時顯示，跟著 Look 與旋鈕即時變。分段標題上有該組的強度滑桿。
struct PhoneWall: View {
    let session: EditSession
    @Environment(PhoneFlow.self) private var flow
    private static let gap: CGFloat = 6
    private static let headerHeight: CGFloat = 44
    private static let sectionGap: CGFloat = 14
    private static let sidePadding: CGFloat = 14

    /// 欄數與格子高度。從 2 欄試到 4 欄，取第一個「整面牆放得下、格子又不太扁」的：格子把可用高度吃滿，照片是主角。
    /// 哪個都放不下（張數很多）就用 3 欄（超過 9 張用 4 欄）近正方形，靠捲動。
    static func layout(available: CGFloat, width: CGFloat, sections: [Int], count: Int) -> (columns: Int, height: CGFloat) {
        let n = CGFloat(sections.count)
        for columns in 2...4 {
            let colW = (width - 2 * sidePadding - CGFloat(columns - 1) * gap) / CGFloat(columns)
            let rows = sections.reduce(0) { $0 + ($1 + columns - 1) / columns }
            guard rows > 0, colW > 0 else { continue }
            let chrome = n * (headerHeight + sectionGap) + max(n - 1, 0) * sectionGap + CGFloat(rows - sections.count) * gap
            let fit = (available - chrome - 8) / CGFloat(rows)
            // 太扁的格子照片裁切太多；太高的格子封頂在寬的 1.7 倍。
            if fit >= colW * 0.8 { return (columns, min(fit, colW * 1.7)) }
        }
        let columns = count > 9 ? 4 : 3
        return (columns, (width - 2 * sidePadding - CGFloat(columns - 1) * gap) / CGFloat(columns))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack { AddPhotosButton(session: session); Spacer(); SelectToggle() }.padding(.horizontal, 10).frame(height: 36)
            grid
            SelectionBar(session: session)
        }
        .onDisappear { flow.selecting = false; flow.picked = [] }
    }

    private var grid: some View {
        GeometryReader { geo in
            let fit = Self.layout(available: geo.size.height, width: geo.size.width,
                                  sections: session.sections.map { $0.photos.count }, count: session.photos.count)
            let h = fit.height
            let columns = Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: fit.columns)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.sectionGap, pinnedViews: [.sectionHeaders]) {
                    ForEach(session.sections) { section in
                        Section {
                            LazyVGrid(columns: columns, spacing: Self.gap) {
                                ForEach(section.photos) { cell($0, height: h) }
                            }
                        } header: { header(section) }
                    }
                }
                .padding(.horizontal, Self.sidePadding)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityIdentifier("wall")
        .task { session.scheduleRender() }
    }

    private func header(_ s: EditSession.Section) -> some View {
        HStack(spacing: 10) {
            Image(systemName: s.symbol).font(.system(size: 14, weight: .semibold))
            Text("\(s.photos.count)").font(Tokens.Font.value)
            if let g = s.groupIndex {
                LooksSlider(value: session.groupStrengthBinding(g), range: 0...100,
                            title: "\(s.title)強度", format: { "\(Int($0))%" }, resetTo: 100, showsValue: false,
                            onEditingChanged: session.editingChanged)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(s.id == "review" ? Tokens.Palette.warning : Tokens.Palette.textSecondary)
        .padding(.horizontal, 10).frame(height: Self.headerHeight)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityIdentifier("wall.header.\(s.id)")
    }

    private func cell(_ e: PhotoEntry, height: CGFloat) -> some View {
        let selected = e.id == session.currentID
        return Button {
            if flow.selecting { flow.tap(e.id); return }
            session.select(e.id)
            withAnimation(Tokens.Motion.spring) { session.showWall = false }
        } label: {
            PhotoCell(image: session.preview.thumbs[e.id], radius: 8, height: height)
                .overlay(alignment: .bottomTrailing) { PickMark(id: e.id) }
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.white : .clear, lineWidth: 2.5))
                .overlay(alignment: .topTrailing) {
                    if session.isEdited(e.id) {
                        Image(systemName: "pencil.circle.fill").symbolRenderingMode(.palette)
                            .foregroundStyle(.black, .white).font(.system(size: 18)).padding(4)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if e.needsReview, let flag = e.reason {
                        Image(systemName: flag.symbol).font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Tokens.Palette.warning).padding(5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if session.isEdited(e.id) {
                Button("清掉差異", systemImage: "xmark.circle") { session.clearDelta([e.id]) }
            }
            if session.photos.count > 1 {
                Button("移出這批", systemImage: "minus.circle", role: .destructive) { session.removePhotos([e.id]) }
            }
        }
        .accessibilityLabel("照片 \(e.name)")
        .accessibilityValue(session.isEdited(e.id) ? "有差異" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("wall.\(e.name)")
    }
}

/// 代表照：同步預覽，點了換主照片。長按：清掉差異、移出這批。
struct PhoneRepStrip: View {
    let session: EditSession

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(session.representativeIDs, id: \.self) { id in
                    if let e = session.entry(id) { cell(e) }
                }
                if session.photos.count > session.representativeIDs.count { moreChip }
            }
            .padding(.horizontal, 3).padding(.vertical, 3)
        }
        .frame(height: 50)
    }

    /// 其餘的照片在縮圖牆：點了打開縮圖牆。
    private var moreChip: some View {
        Button { withAnimation(Tokens.Motion.spring) { session.showWall = true } } label: {
            Text("+\(session.photos.count - session.representativeIDs.count)")
                .font(Tokens.Font.value).foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("其餘 \(session.photos.count - session.representativeIDs.count) 張").accessibilityIdentifier("rep.more")
    }

    private func cell(_ e: PhotoEntry) -> some View {
        let selected = e.id == session.currentID
        return Button { session.select(e.id); Haptics.snap() } label: {
            ZStack {
                if let img = session.preview.thumbs[e.id] {
                    Image(decorative: img, scale: 1).resizable().scaledToFill()
                } else {
                    Rectangle().fill(Tokens.Palette.surface)
                }
            }
            .frame(width: e.isPortrait ? 34 : 58, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.white : Tokens.Palette.hairline, lineWidth: selected ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if session.isEdited(e.id) {
                    Circle().fill(.white).frame(width: 8, height: 8).padding(3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if session.isEdited(e.id) {
                Button("清掉差異", systemImage: "xmark.circle") { session.clearDelta([e.id]) }
            }
            Button("移出這批", systemImage: "minus.circle", role: .destructive) { session.removePhotos([e.id]) }
        }
        .accessibilityLabel("代表照 \(e.name)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("rep.\(e.name)")
    }
}
