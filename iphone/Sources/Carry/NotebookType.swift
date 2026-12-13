import SwiftUI

extension Font {
  static func pantry(_ size: CGFloat) -> Font {
    .custom("CarryPantry-Bold", size: size, relativeTo: .title)
  }

  static func gram(_ size: CGFloat, relativeTo style: TextStyle = .body) -> Font {
    .custom("CarryGramSoft-Regular", size: size, relativeTo: style)
  }

  static let gramField = gram(20, relativeTo: .title3)
  static let gramBody = gram(17.5)
  static let gramLabel = gram(15.5, relativeTo: .subheadline)
  static let gramNote = gram(13.5, relativeTo: .footnote)
  static let gramCaption = gram(13, relativeTo: .caption)
  static let gramAction = Font.custom("CarryGramSoft-Bold", size: 18, relativeTo: .headline)
  static let gramTab = Font.custom("CarryGramSoft-Bold", size: 13, relativeTo: .caption)
  static let gramTotal = Font.custom("CarryGramSoft-Bold", size: 20, relativeTo: .title3)
}
