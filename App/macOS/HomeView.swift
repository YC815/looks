import SwiftUI
import UniformTypeIdentifiers
import LooksEngine

/// 首頁：拖放區、未完成、我的 Look。跟隨系統外觀。
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var targeted = false

    private let columns = [GridItem(.adaptive(minimum: 128, maximum: 160), spacing: 20)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                Text("Looks").font(.system(size: 34, weight: .bold))
                HStack(alignment: .top, spacing: 20) {
                    dropZone
                    if let snap = model.unfinished { unfinishedCard(snap) }
                }
                .frame(height: 220)
                VStack(alignment: .leading, spacing: 16) {
                    Text("我的 Look").font(.title3.weight(.semibold))
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                        ForEach(model.library.all) { item in
                            LookTile(name: item.name, image: model.library.thumbnail(item.id)) {
                                model.sheet = .lookDetail(item.id)
                            }
                        }
                        addTile
                    }
                }
            }
            .padding(40)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .accessibilityIdentifier("home")
    }

    private var dropZone: some View {
        Button {
            let urls = FilePicker.openPhotos()
            if !urls.isEmpty { model.open(urls: urls) }
        } label: {
            VStack(spacing: 14) {
                Image(systemName: "photo.badge.plus").font(.system(size: 44, weight: .light))
                Text("把照片拖進來").font(.title3.weight(.medium))
                Label("選擇", systemImage: "folder")
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .glassEffect(.regular.interactive(), in: Capsule())
            }
            .foregroundStyle(targeted ? Color.accentColor : .secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 24).fill(.quaternary.opacity(targeted ? 0.9 : 0.5)))
            .overlay(RoundedRectangle(cornerRadius: 24)
                .strokeBorder(targeted ? Color.accentColor : Color.secondary.opacity(0.35),
                              style: StrokeStyle(lineWidth: targeted ? 2.5 : 1.5, dash: [8, 6])))
            .contentShape(RoundedRectangle(cornerRadius: 24))
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { urls, _ in
            model.open(urls: urls)
            return !urls.isEmpty
        } isTargeted: { targeted = $0 }
        .animation(Tokens.Motion.fade, value: targeted)
        .accessibilityLabel("選擇照片")
        .accessibilityIdentifier("home.drop")
    }

    private func unfinishedCard(_ snap: SessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("未完成", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Button { model.discardUnfinished() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("捨棄").accessibilityIdentifier("home.discard")
            }
            Spacer()
            Text("\(snap.photos.count) 張").font(.system(size: 30, weight: .semibold).monospacedDigit())
            Text(snap.step.title).foregroundStyle(.secondary)
            Button { model.resume() } label: {
                Text("繼續").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .accessibilityIdentifier("home.resume")
        }
        .padding(20)
        .frame(width: 260)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 24).fill(.quaternary.opacity(0.5)))
    }

    private var addTile: some View {
        Button { model.sheet = .newLook } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: Tokens.Radius.m)
                    .fill(.quaternary.opacity(0.5))
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Image(systemName: "plus").font(.system(size: 26, weight: .light)).foregroundStyle(.secondary))
                Text(" ").font(.caption)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新增 Look")
        .accessibilityIdentifier("home.newLook")
    }
}

/// 首頁與詳情用的 Look 方塊，跟隨系統外觀。
struct LookTile: View {
    var name: String
    var image: CGImage?
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Color.clear.aspectRatio(1, contentMode: .fit).overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.m))
                .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.m)
                    .stroke(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 3 : 1))
                Text(name).font(.callout).lineLimit(1).foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("look.\(name)")
    }
}
