import SwiftUI
import UIKit

enum AkibaruTheme {
    static let groupedBackground = Color(uiColor: .systemGroupedBackground)
    static let secondaryGroupedBackground = Color(uiColor: .secondarySystemGroupedBackground)

    static let accent = Color.accentColor
    static let attention = Color.orange
    static let success = Color.green
    static let danger = Color.red
    static let muted = Color(uiColor: .secondaryLabel)

    static let terminalBackgroundColor = Color(red: 0.043, green: 0.051, blue: 0.071) // #0B0D12
    static let terminalBackground = UIColor(red: 0.043, green: 0.051, blue: 0.071, alpha: 1.0)
    static let terminalForeground = UIColor(red: 0.910, green: 0.930, blue: 0.965, alpha: 1.0)
}
