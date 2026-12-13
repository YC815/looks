import SwiftUI
import LooksEngine

/// 縮圖牆：整批同時顯示，跟著 Look 與旋鈕即時變。分段標題上有該組的強度滑桿。
struct PhoneWall: View {
    let session: EditSession
    @Environment(PhoneFlow.self) private var flow
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 6), count: session.photos.count > 9 ? 4 : 3) }

    var body: some View {
        VStack(spacing: 0) {
            HStack { AddPhotosButton(session: session); Spacer(); SelectToggle() }.padding(.horizontal, 10).frame(height: 36)
            grid
            SelectionBar(session: session)
        }
        .onDisappear { flow.selecting = false; flow.picked = [] }
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                ForEach(session.sections) { section in
                    Section {
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(section.photos) { cell($0) }
                        }
                    } header: { header(section) }
                }
            }
            .padding(.horizontal, 14)
        }
        .scrollIndicators(.hidden)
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
        .padding(.horizontal, 10).frame(height: 44)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityIdentifier("wall.header.\(s.id)")
    }

    private func cell(_ e: PhotoEntry) -> some View {
        let selected = e.id == session.currentID
        return Button {
            if flow.selecting { flow.tap(e.id); return }
            session.select(e.id)
            withAnimation(Tokens.Motion.spring) { session.showWall = false }
        } label: {
            PhotoCell(image: session.preview.thumbs[e.id], radius: 8)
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
