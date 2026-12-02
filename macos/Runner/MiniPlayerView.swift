import Cocoa
import SwiftUI

/// Mini player measurements. The window is a square plus a fixed strip
/// below the cover, and `MiniPlayerController` derives its height from the
/// width: that is why they live here, shared by the window and the view.
enum MiniPlayerLayout {
  /// The margin between the window edge and the blob: leaves room
  /// for the shadow, which follows the shape.
  static let inset: CGFloat = 0.04
  static let cornerRadius: CGFloat = 26

  static let defaultWidth: CGFloat = 248
  static let minWidth: CGFloat = 170
  static let maxWidth: CGFloat = 440

  /// The window is square: the blob fits entirely inside it.
  static func height(forWidth width: CGFloat) -> CGFloat { width }
}

/// The music at one instant, for the blob: it is `SpotMusic` in
/// lib/design/spot.dart. All 0-2 (the Settings slider goes up to
/// double): [pulse] the bass hits, [snap] the snare hits, [energy]
/// how full the sustained passage is.
struct SpotMusic {
  var pulse: Double = 0
  var snap: Double = 0
  var energy: Double = 0
  static let silent = SpotMusic()
}

/// The music of the whole track, as Dart sends it (MiniPlayerWindow.setMusic):
/// [rate] values per second from second zero.
struct SpotMusicTrack {
  let rate: Double
  let pulse: [Float]
  let snap: [Float]
  let energy: [Float]

  func at(_ t: Double) -> SpotMusic {
    let n = pulse.count
    guard n > 1, snap.count == n, energy.count == n else { return .silent }
    let p = min(max(t * rate, 0), Double(n - 1))
    let i = min(Int(p), n - 2)
    let k = p - Double(i)
    func lerp(_ x: [Float]) -> Double { Double(x[i]) * (1 - k) + Double(x[i + 1]) * k }
    return SpotMusic(pulse: lerp(pulse), snap: lerp(snap), energy: lerp(energy))
  }
}

enum MiniPlayerAction {
  case togglePlay, next, previous, close, expand
  case seek(Double)
}

/// The state the view shows, written by `MiniPlayerController`.
final class MiniPlayerModel: ObservableObject {
  @Published private(set) var title = ""
  @Published private(set) var artist = ""
  @Published private(set) var playing = false
  @Published private(set) var duration: Double = 0
  @Published private(set) var hasTrack = false
  @Published private(set) var artwork: NSImage?
  /// Changes with every cover: acts as the identity for the crossfade.
  @Published private(set) var artworkID = 0
  /// The track color and a second color from the cover (Blob).
  @Published private(set) var accent = Color(nsColor: MacchiaColors.fallback)
  @Published private(set) var second: Color?
  /// The cover address: the blob seed, the same the app uses
  /// for the same track.
  @Published private(set) var spotSeed = ""
  @Published var hovering = false
  /// When off screen the bar's TimelineView stops.
  @Published var visible = false

  // The position arrives every ~2 s: it is anchored to an instant and in
  // between it is advanced with time, as the Control Center does with
  // elapsedPlaybackTime + rate.
  @Published private(set) var anchorPosition: Double = 0
  @Published private(set) var anchorDate = Date()

  /// The music of the playing track, and how much it counts (the Settings
  /// slider). No @Published: the view reads it on every
  /// frame, no need to redraw when it arrives.
  var music: SpotMusicTrack?
  var musicIntensity: Double = 1

  /// The music at the track's current position: none when paused.
  func music(at date: Date) -> SpotMusic {
    guard playing, musicIntensity > 0, let music else { return .silent }
    let m = music.at(position(at: date))
    let k = musicIntensity
    return SpotMusic(pulse: m.pulse * k, snap: m.snap * k, energy: m.energy * k)
  }

  /// There is music to follow: the blob runs at sixty frames.
  var followsMusic: Bool { playing && musicIntensity > 0 && music != nil }

  var perform: (MiniPlayerAction) -> Void = { _ in }

  func apply(
    title: String, artist: String, playing: Bool, position: Double,
    duration: Double
  ) {
    if self.title != title { self.title = title }
    if self.artist != artist { self.artist = artist }
    if self.playing != playing { self.playing = playing }
    if self.duration != duration { self.duration = duration }
    if !hasTrack { hasTrack = true }
    anchorPosition = position
    anchorDate = Date()
  }

  func clear() {
    title = ""
    artist = ""
    playing = false
    duration = 0
    hasTrack = false
    anchorPosition = 0
    setArtwork(nil)
  }

  func setArtwork(_ image: NSImage?) {
    guard image !== artwork else { return }
    artwork = image
    artworkID += 1
  }

  func setPalette(seed: String, accent: NSColor?, second: NSColor?) {
    spotSeed = seed
    self.accent = Color(nsColor: accent ?? MacchiaColors.fallback)
    self.second = second.map { Color(nsColor: $0) }
  }

  func position(at date: Date) -> Double {
    guard playing else { return anchorPosition }
    let p = anchorPosition + date.timeIntervalSince(anchorDate)
    return duration > 0 ? min(p, duration) : p
  }

  func fraction(at date: Date) -> Double {
    duration > 0 ? min(max(position(at: date) / duration, 0), 1) : 0
  }

  /// The bar moves immediately: the Dart update that confirms it
  /// arrives up to 2 s later, and in the meantime it would jump back.
  func seek(toFraction fraction: Double) {
    guard duration > 0 else { return }
    let seconds = fraction * duration
    anchorPosition = seconds
    anchorDate = Date()
    perform(.seek(seconds))
  }
}

/// The mini player is a blob: the window has no rectangle, it has the
/// shape of the track's cover (the same blob it has in the app), and
/// floats on the desktop. Title and artist are centered at the bottom, on
/// a dark scrim inside the blob; the controls appear on mouse hover.
struct MiniPlayerView: View {
  @ObservedObject var model: MiniPlayerModel
  let menu: () -> NSMenu?

  private var reduceMotion: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  /// The seconds elapsed with the mini player in view: when hidden it stops, and
  /// the blob resumes from the pose it was in instead of jumping.
  private func liveTime(at date: Date, speed: Double) -> Double {
    MiniPlayerClock.shared.time(
      at: date, running: model.visible && !reduceMotion, speed: speed)
  }

  var body: some View {
    GeometryReader { geo in
      let side = min(geo.size.width, geo.size.height)
      let inset = side * MiniPlayerLayout.inset
      let spot = side - inset * 2
      // The blob always breathes, like all those in the app: one
      // frame every 1/30 of a second is enough for such slow movement, and
      // when hidden or with reduced motion the clock stops where it is.
      // With music as in the app (SpotMotionHost): bass hits
      // make it grow, the sustained passage runs the clock up to four
      // times; and sixty frames, because a hit lasts a tenth of a
      // second.
      TimelineView(
        .animation(
          minimumInterval: model.followsMusic ? 1.0 / 60 : 1.0 / 30,
          paused: !model.visible || reduceMotion)
      ) { context in
      let music = reduceMotion ? SpotMusic.silent : model.music(at: context.date)
      let shape = SpotShape(
        seed: model.spotSeed.isEmpty ? "crocuta" : model.spotSeed,
        time: liveTime(at: context.date, speed: 1 + 3 * music.energy),
        music: music)
      // Grow up to the window margin and no further: outside the
      // window the blob would be cut off.
      let swell = min(1 + 0.075 * min(music.pulse, 2), 1 / (1 - 2 * MiniPlayerLayout.inset))
      ZStack {
        // Underneath everything, as wide as the window: where there is no control
        // it drags. Inside the clipped blob the AppKit view did not
        // receive clicks, and the window did not move.
        WindowDragHandle(menu: menu)
          .frame(width: side, height: side)
          .position(x: side / 2, y: side / 2)

        ZStack {
          artworkImage
            .id(model.artworkID)
            .transition(.opacity.animation(.easeInOut(duration: 0.3)))
            .allowsHitTesting(false)

          // The scrim for the text: from the center down, ever darker.
          LinearGradient(
            stops: [
              .init(color: .clear, location: 0.38),
              .init(color: .black.opacity(0.55), location: 0.7),
              .init(color: .black.opacity(0.82), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
          )
          .allowsHitTesting(false)

          if model.hovering {
            Color.black.opacity(0.3).allowsHitTesting(false).transition(.opacity)
          }

          info(width: spot)

          if model.hovering {
            controls(size: spot).transition(.opacity)
            corners.transition(.opacity)
          }
        }
        .frame(width: spot, height: spot)
        .contentShape(shape)
        .clipShape(shape)
        .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.7).allowsHitTesting(false))
        .scaleEffect(swell)
        .position(x: side / 2, y: side / 2)
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .animation(.easeOut(duration: 0.4), value: model.spotSeed)
      }
    }
    .animation(.easeOut(duration: 0.18), value: model.hovering)
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder private var artworkImage: some View {
    if let image = model.artwork {
      Color.clear.overlay(
        Image(nsImage: image)
          .resizable()
          .interpolation(.high)
          .aspectRatio(contentMode: .fill)
      )
    } else {
      ZStack {
        model.accent.opacity(0.35)
        Image(systemName: "music.note")
          .font(.system(size: 48, weight: .regular))
          .foregroundStyle(.white.opacity(0.4))
      }
    }
  }

  /// Back, play, forward: at the center of the blob.
  private func controls(size: CGFloat) -> some View {
    HStack(spacing: size * 0.06) {
      TransportButton(symbol: "backward.fill", size: max(16, size * 0.085)) {
        model.perform(.previous)
      }
      SpotPlayButton(playing: model.playing, accent: model.accent, size: size * 0.26) {
        model.perform(.togglePlay)
      }
      TransportButton(symbol: "forward.fill", size: max(16, size * 0.085)) {
        model.perform(.next)
      }
    }
    .offset(y: -size * 0.06)
  }

  /// Close and return to the big app: top center, where the blob is
  /// full (the window corners are empty).
  private var corners: some View {
    VStack {
      HStack(spacing: 8) {
        CornerButton(symbol: "xmark", help: "Close Mini Player") {
          model.perform(.close)
        }
        CornerButton(
          symbol: "arrow.up.left.and.arrow.down.right",
          help: "Show Main Window"
        ) {
          model.perform(.expand)
        }
      }
      .padding(.top, 18)
      Spacer()
    }
  }

  /// Title and artist centered at the bottom, and below a short progress
  /// line: the blob narrows at the bottom, a wide line would stick out.
  private func info(width: CGFloat) -> some View {
    TimelineView(
      .animation(minimumInterval: 0.5, paused: !model.playing || !model.visible)
    ) { context in
      let now = context.date
      VStack(spacing: 2) {
        Spacer()
        Text(model.hasTrack ? model.title : "Not Playing")
          .font(MacchiaFont.font(size: max(15, width * 0.085), weight: 700, width: 75))
          .foregroundStyle(.white)
          .lineLimit(1)
          .allowsHitTesting(false)
        Group {
          if model.hovering && model.duration > 0 {
            Text(
              Self.format(model.position(at: now)) + "  /  "
                + Self.format(model.duration)
            )
            .monospacedDigit()
          } else {
            Text(model.artist).lineLimit(1)
          }
        }
        .font(MacchiaFont.font(size: max(11.5, width * 0.055), weight: 600, width: 90))
        .foregroundStyle(model.accent)
        .allowsHitTesting(false)
        ProgressBar(
          accent: model.accent,
          fraction: model.fraction(at: now),
          thick: model.hovering,
          enabled: model.duration > 0,
          onSeek: model.seek(toFraction:)
        )
        .frame(width: width * 0.46)
        .padding(.top, 4)
      }
      .padding(.horizontal, width * 0.16)
      .padding(.bottom, width * 0.1)
    }
  }

  private static func format(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}

/// Thin bar, thicker on hover; dragging it seeks within the track.
private struct ProgressBar: View {
  let accent: Color
  let fraction: Double
  let thick: Bool
  let enabled: Bool
  let onSeek: (Double) -> Void

  @State private var dragFraction: Double?

  var body: some View {
    GeometryReader { geo in
      let width = max(geo.size.width, 1)
      let shown = dragFraction ?? fraction
      let height: CGFloat = (thick || dragFraction != nil) ? 6 : 3
      ZStack(alignment: .leading) {
        Capsule().fill(.white.opacity(0.16))
        Capsule()
          .fill(accent)
          .frame(width: max(height, width * shown))
      }
      .frame(height: height)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            guard enabled else { return }
            dragFraction = min(max(value.location.x / width, 0), 1)
          }
          .onEnded { value in
            guard enabled else { return }
            onSeek(min(max(value.location.x / width, 0), 1))
            dragFraction = nil
          }
      )
      .animation(.easeOut(duration: 0.15), value: height)
    }
    .frame(height: 14)
  }
}

/// Back / play / forward over the cover: filled, white symbols,
/// no background, as in Apple Music.
private struct TransportButton: View {
  let symbol: String
  let size: CGFloat
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: size, weight: .semibold))
        .contentTransition(.symbolEffect(.replace))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
        .frame(width: size + 20, height: size + 20)
        .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle())
  }
}

/// The little buttons in the corners: close and return to the big app. They stand in
/// for the traffic lights, which don't exist in a window without a title bar.
private struct CornerButton: View {
  let symbol: String
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 9, weight: .bold))
        .foregroundStyle(.white.opacity(0.9))
        .frame(width: 22, height: 22)
        .background(Circle().fill(.black.opacity(0.35)))
        .contentShape(Circle())
    }
    .buttonStyle(PressStyle())
    .help(help)
  }
}

private struct PressStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed ? 0.86 : 1)
      .opacity(configuration.isPressed ? 0.7 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

/// A real AppKit view under the content, which moves the window when
/// dragged and opens the menu on right click. A dedicated view is needed
/// because the panel has no title bar, and AppKit's "background" dragging
/// would also grab the progress bar.
private struct WindowDragHandle: NSViewRepresentable {
  let menu: () -> NSMenu?

  func makeNSView(context: Context) -> DragView {
    let view = DragView()
    view.menuProvider = menu
    return view
  }

  func updateNSView(_ view: DragView, context: Context) {
    view.menuProvider = menu
  }

  final class DragView: NSView {
    var menuProvider: (() -> NSMenu?)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
      window?.performDrag(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuProvider?() }
  }
}


/// The mini player background in Blob: black, with the light of the track
/// color rising from the top left and a second cover color
/// at the bottom right. It is the app's `AccentGlow`.
struct MiniPlayerBackdrop: View {
  let accent: Color
  let second: Color?

  var body: some View {
    ZStack {
      Color.black
      RadialGradient(
        colors: [accent.opacity(0.32), accent.opacity(0.08), .clear],
        center: UnitPoint(x: 0.3, y: 0.15), startRadius: 0, endRadius: 260)
      RadialGradient(
        colors: [(second ?? accent).opacity(0.18), .clear],
        center: UnitPoint(x: 1, y: 1), startRadius: 0, endRadius: 200)
    }
    .animation(.easeInOut(duration: 0.7), value: accent)
    .allowsHitTesting(false)
    .ignoresSafeArea()
  }
}

/// The play button: a filled blob in the track color with a black symbol,
/// as on every page of the app. Always the same shape.
private struct SpotPlayButton: View {
  let playing: Bool
  let accent: Color
  var size: CGFloat = 56
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        SpotShape(seed: "crocuta-play", wobble: 0.9).fill(accent)
        Image(systemName: playing ? "pause.fill" : "play.fill")
          .font(.system(size: size * 0.4, weight: .bold))
          .contentTransition(.symbolEffect(.replace))
          .foregroundStyle(.black)
      }
      .frame(width: size, height: size)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressStyle())
  }
}

// MARK: - Blob

/// The blob generator: the same mulberry32 as `SpotRandom` in
/// lib/design/spot.dart, with the same seed (FNV-1a of the cover
/// address). Only this way does the cover have the same shape in the mini player and
/// in the app.
struct SpotRandom {
  private var a: UInt32

  init(seed: UInt32) { a = seed }

  static func seed(_ s: String) -> UInt32 {
    var h: UInt32 = 0x811c_9dc5
    for c in s.utf16 {
      h ^= UInt32(c)
      h = h &* 0x0100_0193
    }
    return h
  }

  mutating func nextDouble() -> Double {
    a = a &+ 0x6D2B_79F5
    var t = a
    t = (t ^ (t >> 15)) &* (t | 1)
    t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
    return Double(t ^ (t >> 14)) / 4_294_967_296.0
  }

  mutating func nextInt(_ max: Int) -> Int { Int(nextDouble() * Double(max)) }
}

/// The blob: six to eight points around the center, joined by a closed curve
/// and stretched until they touch the sides. It is `spotPath` in lib/design/spot.dart.
struct SpotShape: Shape {
  let seed: String
  var wobble: Double = 1
  /// The instant, in seconds, for a live blob: each point sways at its
  /// own rhythm, like `spotPath(time:)` in lib/design/spot.dart. Without it, the
  /// shape is still.
  var time: Double? = nil
  /// The music playing, like `spotPath(music:)`: bass and snare hits
  /// deform different lobes, the sustained passage widens the breathing.
  /// The same numbers, drawn in the same order.
  var music: SpotMusic = .silent

  func path(in rect: CGRect) -> Path {
    var rnd = SpotRandom(seed: SpotRandom.seed(seed))
    let n = 6 + rnd.nextInt(3)
    let step = 2 * Double.pi / Double(n)
    let start = rnd.nextDouble() * step
    let w = min(max(wobble, 0), 1)
    var angles: [Double] = []
    var radii: [Double] = []
    for i in 0..<n {
      angles.append(start + Double(i) * step + (rnd.nextDouble() - 0.5) * step * 0.45 * w)
      radii.append(1 - rnd.nextDouble() * 0.24 * w)
    }
    if let time {
      let amp = max(w, 0.5)
      let breath = amp * (1 + 1.5 * min(max(music.energy, 0), 2))
      for i in 0..<n {
        let phase = rnd.nextDouble() * 2 * Double.pi
        let freq = 0.55 + rnd.nextDouble() * 0.5
        func wave(_ f: Double, _ ph: Double) -> Double { sin(time * f + ph) - sin(ph) }
        radii[i] *= 1 + 0.065 * breath * wave(freq, phase)
        angles[i] += 0.09 * breath * wave(freq * 0.73, phase * 1.7)
      }
      let bass = min(max(music.pulse, 0), 2)
      let snap = min(max(music.snap, 0), 2)
      for i in 0..<n {
        let kick = rnd.nextDouble() * 2 - 0.7
        let tick = rnd.nextDouble() * 2 - 1
        if bass == 0 && snap == 0 { continue }
        radii[i] *= 1 + amp * (0.16 * bass * kick + 0.09 * snap * tick)
        angles[i] += amp * (0.05 * bass * kick + 0.06 * snap * tick)
      }
    }
    let pts = (0..<n).map { CGPoint(x: cos(angles[$0]) * radii[$0], y: sin(angles[$0]) * radii[$0]) }
    var path = Path()
    path.move(to: pts[0])
    for i in 0..<n {
      let p0 = pts[(i - 1 + n) % n]
      let p1 = pts[i]
      let p2 = pts[(i + 1) % n]
      let p3 = pts[(i + 2) % n]
      let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
      let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
      path.addCurve(to: p2, control1: c1, control2: c2)
    }
    path.closeSubpath()
    let b = path.boundingRect
    guard b.width > 0, b.height > 0 else { return Path(ellipseIn: rect) }
    let t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
      .scaledBy(x: rect.width / b.width, y: rect.height / b.height)
      .translatedBy(x: -b.minX, y: -b.minY)
    return path.applying(t)
  }
}

/// Outfit, the app's heading typeface, taken from Flutter's assets
/// inside the bundle: so the mini player doesn't carry its own copy.
enum MacchiaFont {
  private static let registered: Bool = {
    let url = Bundle.main.bundleURL
      .appendingPathComponent(
        "Contents/Frameworks/App.framework/Resources/flutter_assets/assets/fonts/Outfit-Variable.ttf"
      )
    return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
  }()

  static func font(size: CGFloat, weight: CGFloat, width: CGFloat) -> Font {
    _ = registered
    let axes: [NSNumber: NSNumber] = [
      NSNumber(value: 0x7767_6874): NSNumber(value: Double(weight)),  // wght
    ]
    let desc = CTFontDescriptorCreateWithAttributes(
      [
        kCTFontFamilyNameAttribute: "Outfit",
        kCTFontVariationAttribute: axes,
      ] as CFDictionary)
    let ct = CTFontCreateWithFontDescriptor(desc, size, nil)
    return Font(ct)
  }
}

/// The track colors for the mini player: the same calculation as
/// `toneMapAccent` (lib/design/accent.dart) on the most vivid cover color,
/// and a second, different color for the light at the bottom.
enum MacchiaColors {
  static let fallback = NSColor(srgbRed: 0.62, green: 0.55, blue: 1.0, alpha: 1)

  static func palette(of image: CGImage) -> (accent: NSColor, second: NSColor?) {
    let side = 32
    var px = [UInt8](repeating: 0, count: side * side * 4)
    guard
      let ctx = CGContext(
        data: &px, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return (fallback, nil) }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

    var weight: [Int: Double] = [:]
    var sum: [Int: (Double, Double, Double, Double)] = [:]
    for i in stride(from: 0, to: px.count, by: 4) {
      let r = Double(px[i]), g = Double(px[i + 1]), b = Double(px[i + 2])
      let mx = max(r, g, b) / 255, mn = min(r, g, b) / 255
      let sat = mx == 0 ? 0 : (mx - mn) / mx
      let light = (0.299 * r + 0.587 * g + 0.114 * b) / 255
      guard light > 0.15, light < 0.95, sat > 0.25 else { continue }
      let key = (Int(r) >> 4) << 8 | (Int(g) >> 4) << 4 | (Int(b) >> 4)
      weight[key, default: 0] += sat * sat
      let s = sum[key] ?? (0, 0, 0, 0)
      sum[key] = (s.0 + r, s.1 + g, s.2 + b, s.3 + 1)
    }
    let ranked = weight.sorted { $0.value > $1.value }.compactMap { e -> NSColor? in
      guard let s = sum[e.key], s.3 > 0 else { return nil }
      return NSColor(
        srgbRed: s.0 / s.3 / 255, green: s.1 / s.3 / 255, blue: s.2 / s.3 / 255, alpha: 1)
    }
    guard let vivid = ranked.first else { return (neutral, nil) }
    let second = ranked.dropFirst().first { c in
      let dh = abs(c.hueComponent - vivid.hueComponent) * 360
      return min(dh, 360 - dh) > 28
    }
    return (toneMap(vivid), second.map(toneMap))
  }

  static let neutral = NSColor(srgbRed: 0xD5 / 255.0, green: 0xD5 / 255.0, blue: 0xDE / 255.0, alpha: 1)

  /// Saturate and lighten until it reads on black, like toneMapAccent.
  static func toneMap(_ c: NSColor) -> NSColor {
    guard let rgb = c.usingColorSpace(.sRGB) else { return neutral }
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    rgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    // From HSB to HSL to do the same calculation as the app.
    var l = b * (1 - s / 2)
    var sl = (l == 0 || l == 1) ? 0 : (b - l) / min(l, 1 - l)
    if sl < 0.15 { return neutral }
    sl = min(max(sl, 0.35), 0.85)
    l = min(max(l, 0.55), 0.72)
    func color(_ l: CGFloat) -> NSColor {
      let bb = l + sl * min(l, 1 - l)
      let ss = bb == 0 ? 0 : 2 * (1 - l / bb)
      return NSColor(hue: h, saturation: ss, brightness: bb, alpha: 1)
    }
    var out = color(l)
    while contrast(out) < 4.5 && l < 0.92 {
      l = min(l + 0.03, 0.92)
      out = color(l)
    }
    return contrast(out) >= 4.5 ? out : neutral
  }

  private static func contrast(_ c: NSColor) -> CGFloat {
    func lum(_ c: NSColor) -> CGFloat {
      let s = c.usingColorSpace(.sRGB) ?? c
      func ch(_ v: CGFloat) -> CGFloat {
        v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * ch(s.redComponent) + 0.7152 * ch(s.greenComponent)
        + 0.0722 * ch(s.blueComponent)
    }
    let a = lum(c), b: CGFloat = lum(NSColor(white: 0.043, alpha: 1))
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }
}


/// The clock of the mini player's live blobs: advances only while
/// playing, and resumes from where it stopped.
final class MiniPlayerClock {
  static let shared = MiniPlayerClock()
  private var accumulated: Double = 0
  private var runningSince: Date?

  /// [speed] is how fast it runs now: up to four times in the
  /// sustained passages. It is summed step by step, so changing speed doesn't
  /// make the blob jump.
  func time(at date: Date, running: Bool, speed: Double = 1) -> Double {
    if running {
      if let since = runningSince {
        accumulated += max(date.timeIntervalSince(since), 0) * speed
      }
      runningSince = date
      return accumulated
    }
    if let since = runningSince {
      accumulated += max(date.timeIntervalSince(since), 0) * speed
      runningSince = nil
    }
    return accumulated
  }
}
