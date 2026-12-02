import AVKit
import Flutter
import UIKit

/// The system AirPlay button, inside a platform view.
///
/// `AVRoutePickerView` is Apple's interface: it opens its panel to
/// choose where to play — speaker, TV, headphones — and moves the whole app's
/// audio output, including libmpv's. No
/// authorization is needed: it's the same button the system apps use.
///
/// Unlike glass, here the touch must arrive: it's a button.
final class RoutePickerView: NSObject, FlutterPlatformView {
  private let picker: AVRoutePickerView

  init(frame: CGRect, args: Any?) {
    picker = AVRoutePickerView(frame: frame)
    let params = args as? [String: Any] ?? [:]
    picker.tintColor = RoutePickerView.color(params["tint"]) ?? .white
    picker.activeTintColor = RoutePickerView.color(params["activeTint"]) ?? .systemBlue
    // Audio only: without it, the panel would put TVs at the top for video.
    picker.prioritizesVideoDevices = false
    picker.backgroundColor = .clear
    super.init()
  }

  func view() -> UIView { picker }

  private static func color(_ value: Any?) -> UIColor? {
    guard let n = value as? NSNumber else { return nil }
    let argb = n.uint32Value
    return UIColor(
      red: CGFloat((argb >> 16) & 0xFF) / 255,
      green: CGFloat((argb >> 8) & 0xFF) / 255,
      blue: CGFloat(argb & 0xFF) / 255,
      alpha: CGFloat((argb >> 24) & 0xFF) / 255
    )
  }
}

final class RoutePickerViewFactory: NSObject, FlutterPlatformViewFactory {
  static let viewType = "crocuta/route_picker"

  func create(
    withFrame frame: CGRect,
    viewIdentifier viewId: Int64,
    arguments args: Any?
  ) -> FlutterPlatformView {
    RoutePickerView(frame: frame, args: args)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}
