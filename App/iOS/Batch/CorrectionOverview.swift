import SwiftUI
import LooksEngine

/// 批次步驟一：只把沒把握的挑出來給你看，其餘縮在下面。
struct CorrectionOverview: View {
    let session: EditSession
    @Environment(PhoneFlow.self) private var flow

    private var review: [PhotoEntry] { session.photos.filter(\.needsReview) }
    private var fine: [PhotoEntry] { session.photos.filter { $0.status == .ready && !$0.needsReview } }
    private var failed: [PhotoEntry] { session.photos.filter { $0.status == .failed } }

    var body: some View { content.onDisappear { flow.selecting = false; flow.picked = [] } }

    private var content: some View {
        VStack(spacing: 8) {
            HStack { AddPhotosButton(session: session); Spacer(); SelectToggle() }.padding(.horizontal, 10).frame(height: 36)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if session.isAnalyzing { progress }
                    if !review.isEmpty { reviewSection }
                    if !fine.isEmpty || !failed.isEmpty { fineSection }
                }
                .padding(.horizontal, 14).padding(.top, 4)
            }
            .scrollIndicators(.hidden)
            SelectionBar(session: session)
            PrimaryButton(title: "下一步", symbol: "arrow.right") {
                session.step = .look
                session.showWall = false
            }
            .padding(.horizontal, 12).padding(.bottom, 6)
            .disabled(session.isAnalyzing && session.readyPhotos.isEmpty)
            .accessibilityIdentifier("correction.next")
        }
    }

    private var progress: some View {
        HStack(spacing: 10) {
            ProgressView(value: session.analysisProgress).tint(.white)
            Text("\(session.analysisDone)/\(session.analysisTotal)").font(Tokens.Font.value)
                .foregroundStyle(Tokens.Palette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("分析進度").accessibilityValue("\(session.analysisDone)/\(session.analysisTotal)")
        .accessibilityIdentifier("analysis.progress")
    }

    // MARK: 要看

    private var reviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("eye", "要看 \(review.count) 張", tone: Tokens.Palette.warning, id: "review")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 12) {
                ForEach(review) { reviewCell($0) }
            }
        }
    }

    private func reviewCell(_ e: PhotoEntry) -> some View {
        let seen = flow.seen.contains(e.id)
        return Button { open(e) } label: {
            VStack(spacing: 6) {
                PhotoCell(image: session.preview.thumbs[e.id], aspect: 4.0 / 3, fill: false, radius: 14)
                    .overlay(alignment: .topTrailing) { mark(seen) }
                    .overlay(alignment: .bottomTrailing) { PickMark(id: e.id) }
                if let flag = e.reason {
                    FlagBadge(text: flag.label, symbol: flag.symbol, tone: flag.isCaution ? .caution : .info)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("要看 \(e.name)")
        .accessibilityValue(seen ? "已看" : "")
        .accessibilityIdentifier("review.\(e.name)")
    }

    private func mark(_ seen: Bool) -> some View {
        Image(systemName: seen ? "checkmark.circle.fill" : "eye.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(seen ? Color.black : Color.black, seen ? Tokens.Palette.green : Tokens.Palette.warning)
            .font(.system(size: 24)).padding(6)
    }

    // MARK: 沒問題

    private var fineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("checkmark.circle", "\(fine.count) 張沒問題", tone: Tokens.Palette.textSecondary, id: "fine")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: review.isEmpty ? 3 : 6), spacing: 6) {
                ForEach(fine) { e in
                    Button { open(e) } label: {
                        PhotoCell(image: session.preview.thumbs[e.id], radius: review.isEmpty ? 10 : 6)
                            .overlay(alignment: .bottomTrailing) { PickMark(id: e.id) }
                    }
                        .buttonStyle(.plain)
                        .accessibilityLabel("照片 \(e.name)").accessibilityIdentifier("fine.\(e.name)")
                }
                ForEach(failed) { e in
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Tokens.Palette.textTertiary)
                        .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                        .background(Tokens.Palette.surface, in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("讀不出來 \(e.name)")
                }
            }
        }
    }

    private func header(_ symbol: String, _ title: String, tone: Color, id: String) -> some View {
        Label(title, systemImage: symbol).font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tone)
            .accessibilityIdentifier("correction.section.\(id)")
    }

    private func open(_ e: PhotoEntry) {
        if flow.selecting { flow.tap(e.id); return }
        session.select(e.id)
        withAnimation(Tokens.Motion.spring) { session.showWall = false }
    }
}
