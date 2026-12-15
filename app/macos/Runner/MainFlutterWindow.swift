import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var audioCapture: AudioCapture?
  private var desktop: DesktopBridge?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "VoxBar"
    self.minSize = NSSize(width: 420, height: 560)
    // Closed into the menu bar, the window is shown again from there.
    self.isReleasedWhenClosed = false

    RegisterGeneratedPlugins(registry: flutterViewController)
    let messenger = flutterViewController.engine.binaryMessenger
    audioCapture = AudioCapture(messenger: messenger)
    desktop = DesktopBridge(messenger: messenger, window: self)

    super.awakeFromNib()
  }
}
