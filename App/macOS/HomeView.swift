import SwiftUI
import UniformTypeIdentifiers
import LooksEngine

/// 首頁：頂部主視覺（開啟照片）、繼續編輯、Look 庫。整個視窗都能拖照片進來。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    private let columns = [GridItem(.adaptive(minimum: 180, maximum: 240), spacing: 20)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                HomeHero(open: openPhotos, quick: quickPhotos)
                if !model.unfinished.isEmpty { unfinishedSection }
                lookSection(title: "我的 Look", items: model.library.custom, showAdd: true)
                lookSection(title: "內建", items: model.library.builtins, showAdd: false)
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 36)
            .frame(maxWidth: 1240)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay { if targeted { dropOverlay } }
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls: urls)
            return !urls.isEmpty
        } isTargeted: { targeted = $0 }
        .animation(Tokens.Motion.fade, value: targeted)
        .accessibilityIdentifier("home")
    }

    /// 「慢慢調」：開啟後直接進「找風格」。
    private func openPhotos() {
        let urls = FilePicker.openPhotos()
        if !urls.isEmpty { model.playOpen(urls: urls) }
    }

    /// 「快速出圖」：自動校正加上次的 Look，直接到匯出。
    private func quickPhotos() {
        let urls = FilePicker.openPhotos()
        if !urls.isEmpty { model.quickOpen(urls: urls) }
    }

    // MARK: 拖放

    private var dropOverlay: some View {
        ZStack {
            Color.accentColor.opacity(0.10)
            RoundedRectangle(cornerRadius: 28)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [10, 8]))
                .padding(16)
            Label("放開以開啟", systemImage: "photo.badge.plus")
                .font(.title2.weight(.semibold))
                .padding(.horizontal, 24).padding(.vertical, 14)
                .glassEffect(.regular, in: Capsule())
        }
        .allowsHitTesting(false)
    }

    // MARK: 繼續編輯

    private var unfinishedSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "繼續編輯", count: model.unfinished.count)
            ScrollView(.horizontal) {
                HStack(spacing: 16) {
                    ForEach(Array(model.unfinished.enumerated()), id: \.element.id) { i, snap in
                        UnfinishedCard(snap: snap, index: i)
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: Look 庫

    private func lookSection(title: String, items: [LookItem], showAdd: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: title, count: items.count)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 22) {
                if showAdd { addTile }
                ForEach(items) { item in
                    LookTile(name: item.name, image: model.library.thumbnail(item.id)) {
                        model.sheet = .lookDetail(item.id)
                    }
                }
            }
        }
    }

    private var addTile: some View {
        Button { model.sheet = .newLook } label: {
            Color.clear
            .aspectRatio(4 / 3, contentMode: .fit)
            .overlay {
                VStack(spacing: 10) {
                    Image(systemName: "plus").font(.system(size: 28, weight: .light))
                    Text("新增 Look").font(.callout.weight(.medium))
                }
                .foregroundStyle(.secondary)
            }
            .background(RoundedRectangle(cornerRadius: 16).fill(.quaternary.opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(HoverLift())
        .accessibilityLabel("新增 Look")
        .accessibilityIdentifier("home.newLook")
    }
}

// MARK: - 主視覺

/// 頂部大卡：左邊標題、數字與主要動作；右邊三張 Look 縮圖扇形疊起來，一眼看出這是調色 app。
private struct HomeHero: View {
    @Environment(AppModel.self) private var model
    var open: () -> Void
    var quick: () -> Void

    private var fanImages: [CGImage] {
        let ids = model.library.builtins.map(\.id)
        let picks = [0, 2, 4].compactMap { ids.indices.contains($0) ? ids[$0] : nil }
        return picks.compactMap { model.library.thumbnail($0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Looks").font(.system(size: 52, weight: .bold, design: .rounded))
                HStack(spacing: 8) {
                    StatChip(value: model.library.all.count, unit: "個 Look", symbol: "swatchpalette")
                    if !model.unfinished.isEmpty {
                        StatChip(value: model.unfinished.count, unit: "批未完成", symbol: "clock.arrow.circlepath")
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Button(action: quick) {
                        Label("快速出圖", systemImage: "bolt.fill")
                            .font(.title3.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.extraLarge)
                    .help("每張自動校正，套上次的 Look，直接匯出")
                    .accessibilityIdentifier("home.quick")

                    Button(action: open) {
                        Label("慢慢調", systemImage: "square.grid.3x3.square")
                        .font(.title3.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.extraLarge)
                    .help("先挑風格，再慢慢微調")
                    .accessibilityIdentifier("home.drop")

                    Button {
                        if let url = FilePicker.open(types: [.lookFile]) { model.importLooks([url]) }
                    } label: {
                        Label("匯入 Look", systemImage: "square.and.arrow.down")
                            .padding(.horizontal, 6).padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.extraLarge)
                    .accessibilityIdentifier("home.importLook")
                }
            }
            .padding(36)
            Spacer(minLength: 0)
            fan.padding(.trailing, 56)
        }
        .frame(height: 300)
        .background { backdrop }
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(Color.white.opacity(0.08)))
    }

    /// 背景：第一張 Look 縮圖放大糊掉，壓一層由左往右的暗色漸層讓文字清楚。
    private var backdrop: some View {
        ZStack {
            Color(white: 0.12)
            if let image = fanImages.first {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .blur(radius: 50).saturation(1.3).opacity(0.75)
            }
            LinearGradient(colors: [Color.black.opacity(0.75), Color.black.opacity(0.35), Color.black.opacity(0.15)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .accessibilityHidden(true)
    }

    private var fan: some View {
        let images = fanImages
        let angles: [Double] = [-10, 0, 10]
        let offsets: [CGFloat] = [-120, 0, 120]
        return ZStack {
            ForEach(Array(images.enumerated()), id: \.offset) { i, image in
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .frame(width: 170, height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
                    .rotationEffect(.degrees(angles[i % 3]))
                    .offset(x: offsets[i % 3], y: i == 1 ? -8 : 10)
                    .zIndex(i == 1 ? 1 : 0)
            }
        }
        .frame(width: 420, height: 260)
        .accessibilityHidden(true)
    }
}

private struct StatChip: View {
    var value: Int
    var unit: String
    var symbol: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.caption)
            Text("\(value)").font(.callout.weight(.semibold).monospacedDigit())
            Text(unit).font(.callout)
        }
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(.regular, in: Capsule())
    }
}

private struct SectionHeader: View {
    var title: String
    var count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.title2.weight(.semibold))
            Text("\(count)").font(.callout.monospacedDigit()).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - 未完成卡片

private struct UnfinishedCard: View {
    @Environment(AppModel.self) private var model
    let snap: SessionSnapshot
    let index: Int
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SnapshotThumbs(snapshot: snap, count: 3, height: 110, radius: 12)
                .overlay(alignment: .topTrailing) { discardButton }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(snap.photos.count) 張").font(.system(size: 18, weight: .semibold).monospacedDigit())
                    Text(SnapshotSummary.detail(snap, library: model.library))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button("繼續") { model.resume(snap) }
                    .buttonStyle(.glassProminent)
                    .accessibilityIdentifier("home.resume.\(index)")
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(RoundedRectangle(cornerRadius: 20).fill(.quaternary.opacity(hovering ? 0.7 : 0.45)))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.white.opacity(0.06)))
        .onHover { hovering = $0 }
        .animation(Tokens.Motion.fade, value: hovering)
    }

    private var discardButton: some View {
        Button { model.discardUnfinished(snap.id) } label: {
            Image(systemName: "xmark").font(.caption.weight(.bold))
                .frame(width: 24, height: 24)
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
        .padding(6)
        .opacity(hovering ? 1 : 0.0001)
        .accessibilityLabel("捨棄")
        .accessibilityIdentifier("home.discard.\(index)")
    }
}

// MARK: - Look 方塊

/// 首頁的 Look 方塊：4:3 縮圖，名稱壓在底部漸層上，滑鼠移上去浮起。
struct LookTile: View {
    var name: String
    var image: CGImage?
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Color.clear
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    Text(name)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.65)],
                                                   startPoint: .top, endPoint: .bottom))
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(selected ? Color.accentColor : Color.white.opacity(0.1), lineWidth: selected ? 3 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(HoverLift())
        .accessibilityLabel(name)
        .accessibilityIdentifier("look.\(name)")
    }
}

/// 滑鼠移上去微微放大並加陰影，按下時縮一點。
private struct HoverLift: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverLiftBody(configuration: configuration)
    }

    private struct HoverLiftBody: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.97 : (hovering ? 1.03 : 1))
                .shadow(color: .black.opacity(hovering ? 0.35 : 0), radius: 14, y: 8)
                .onHover { hovering = $0 }
                .animation(Tokens.Motion.spring, value: hovering)
                .animation(Tokens.Motion.fade, value: configuration.isPressed)
        }
    }
}
