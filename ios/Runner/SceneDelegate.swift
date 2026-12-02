import Flutter
import UIKit

/// The window, built here and not from the storyboard: the storyboard
/// created a FlutterViewController with an engine of its own, while the
/// engine is already there (the AppDelegate starts it at launch, even in
/// the background).
class SceneDelegate: FlutterSceneDelegate {
  override func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard
      let windowScene = scene as? UIWindowScene,
      let app = UIApplication.shared.delegate as? AppDelegate
    else { return }
    let controller = FlutterViewController(
      engine: app.engine, nibName: nil, bundle: nil)
    let window = UIWindow(windowScene: windowScene)
    window.rootViewController = controller
    self.window = window
    window.makeKeyAndVisible()
    // The scene's events (foreground, background) reach the plugins as
    // before.
    _ = registerSceneLifeCycle(with: app.engine)
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    handle(connectionOptions.urlContexts)
  }

  /// crocuta://listen: the voice assistant, already listening. For the
  /// Action button or the back tap, with a Shortcut "Open URL".
  override func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: URLContexts)
    handle(URLContexts)
  }

  private func handle(_ contexts: Set<UIOpenURLContext>) {
    guard let url = contexts.first?.url, url.scheme == "crocuta" else { return }
    if url.host == "listen" {
      SiriCatalog.put("listen")
      DispatchQueue.main.async { SiriBridge.shared.poke() }
    }
  }
}
