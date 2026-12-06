import JellyfinMusicCore
import SwiftUI

extension RGBColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

extension RGBColor {
    func mixed(toward other: RGBColor) -> RGBColor {
        RGBColor(red: (red + other.red) / 2, green: (green + other.green) / 2, blue: (blue + other.blue) / 2)
    }
}
