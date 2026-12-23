import UIKit
import CarrelCore

/// Margin's scene with Carrel's first screen: the items page. The library and the reader are Margin's own.
final class CarrelScene: SceneDelegate {
  /// The first code of Carrel's own at launch (the app delegate is Margin's).
  override init() { Diagnostics.start(); super.init() }
  override func home() -> UIViewController { ItemsController(reader: reader) }

  #if DEBUG
  /// Under `-items` Margin's `-demo` has opened its demo PDF (and set the stub up); the tests start on the items.
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: options)
    if CommandLine.arguments.contains("-items") { nav.popToRootViewController(animated: false) }
  }
  #endif
}
