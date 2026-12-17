import Foundation

/// 分析用的所有門檻。起始值來自 docs/tech-design.md 第 4、5 節。
///
/// 校準紀錄（2026-12-13，samples/photos 20 張，iPhone 原檔）：
/// - 夜景：IMG_0953（BV -3.2）、IMG_9985（BV -1.9）是夜騎。0953 因長曝光，畫面中位亮度不低，
///   只看畫面抓不到，所以 EXIF BrightnessValue 權重最大（暗度 = (1 − BV)/3，上限 1）。其餘 18 張 BV ≥ 2.85，夜景分數 0。
/// - 夕陽：IMG_0046（16 時）、IMG_9554（17 時）落在時段內才超過 0.5；暖色像素佔比單獨不可靠
///   （IMG_1087 的青苔牆佔 40%），所以時段是主要條件。
/// - 逆光：20 張中 8 張成立（0046、0594、0739、0779、1066、1073、1084、1097），背景中位亮度比主體高
///   1.9–5.5 EV，雙峰分離 3.8–6.6 EV。沒有刻意剪影。逆光時全域曝光與白點歸零，只留救前景。
/// - mixedLight：區塊間色偏差距在實拍是 0.4–1.3（日照與陰影本來就差很多），0.35 會讓 20 張全中，
///   1.0 仍有 5 張（0046、0594、0739、1073、8734），目視全是誤報：日照加陰影或夕陽加藍天，單一光源。
///   唯一真混合光的 IMG_9985（路燈＋車燈）只有 0.76，分不出來。2026-12-14 門檻提到 2.0（高於實拍最大值 1.27），20 張全不標。
/// - 白平衡：近中性像素在大面積有色物體（青苔牆、枯草）上會誤判，單軸修正量上限收在色溫 ±0.35、色調 ±0.25。
/// - 批次：20 張時間散在 10 天，20 分鐘切法會切成單張，之後靠合併距離 0.6 收回；日夜靠夜景分數
///   （權重 4、尺度 0.25）才分得開，其餘日間照片的重心距離都 < 0.6，合成一組。
public struct AnalysisTuning: Sendable {
    // MARK: 縮圖
    public var analysisLongEdge = 512.0

    // MARK: 白平衡
    /// 綠↔洋紅軸修正比例。
    public var tintCorrection = 0.9
    /// 藍↔黃軸修正比例：一般、夕陽日出、夜景。
    public var warmthCorrectionNormal = 0.6
    public var warmthCorrectionSunset = 0.3
    public var warmthCorrectionNight = 0.2
    /// 近中性像素：Oklab 彩度上限、亮度範圍；第二輪以平均 (a,b) 為中心取半徑內。
    public var neutralChroma: Float = 0.06
    public var neutralRefineRadius: Float = 0.03
    public var neutralLightnessRange: ClosedRange<Float> = 0.35...0.92
    /// 暖色像素佔比落在此範圍內，藍黃軸修正量由 100% 線性降到 `contentWarmthKeep`。
    public var contentWarmFraction = 0.25...0.45
    public var contentWarmthKeep = 0.4
    /// 近中性像素佔比低於此值就不修白平衡。
    public var minNeutralFraction = 0.03

    // MARK: 曝光（線性亮度）
    /// 主體中位亮度的目標範圍（線性；0.18 ≈ 編碼後 0.46）。
    public var exposureTarget: ClosedRange<Double> = 0.13...0.26
    /// 夜景的目標範圍（只會往下拉，不往上拉）。
    public var nightExposureTarget: ClosedRange<Double> = 0.004...0.05
    public var maxExposureUp = 1.5
    public var maxExposureDown = 1.5
    public var nightMaxExposureDown = 0.0
    /// 提亮後第 99 百分位亮度不超過此值。
    public var highlightCeiling = 1.1
    /// 主體遮罩面積佔比的可用範圍；之外視為不可靠，改用中央加權。
    public var subjectAreaRange: ClosedRange<Double> = 0.02...0.7

    // MARK: 黑白點
    public var blackPercentile = 0.005
    public var whitePercentile = 0.995
    public var blackWhiteMaxMove = 0.7
    /// 白點拉伸倍率上限。
    public var maxWhiteGain = 1.25
    public var maxBlackPoint = 0.05

    // MARK: 逆光與剪影
    public var backlitGapEV = 1.5
    /// 雙峰：Otsu 分兩類，兩類各占至少此比例，平均相差至少此 EV。
    public var bimodalMinMass = 0.12
    public var bimodalSeparationEV = 1.8
    public var silhouetteMedian = 0.05
    /// 剪影：主體內亮度 EV 標準差低於此值視為沒細節；背景與主體至少差此 EV。
    public var silhouetteDetailEVStd = 0.9
    public var silhouetteGapEV = 3.0

    // MARK: 夜景與夕陽
    /// EXIF BrightnessValue 低於此值視為暗場景。
    public var nightBrightnessValue = 1.0
    public var nightISO = 640.0
    public var nightExposureTime = 1.0 / 40.0
    public var nightScoreThreshold = 0.5
    /// 夕陽：暖色像素佔比門檻與拍攝時段（時，24 小時制）。
    public var sunsetWarmFraction = 0.25
    public var sunsetHours: [ClosedRange<Double>] = [5.0...7.5, 16.5...19.5]
    public var sunsetScoreThreshold = 0.5

    // MARK: 模糊
    /// 曝光時間（秒）達此值以上才可能是手持晃糊（1/20 秒）。
    public var blurSlowShutter = 1.0 / 20
    /// 縮圖 8×8 格中，銳利度排第幾名的那一格代表「畫面有沒有銳利處」（見 `SceneAnalysis.sharpness`）。
    public var blurTileRank = 6
    /// 該格銳利度低於此值才算糊。實拍 20 張：IMG_0953（1/15 秒）0.160；其餘 19 張 0.167–0.49，其中慢快門的只有 IMG_9985（1/25 秒夜騎，主體清楚）0.173。真正把 0953 與其他張分開的是快門門檻，清晰度只負責排除三腳架長曝光。
    public var blurMaxSharpness = 0.2

    // MARK: 標記
    /// 實拍 20 張的最大值 1.27（日照加陰影），門檻 2.0 只留給極端情況，寧可漏報。
    public var mixedLightSpread = 2.0
    public var mixedLightMinBlocks = 4
    public var largeExposureEV = 1.0
    public var largeWhiteBalance = 0.3
    public var clippedFraction = 0.05
    /// 0.75：兩個中等扣分（逆光＋過曝 = 0.70）剛好列入；0.7 會被浮點誤差（0.7000000000000001）漏掉。單一逆光（0.85）不列入。
    public var reviewConfidence = 0.75
    public var flagPenalty: [CorrectionFlag: Double] = [
        .backlit: 0.15, .silhouette: 0.35, .night: 0.10, .mixedLight: 0.2,
        .largeAdjustment: 0.2, .clipped: 0.15, .noMetadata: 0.05, .blurry: 0.3,
    ]

    // MARK: 批次
    public var groupTimeGap: TimeInterval = 20 * 60
    /// 特徵距離 = √(Σ wᵢ·(Δᵢ/sᵢ)² / Σ wᵢ)。順序：L均、a均、b均、L標準差、a標準差、b標準差、色溫、中位亮度、夜景分數、夕陽分數。
    public var featureScales: [Double] = [0.15, 0.04, 0.04, 0.08, 0.03, 0.03, 0.3, 0.2, 0.25, 0.3]
    public var featureWeights: [Double] = [1, 1, 1, 0.5, 0.5, 0.5, 0.5, 1, 4, 3]
    /// 相鄰兩張距離超過此值就切開。
    public var groupCutDistance = 1.5
    /// 兩組重心距離低於此值就合併（再不夠就一路合併到組數上限）。
    public var groupMergeDistance = 0.6
    public var maxGroups = 5
    /// 2–3 張不分組。
    public var minPhotosToGroup = 4
    public var nightStrengthFloor = 0.4
    public var otherStrengthFloor = 0.6
    /// 強度每單位特徵距離降低的比例。
    public var strengthFalloff = 0.35
    public var representativeRange = 3...5
    /// 標籤「室內／陰影」：天空佔比低、亮度低；光源偏冷算陰影。
    public var enclosedSkyFraction = 0.03
    public var enclosedMedianLuma = 0.42
    public var shadeIlluminant = -0.05
    /// 共同目標範圍取各張數值的這兩個百分位。
    public var targetPercentiles = (0.2, 0.8)

    // MARK: 光線（亮部、陰影）
    /// 統一到範圍：校正後的 Oklab L 第 2 百分位低於下限才提陰影、第 98 百分位高於上限才壓亮部；範圍內不動。
    /// 夜景、剪影、已救前景的照片不動（暗是光線個性，或救前景已處理）。
    public var toneShadowFloor = 0.06
    public var toneShadowMax = 0.3
    public var toneHighlightCeiling = 0.95
    public var toneHighlightMax = 0.4

    public static let standard = AnalysisTuning()
    public init() {}
}
