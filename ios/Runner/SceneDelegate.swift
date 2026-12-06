import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private var privacyBlurView: UIVisualEffectView?

  override func sceneWillResignActive(_ scene: UIScene) {
    super.sceneWillResignActive(scene)
    guard let window = self.window, privacyBlurView == nil else { return }
    let blurStyle: UIBlurEffect.Style =
      window.traitCollection.userInterfaceStyle == .dark ? .systemThinMaterialDark : .systemThinMaterialLight
    let blurView = UIVisualEffectView(effect: UIBlurEffect(style: blurStyle))
    blurView.frame = window.bounds
    blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    blurView.isUserInteractionEnabled = false
    window.addSubview(blurView)
    privacyBlurView = blurView
  }

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    privacyBlurView?.removeFromSuperview()
    privacyBlurView = nil
  }
}
