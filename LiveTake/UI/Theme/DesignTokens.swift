import SwiftUI

enum DesignTokens {
    static let gridSpacing: CGFloat = 2
    static let chipCornerRadius: CGFloat = 8
    static let minTapTarget: CGFloat = 44

    // Semantic system surfaces
    static let pageBackground = Color(.systemBackground)
    static let groupedBackground = Color(.systemGroupedBackground)
    static let secondarySurface = Color(.secondarySystemGroupedBackground)
    static let tertiaryFill = Color(.tertiarySystemFill)

    // Functional signal colors
    static let liveAccent = Color.accentColor
    static let verifiedGreen = Color(.systemGreen)
    static let cautionOrange = Color(.systemOrange)
    static let errorRed = Color(.systemRed)
}
