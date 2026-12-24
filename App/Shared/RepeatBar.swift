import SwiftUI

/// One short bar per repeat: finished ones full, the current one filling up.
struct RepeatBar: View {
    /// The repeat the runner is on, from 1.
    let rep: Int
    let repeats: Int
    /// Share of the current repeat done, 0 to 1.
    let share: Double
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        HStack(spacing: repeats > 10 ? 2 : 3) {
            ForEach(1...max(1, repeats), id: \.self) { i in
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.25))
                        Capsule().fill(tint)
                            .frame(width: proxy.size.width * (i < rep ? 1 : (i == rep ? min(1, max(0, share)) : 0)))
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Repeat \(rep) of \(repeats)"))
    }
}
