import CoreImage
import Foundation
import Testing
@testable import LooksEngine

private func batch(day: Int, night: Int, faceIndex: Int? = nil) -> [BatchInput] {
    var inputs = [BatchInput]()
    let start = 1_790_000_000.0
    for i in 0..<(day + night) {
        let isNight = i >= day
        let level = Float(0.35 + 0.04 * Double(i % 4))
        let image = isNight ? Synthetic.nightScene() : Synthetic.gray(lo: 0.05, hi: level)
        let meta = PhotoMetadata(captureDate: Date(timeIntervalSince1970: start + Double(i) * 300 + (isNight ? 7200 : 0)),
                                 iso: isNight ? 1250 : 50, exposureTime: isNight ? 1 / 15 : 1 / 1000,
                                 brightnessValue: isNight ? -2 : 8)
        let faces = i == faceIndex ? [CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.3)] : []
        let provider = FixedMaskProvider(subject: nil, faces: faces)
        let analysis = PhotoAnalyzer(tuning: .standard, maskProvider: provider).analyze(image, metadata: meta)
        inputs.append(BatchInput(id: UUID(), analysis: analysis))
    }
    return inputs
}

// B7：白天＋夜騎混合批次至少 2 組，夜組強度低於日組，夜組不低於下限。
@Test func dayAndNightSplitIntoGroupsWithLowerNightStrength() throws {
    let inputs = batch(day: 6, night: 4)
    let result = BatchAnalyzer().analyze(inputs)
    #expect(result.groups.count >= 2)
    let night = try #require(result.groups.first { $0.label == "夜" })
    let day = try #require(result.groups.first { $0.label == "白天" })
    #expect(night.strengthScale < day.strengthScale)
    #expect(night.strengthScale >= AnalysisTuning.standard.nightStrengthFloor)
    #expect(day.strengthScale == 1)
    #expect(night.photoIDs.count == 4)
    #expect(result.groups.flatMap(\.photoIDs).count == inputs.count)
}

// B8：代表照 3–5 張，涵蓋每一組，有人臉的至少一張。
@Test func representativesCoverEveryGroupAndIncludeFaces() {
    let inputs = batch(day: 8, night: 4, faceIndex: 2)
    let result = BatchAnalyzer().analyze(inputs)
    let reps = Set(result.representativeIDs)
    #expect((3...5).contains(result.representativeIDs.count))
    #expect(reps.count == result.representativeIDs.count)
    for group in result.groups {
        #expect(!reps.isDisjoint(with: group.photoIDs), "\(group.label)")
    }
    #expect(reps.contains(inputs[2].id))
}

@Test func twoOrThreePhotosAreNotGrouped() {
    for n in [1, 2, 3] {
        let result = BatchAnalyzer().analyze(batch(day: n - 1, night: 1))
        #expect(result.groups.count == 1)
        #expect(result.groups[0].strengthScale == 1)
        #expect(result.groups[0].photoIDs.count == n)
    }
}

@Test func groupCountNeverExceedsLimit() {
    var tuning = AnalysisTuning()
    tuning.groupMergeDistance = 0  // 不靠相似度合併，只靠上限
    let result = BatchAnalyzer(tuning: tuning).analyze(batch(day: 14, night: 6))
    #expect(result.groups.count <= tuning.maxGroups)
    #expect(result.representativeIDs.count <= 5)
}

@Test func applyWritesGroupsIntoSession() {
    let inputs = batch(day: 5, night: 3)
    var session = BatchSession()
    let result = BatchAnalyzer().analyze(inputs)
    result.apply(to: &session)
    #expect(session.groups == result.groups)
    #expect(session.representativeIDs == result.representativeIDs)
}

@Test func harmonizeOnlyTouchesPhotosOutsideTheRange() {
    var inputs = batch(day: 6, night: 0)
    inputs[0].analysis.features.blackLevel = 0.04  // 遠高於其他張
    let result = BatchAnalyzer().analyze(inputs)
    let changed = inputs.filter { result.corrections[$0.id]! != $0.analysis.correction }
    #expect(changed.map(\.id).contains(inputs[0].id))
    #expect(changed.count <= 2)  // 範圍取 20%–80% 分位：另一端的離群值也可能被調
    #expect(result.corrections[inputs[0].id]!.blackPoint.value > inputs[0].analysis.correction.blackPoint.value)
}
