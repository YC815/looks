import Foundation

public struct PhotoRef: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var source: String
    public var delta = PhotoDelta()
    public init(id: UUID = UUID(), source: String) {
        self.id = id
        self.source = source
    }
}

public struct PhotoGroup: Codable, Sendable, Equatable {
    public var label: String
    public var photoIDs: [UUID]
    public var strengthScale: Double
    public init(label: String, photoIDs: [UUID] = [], strengthScale: Double = 1) {
        self.label = label
        self.photoIDs = photoIDs
        self.strengthScale = strengthScale
    }
}

public struct BatchSession: Codable, Sendable, Equatable {
    public var photos: [PhotoRef] = []
    public var groups: [PhotoGroup] = []
    public var representativeIDs: [UUID] = []
    public init() {}
}
