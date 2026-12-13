import Foundation

/// 單張相對整批的額外差異。
public struct PhotoDelta: Codable, Sendable, Equatable {
    public var application = LookApplication(strength: 0, warmth: 0, brightness: 0)
    public var look: Look?
    public init() {}

    public var isEmpty: Bool {
        application == LookApplication(strength: 0, warmth: 0, brightness: 0) && look == nil
    }
}
