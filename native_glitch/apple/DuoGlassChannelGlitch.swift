import CoreText
import Flutter
import UIKit

struct DuoGlassTabGlitch: Identifiable {
  let id: Int
  let code: Int
  let label: String
}

enum DuoGlassFontGlitch {
  private static let descriptor: CTFontDescriptor? = {
    let key = FlutterDartProject.lookupKey(
      forAsset: "packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf")
    guard let path = Bundle.main.path(forResource: key, ofType: nil),
      let descriptors = CTFontManagerCreateFontDescriptorsFromURL(URL(fileURLWithPath: path) as CFURL)
        as? [CTFontDescriptor]
    else { return nil }
    return descriptors.first
  }()

  static func uiFont(size: CGFloat, filled: Bool) -> UIFont? {
    guard let descriptor else { return nil }
    var font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
    if filled {
      let variation = [NSNumber(value: 0x4649_4C4C): NSNumber(value: 1.0)] as CFDictionary
      let varied = CTFontDescriptorCreateWithAttributes([kCTFontVariationAttribute: variation] as CFDictionary)
      font = CTFontCreateCopyWithAttributes(font, size, nil, varied)
    }
    return font as UIFont
  }

  static func glyph(_ code: Int) -> String {
    guard let scalar = UnicodeScalar(code) else { return " " }
    return String(Character(scalar))
  }
}
