import SwiftUI

/// The two things the app's ribbon needs from the rest of the app.
@MainActor final class VoiceMeterState: ObservableObject {
    static let shared = VoiceMeterState()
    @Published var level: Float = 0
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}
