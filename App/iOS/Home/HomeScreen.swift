import SwiftUI
import PhotosUI
import LooksEngine

struct HomeScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var picked: [PhotosPickerItem] = []

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Looks").font(.system(size: 34, weight: .bold))
                    .padding(.top, 8)
                pickTile
                if !model.unfinished.isEmpty {
                    // 一排橫捲：不管有幾個，只佔一張卡片的高度，「我的 Look」不被推到下面。
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(model.unfinished.enumerated()), id: \.element.id) { i, snap in
                                UnfinishedCard(snapshot: snap, index: i)
                                    .containerRelativeFrame(.horizontal) { w, _ in model.unfinished.count == 1 ? w - 40 : w * 0.78 }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.horizontal, -20)
                    .scrollClipDisabled()
                }
                lookGrid
            }
            .padding(.horizontal, 20).padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .overlay { if flow.importing { importOverlay } }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            Task { await open(items) }
        }
    }

    private func open(_ items: [PhotosPickerItem]) async {
        flow.importing = true
        let urls = await PhotoImporter.load(items)
        flow.importing = false
        picked = []
        guard !urls.isEmpty else { return }
        model.open(urls: urls)
        flow.lookEditSessionID = nil
    }

    // MARK: 選照片

    private var pickTile: some View {
        PhotosPicker(selection: $picked, maxSelectionCount: 200, matching: .images, photoLibrary: .shared()) {
            ZStack {
                RoundedRectangle(cornerRadius: 32, style: .continuous).fill(
                    LinearGradient(colors: [Color(white: 0.24), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                VStack(spacing: 14) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48, weight: .light))
                    Text("選照片").font(.system(size: 22, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            .frame(height: 168)
            .contentShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("選照片")
        .accessibilityIdentifier("home.pick")
    }

    private var importOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            ProgressView().controlSize(.large).padding(28)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24))
        }
        .accessibilityIdentifier("home.importing")
    }

    // MARK: 我的 Look

    private var lookGrid: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的 Look").font(.system(size: 20, weight: .semibold))
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(model.library.all) { item in
                    Button { model.sheet = .lookDetail(item.id) } label: { lookTile(item) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.name)
                        .accessibilityIdentifier("home.look.\(item.name)")
                }
                Button { model.sheet = .newLook } label: { addTile }
                    .buttonStyle(.plain)
                    .accessibilityLabel("新增 Look")
                    .accessibilityIdentifier("home.newLook")
            }
        }
    }

    private func lookTile(_ item: LookItem) -> some View {
        VStack(spacing: 6) {
            PhotoCell(image: model.library.thumbnail(item.id), radius: 18)
            Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }

    private var addTile: some View {
        VStack(spacing: 6) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    Image(systemName: "plus").font(.system(size: 28, weight: .light)).foregroundStyle(.secondary)
                }
                .background(RoundedRectangle(cornerRadius: 18).fill(.quaternary.opacity(0.5)))
            Text(" ").font(.system(size: 13))
        }
        .contentShape(Rectangle())
    }
}

/// 沒存完的工作：一張卡片，點了回到離開時的步驟。
struct UnfinishedCard: View {
    let snapshot: SessionSnapshot
    var index = 0
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow
    @State private var thumb: CGImage?
    @State private var confirmDiscard = false

    var body: some View {
        HStack(spacing: 14) {
            Button {
                flow.lookEditSessionID = nil
                model.resume(snapshot)
            } label: {
                HStack(spacing: 14) {
                    PhotoCell(image: thumb, aspect: 1, radius: 14).frame(width: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(snapshot.photos.count) 張").font(.system(size: 17, weight: .semibold))
                        Text("\(snapshot.step.title)・\(snapshot.savedAt.formatted(.relative(presentation: .named).locale(Locale(identifier: "zh-Hant"))))")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill").font(.system(size: 28)).foregroundStyle(.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("未完成")
            .accessibilityValue("\(snapshot.photos.count) 張，\(snapshot.step.title)")
            .accessibilityIdentifier("home.unfinished.\(index)")
            Button { confirmDiscard = true } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("捨棄").accessibilityIdentifier("home.unfinished.discard.\(index)")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.quaternary.opacity(0.5)))
        .confirmationDialog("捨棄未完成的工作", isPresented: $confirmDiscard, titleVisibility: .hidden) {
            Button("捨棄", role: .destructive) { model.discardUnfinished(snapshot.id) }
            Button("取消", role: .cancel) {}
        }
        .task {
            guard let first = snapshot.photos.first else { return }
            let path = first.path
            thumb = await Task.detached { PhotoLoader.thumbnail(URL(fileURLWithPath: path), edge: 160) }.value
        }
    }
}
