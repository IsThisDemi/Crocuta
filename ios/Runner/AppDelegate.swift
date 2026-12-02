import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// The Flutter engine, started when the app launches and not when the
  /// window opens.
  ///
  /// Before, the window created it, from the storyboard. But a Siri command
  /// or a widget button — in the car, with the phone in a pocket — start the
  /// app in the background, without a window: the engine wasn't there, Dart
  /// didn't start, and the command stayed there. Now it's always there, and
  /// the window, when it arrives, uses this one instead of creating a second
  /// one (two engines would mean two players).

  lazy var engine = FlutterEngine(name: "crocuta")

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    engine.run()
    GeneratedPluginRegistrant.register(with: engine)
    let messenger = engine.binaryMessenger
    // Lock screen / Control Center "Now Playing" controls.
    NowPlayingController.register(messenger: messenger)
    // Siri: library index going out, App Intents commands coming
    // in (see CrocutaIntents.swift).
    SiriBridge.register(messenger: messenger)
    // The internal assistant's speech recognition.
    VoiceRecognizer.register(messenger: messenger)
    AppleMusicReader.register(messenger: messenger)
    SubjectLifter.register(messenger: messenger)
    // The widget buttons that start something: they go through the
    // same mailbox as the Siri commands, which Dart picks up when it's ready.
    CrocutaShared.command = { action, value in
      SiriCatalog.put(action, value)
      SiriBridge.shared.poke()
    }

    let registrar = engine.registrar(forPlugin: "CrocutaViews")!
    // System Liquid Glass for the chrome (tab bar, mini player, bars).
    registrar.register(
      GlassPlatformViewFactory(messenger: registrar.messenger()),
      withId: GlassPlatformViewFactory.viewType
    )
    // The system AirPlay button, for the player.

    registrar.register(
      RoutePickerViewFactory(),
      withId: RoutePickerViewFactory.viewType
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
