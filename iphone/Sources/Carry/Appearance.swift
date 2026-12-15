import SwiftUI

enum Appearance: String {
  case system, light, dark

  var colorScheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
}

extension Color {
  private typealias RGB = (CGFloat, CGFloat, CGFloat)

  private static func adaptive(light: RGB, dark: RGB) -> Color {
    Color(uiColor: UIColor { traits in
      let (red, green, blue) = traits.userInterfaceStyle == .dark ? dark : light
      return UIColor(red: red, green: green, blue: blue, alpha: 1)
    })
  }

  static let paper = adaptive(light: (1, 0.988, 0.957), dark: (0.085, 0.095, 0.12))
  static let ink = adaptive(light: (0.16, 0.15, 0.12), dark: (0.97, 0.95, 0.9))
  static let pencil = adaptive(light: (0.16, 0.33, 0.8), dark: (0.56, 0.73, 1))
  static let rust = adaptive(light: (0.75, 0.3, 0.18), dark: (1, 0.62, 0.46))
  static let rule = adaptive(light: (0.83, 0.86, 0.88), dark: (0.27, 0.3, 0.36))
  static let muted = adaptive(light: (0.43, 0.42, 0.39), dark: (0.72, 0.71, 0.68))
  static let highlighter = adaptive(light: (1, 0.8, 0), dark: (0.68, 0.48, 0.06))
  static let panelShade = Color(uiColor: UIColor { traits in
    UIColor.black.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.55 : 0.2)
  })
}
