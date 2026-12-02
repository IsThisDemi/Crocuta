import Flutter
import UIKit

/// Apple's Liquid Glass (`UIGlassEffect`, iOS 26+) inside a platform
/// view, twin of the macOS version in `macos/Runner/GlassPlatformView.swift`.
///
/// Below iOS 26 it falls back to `UIBlurEffect`, so the chrome stays
/// readable on older systems instead of vanishing.
///
/// Two UIKit rules that are not optional here: the view's opacity must be
/// left at 1, and the corner radius is declared with
/// `cornerConfiguration`. Breaking either makes the glass look broken with
/// no error on screen.
class GlassPlatformView: NSObject, FlutterPlatformView {
  private let container: UIVisualEffectView

  init(frame: CGRect, args: Any?) {
    let params = args as? [String: Any] ?? [:]
    let radius = params["radius"] as? CGFloat ?? 20

    let capsule = params["capsule"] as? Bool ?? false
    let clear = params["clear"] as? Bool ?? false

    if #available(iOS 26.0, *) {
      // The "clear" glass is the lens Apple puts under the finger: almost no
      // material, just the refraction at the edges.
      let effect = UIGlassEffect(style: clear ? .clear : .regular)
      if let tint = params["tintArgb"] as? NSNumber {
        effect.tintColor = GlassPlatformView.color(from: tint.uint32Value)
      }
      container = UIVisualEffectView(effect: effect)
      // From iOS 26 the glass ignores `layer.cornerRadius` and takes a
      // default shape: the radius is declared with `cornerConfiguration`.
      // Clipping the layer, besides being unnecessary, cut off the reflections
      // the material draws just outside the edges.
      // The capsule follows the height by itself: the bar's lens grows and
      // shrinks, and a fixed radius mid-animation wouldn't hold up.
      container.cornerConfiguration = capsule
        ? .capsule() : .corners(radius: .fixed(Double(radius)))
    } else {
      container = UIVisualEffectView(
        effect: UIBlurEffect(style: .systemThinMaterialDark)
      )
      container.layer.cornerRadius = radius
      container.layer.cornerCurve = .continuous
      container.clipsToBounds = true
    }

    container.frame = frame

    // NO alpha, unlike the macOS version. Apple documents that an alpha < 1
    // on a UIVisualEffectView (or one of its ancestors) forces the system to
    // compose it in an offscreen pass, and the effect degrades to a flat
    // veil: it was the reason the fallback showed on iPhone instead of the
    // glass. The degree of transparency, if needed, goes on the effect's
    // tintColor.

    // The glass is decoration, not a control. Without this the platform
    // view intercepts touches and the GestureDetector above it no longer
    // receives the tap: pressing the now-playing bar didn't open the
    // player.
    container.isUserInteractionEnabled = false

    // Always the dark variant. On iOS 26 the glass adapts to what is behind
    // it, and over a light cover it switched to light glass, even in a dark
    // app: the bar and the now-playing song turned milky. On the Mac the
    // same is achieved by NSApp.appearance = darkAqua.
    container.overrideUserInterfaceStyle = .dark

    container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    super.init()
  }

  private static func color(from argb: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255,
      green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255
    )
  }

  func view() -> UIView { container }
}

class GlassPlatformViewFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "crocuta/native_glass"

  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    GlassPlatformView(frame: frame, args: args)
  }

  // On iOS the protocol wants it non-optional, unlike macOS.
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}
