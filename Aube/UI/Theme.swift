import SwiftUI

enum Theme {
    static let accent = Color("Accent")
    static let night = Color(red: 0.11, green: 0.11, blue: 0.24)
    static let plum = Color(red: 0.32, green: 0.22, blue: 0.44)
    static let coral = Color(red: 0.91, green: 0.41, blue: 0.38)
    static let glow = Color(red: 1.0, green: 0.91, blue: 0.73)

    static let sky = LinearGradient(colors: [night, plum], startPoint: .top, endPoint: .bottom)
}
