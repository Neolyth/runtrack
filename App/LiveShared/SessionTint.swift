import RunTrackCore
import SwiftUI

extension SessionKind {
    var tint: Color {
        switch self {
        case .easy, .shakeout: return Theme.teal
        case .strides: return Color(red: 0.2, green: 0.62, blue: 0.85)
        case .long: return Theme.blue
        case .tempo, .threshold, .progression: return Theme.energy
        case .intervals: return Theme.heart
        case .racePace: return Theme.climb
        case .race: return Theme.flame
        }
    }
}
