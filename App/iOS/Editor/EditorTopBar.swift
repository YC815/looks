import SwiftUI

/// 頂列：上一步、步驟指示、復原重做、存檔。
struct EditorTopBar: View {
    let session: EditSession
    var onSave: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PhoneFlow.self) private var flow

    var body: some View {
        HStack(spacing: 8) {
            round("chevron.left", label: "上一步", id: "top.back", action: back)
            Spacer(minLength: 4)
            StepIndicator(session: session)
            Spacer(minLength: 4)
            trailing
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    // MARK: 右側

    @ViewBuilder private var trailing: some View {
        if session.step != .export {
            HStack(spacing: 0) {
                glassIcon("arrow.uturn.backward", label: "復原", id: "top.undo", enabled: session.history.canUndo) { session.undo() }
                glassIcon("arrow.uturn.forward", label: "重做", id: "top.redo", enabled: session.history.canRedo) { session.redo() }
            }
            .glassEffect(.regular, in: Capsule())
            if session.step == .look {
                if session.isBatch { wallToggle } else { AddPhotosButton(session: session) }
                savePill
            }
        }
    }

    private var wallToggle: some View {
        round(session.showWall ? "rectangle" : "square.grid.3x3", label: session.showWall ? "單張" : "縮圖牆", id: "top.wall") {
            withAnimation(Tokens.Motion.spring) { session.showWall.toggle() }
        }
    }

    private var savePill: some View {
        Button(action: onSave) {
            Text(flow.isLookEdit(session) ? "存 Look" : "存檔").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black).padding(.horizontal, 14).frame(height: 40)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(.white.opacity(0.92)).interactive(), in: Capsule())
        .accessibilityLabel(flow.isLookEdit(session) ? "存 Look" : "存檔")
        .accessibilityIdentifier("top.save")
    }

    private func glassIcon(_ symbol: String, label: String, id: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .foregroundStyle(enabled ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary)
                .frame(width: 40, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func round(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Tokens.Palette.textPrimary)
                .frame(width: 40, height: 40).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }

    // MARK: 返回

    private func back() {
        switch session.step {
        case .correction:
            if session.isBatch && !session.showWall {
                if let id = session.currentID { flow.seen.insert(id) }
                withAnimation(Tokens.Motion.spring) { session.showWall = true }
            } else {
                leave()
            }
        case .look:
            if flow.isLookEdit(session) { leave() } else {
                session.step = .correction
                if session.isBatch { session.showWall = true }
            }
        case .export:
            session.step = .look
        }
    }

    private func leave() {
        flow.lookEditSessionID = nil
        model.closeSession()
    }
}

/// 三段短條加目前步驟名。點前面的段回到那一步。
struct StepIndicator: View {
    let session: EditSession

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(EditStep.allCases) { step in
                    Capsule()
                        .fill(step.index <= session.step.index ? Tokens.Palette.fill : Tokens.Palette.track)
                        .frame(width: step == session.step ? 22 : 10, height: 6)
                }
            }
            if !(session.isBatch && session.step == .look) {
                Text(session.step.title).font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.textPrimary).lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 14).frame(height: 40)
        .glassEffect(.regular, in: Capsule())
        .animation(Tokens.Motion.spring, value: session.step)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("步驟")
        .accessibilityValue("\(session.step.index + 1) / 3 \(session.step.title)")
        .accessibilityIdentifier("top.step")
    }
}
