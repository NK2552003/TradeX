import Flutter
import StoreKit
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    registerNotificationCategories()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AlphaJournalNotifications") {
      let channel = FlutterMethodChannel(
        name: "com.nk2552003.alphajournal/notifications",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "openNotificationSettings":
          DispatchQueue.main.async {
            let target: String
            if #available(iOS 16.0, *) {
              target = UIApplication.openNotificationSettingsURLString
            } else {
              target = UIApplication.openSettingsURLString
            }
            guard let url = URL(string: target), UIApplication.shared.canOpenURL(url) else {
              result(false)
              return
            }
            UIApplication.shared.open(url, options: [:]) { opened in
              result(opened)
            }
          }
        case "openAppInfo":
          DispatchQueue.main.async {
            guard let url = URL(string: UIApplication.openSettingsURLString),
                  UIApplication.shared.canOpenURL(url) else {
              result(false)
              return
            }
            UIApplication.shared.open(url, options: [:]) { opened in
              result(opened)
            }
          }
        case "requestInAppReview":
          DispatchQueue.main.async {
            if let scene = UIApplication.shared.connectedScenes
              .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
              SKStoreReviewController.requestReview(in: scene)
              result(true)
            } else {
              result(false)
            }
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  private func registerNotificationCategories() {
    let openAction = UNNotificationAction(
      identifier: "OPEN_ITEM",
      title: "Open",
      options: [.foreground]
    )
    let markReadAction = UNNotificationAction(
      identifier: "MARK_READ",
      title: "Mark as read",
      options: []
    )
    let snoozeTraderAction = UNNotificationAction(
      identifier: "SNOOZE_TRADER_7D",
      title: "Snooze trader 7d",
      options: []
    )
    let snoozeHourAction = UNNotificationAction(
      identifier: "SNOOZE_1H",
      title: "Snooze 1h",
      options: []
    )
    let joinLiveAction = UNNotificationAction(
      identifier: "OPEN_LIVE",
      title: "Join Live",
      options: [.foreground]
    )
    let viewProfileAction = UNNotificationAction(
      identifier: "OPEN_PROFILE",
      title: "View Profile",
      options: [.foreground]
    )
    let openChartAction = UNNotificationAction(
      identifier: "OPEN_CHART",
      title: "View Chart",
      options: [.foreground]
    )
    let rateAppAction = UNNotificationAction(
      identifier: "OPEN_REVIEW",
      title: "Rate App",
      options: [.foreground]
    )
    let reviewSecurityAction = UNNotificationAction(
      identifier: "OPEN_SECURITY",
      title: "Review Security",
      options: [.foreground]
    )

    let categories: Set<UNNotificationCategory> = [
      UNNotificationCategory(
        identifier: "AJ_FOLLOWING_POST",
        actions: [openAction, snoozeTraderAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_FOLLOW",
        actions: [viewProfileAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_SOCIAL",
        actions: [openAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_LIVE",
        actions: [joinLiveAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_MESSAGE",
        actions: [openAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_MARKET",
        actions: [openChartAction, markReadAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_REMINDER",
        actions: [openAction, snoozeHourAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_REVIEW",
        actions: [rateAppAction],
        intentIdentifiers: [],
        options: []
      ),
      UNNotificationCategory(
        identifier: "AJ_SECURITY",
        actions: [reviewSecurityAction],
        intentIdentifiers: [],
        options: []
      ),
    ]
    UNUserNotificationCenter.current().setNotificationCategories(categories)
  }
}
