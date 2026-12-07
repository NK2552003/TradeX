import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private static let chromeChannelName = "com.nk2552003.alphajournal/window_chrome"
  private var chromeChannel: FlutterMethodChannel?
  private var stateObservers: [NSObjectProtocol] = []

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    configureCustomWindowChrome()
    RegisterGeneratedPlugins(registry: flutterViewController)
    registerWindowChromeChannel(messenger: flutterViewController.engine.binaryMessenger)
    observeWindowState()

    super.awakeFromNib()
    hideStandardWindowButtons()
  }

  deinit {
    for observer in stateObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    stateObservers.removeAll()
  }

  private func configureCustomWindowChrome() {
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = false
    isOpaque = true

    if #available(macOS 11.0, *) {
      titlebarSeparatorStyle = .none
    }

    // Match AlphaJournal's default dark surface (#0D0C0B) before Flutter pushes
    // the user's persisted theme preference so startup and resize never flash white.
    backgroundColor = NSColor(srgbRed: 13.0 / 255.0, green: 12.0 / 255.0, blue: 11.0 / 255.0, alpha: 1.0)
    appearance = NSAppearance(named: .darkAqua)
    minSize = NSSize(width: 420, height: 480)
    hideStandardWindowButtons()
  }

  private func hideStandardWindowButtons() {
    for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
      guard let button = standardWindowButton(buttonType) else { continue }
      button.isHidden = true
      button.isEnabled = false
    }
  }

  private func registerWindowChromeChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: Self.chromeChannelName,
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      switch call.method {
      case "close":
        self.performClose(nil)
        result(nil)
      case "minimize":
        self.miniaturize(nil)
        result(nil)
      case "toggleMaximize":
        if self.styleMask.contains(.fullScreen) {
          self.toggleFullScreen(nil)
        } else {
          self.zoom(nil)
        }
        self.emitWindowState()
        result(nil)
      case "toggleFullScreen":
        self.toggleFullScreen(nil)
        result(nil)
      case "startDrag":
        if let event = NSApp.currentEvent {
          if event.type == .leftMouseDown && event.clickCount >= 2 {
            if self.styleMask.contains(.fullScreen) {
              self.toggleFullScreen(nil)
            } else {
              self.zoom(nil)
            }
            self.emitWindowState()
          } else if event.type == .leftMouseDown || event.type == .leftMouseDragged {
            self.performDrag(with: event)
          }
        }
        result(nil)
      case "syncTheme":
        if let args = call.arguments as? [String: Any] {
          let isDark = (args["isDark"] as? Bool) ?? true
          self.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
          if let argb = args["argb"] as? Int {
            let color = Self.colorFromArgb(argb)
            self.backgroundColor = color
            self.contentView?.layer?.backgroundColor = color.cgColor
          }
        }
        result(nil)
      case "getState":
        result(self.currentWindowState())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.chromeChannel = channel
  }

  private func observeWindowState() {
    let center = NotificationCenter.default
    let names: [NSNotification.Name] = [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.didEnterFullScreenNotification,
      NSWindow.didExitFullScreenNotification,
      NSWindow.didResizeNotification,
    ]
    for name in names {
      let token = center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
        guard let self = self else { return }
        self.hideStandardWindowButtons()
        self.emitWindowState()
      }
      stateObservers.append(token)
    }
  }

  private func currentWindowState() -> [String: Any] {
    return [
      "isMaximized": isZoomed,
      "isFullScreen": styleMask.contains(.fullScreen),
      "isFocused": isKeyWindow,
    ]
  }

  private func emitWindowState() {
    chromeChannel?.invokeMethod("stateChanged", arguments: currentWindowState())
  }

  private static func colorFromArgb(_ argb: Int) -> NSColor {
    let value = UInt32(bitPattern: Int32(truncatingIfNeeded: argb))
    let a = CGFloat((value >> 24) & 0xFF) / 255.0
    let r = CGFloat((value >> 16) & 0xFF) / 255.0
    let g = CGFloat((value >> 8) & 0xFF) / 255.0
    let b = CGFloat(value & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
  }

  override func layoutIfNeeded() {
    super.layoutIfNeeded()
    hideStandardWindowButtons()
  }
}
