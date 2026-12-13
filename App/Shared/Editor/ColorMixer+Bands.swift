import LooksEngine

extension ColorMixer {
    var bands: [BandAdjustment] { [red, orange, yellow, green, aqua, blue, purple, magenta] }

    mutating func setBand(_ i: Int, _ body: (inout BandAdjustment) -> Void) {
        var b = bands[i]
        body(&b)
        switch i {
        case 0: red = b
        case 1: orange = b
        case 2: yellow = b
        case 3: green = b
        case 4: aqua = b
        case 5: blue = b
        case 6: purple = b
        default: magenta = b
        }
    }
}
