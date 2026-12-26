import SwiftUI

/// Colors and shared building blocks, so every screen looks like the same app.
enum Theme {
    static let teal = Color(red: 0.08, green: 0.72, blue: 0.65)
    static let blue = Color(red: 0.15, green: 0.39, blue: 0.92)
    static let heart = Color(red: 0.93, green: 0.26, blue: 0.36)
    static let flame = Color(red: 1.0, green: 0.58, blue: 0.0)
    static let energy = Color(red: 0.98, green: 0.45, blue: 0.09)
    static let climb = Color(red: 0.49, green: 0.36, blue: 0.86)

    static let gradient = LinearGradient(colors: [teal, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let background = Color(.systemGroupedBackground)
    static let cardBackground = Color(.secondarySystemGroupedBackground)
}

extension View {
    /// A rounded panel on the grouped background.
    func card(padding: CGFloat = 16) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// A small titled number with an icon, used in grids.
struct StatTile<Footer: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let value: String
    var unit: String?
    @ViewBuilder let footer: Footer

    init(icon: String, tint: Color, title: String, value: String, unit: String? = nil, @ViewBuilder footer: () -> Footer = { EmptyView() }) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.value = value
        self.unit = unit
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            footer
        }
        .card(padding: 14)
    }
}

/// A number with a caption underneath, used in rows of two to four.
struct Metric: View {
    let value: String
    let label: String
    var font: Font = .system(.title3, design: .rounded).weight(.semibold)

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Section heading used above cards.
struct SectionTitle: View {
    let text: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text)
                .font(.title3.bold())
            Spacer()
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.top, 4)
    }
}
