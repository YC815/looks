import Foundation
import Testing
@testable import LooksEngine

@Suite("Look 檔相容")
struct LookFileCompatTests {
    private func decode(_ json: String) throws -> Look { try LookFile.decode(Data(json.utf8)) }

    @Test func oldFileWithoutSchemaVersionAndMissingFieldsDecodesWithNeutralDefaults() throws {
        let look = try decode("""
        {"id":"4C00C5E0-0000-4000-8000-000000000001","name":"舊檔","basic":{"vibrance":0.25}}
        """)
        #expect(look.name == "舊檔")
        #expect(look.basic.vibrance == 0.25)
        #expect(look.basic.exposure == 0, "同一層缺的欄位為中性")
        #expect(look.curves == Curves())
        #expect(look.mixer == ColorMixer())
        #expect(look.grading == ColorGrading())
        #expect(look.texture == Texture())
        #expect(look.masks.isEmpty)
        #expect(look.baseLUT == nil)
    }

    @Test func olderSchemaVersionDecodes() throws {
        let look = try decode("""
        {"schemaVersion":0,"id":"4C00C5E0-0000-4000-8000-000000000002","name":"v0","texture":{"grain":0.4}}
        """)
        #expect(look.texture.grain == 0.4)
        #expect(look.texture.vignette == 0)
        #expect(look.basic == BasicAdjustments())
    }

    @Test func newerSchemaVersionThrows() {
        let json = #"{"schemaVersion":\#(LookFile.schemaVersion + 1),"name":"未來"}"#
        #expect(throws: LookFileError.newerSchema(found: LookFile.schemaVersion + 1, supported: LookFile.schemaVersion)) {
            try decode(json)
        }
    }

    @Test func roundTripWritesSchemaVersionAndKeepsEverything() throws {
        var look = Look(name: "來回")
        look.basic.vibrance = 0.3
        look.grading.shadows.hue = 200
        look.curves.luma = [CurvePoint(x: 0, y: 0.05), CurvePoint(x: 1, y: 1)]
        let data = try LookFile.encode(look)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"schemaVersion\" : \(LookFile.schemaVersion)"))
        #expect(try LookFile.decode(data) == look)
    }
}
