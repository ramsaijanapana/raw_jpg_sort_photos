import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    // The app is dark whatever the system is set to, so the title bar and what
    // shows until Flutter has drawn are too. The color is AppColors.base.
    let background = NSColor(srgbRed: 0x18 / 255, green: 0x1B / 255, blue: 0x20 / 255, alpha: 1)
    self.appearance = NSAppearance(named: .darkAqua)
    self.backgroundColor = background

    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = background
    self.contentViewController = flutterViewController

    // The first start puts the window in the middle of the screen. From then on
    // the system saves its frame under this name and brings it back, moved onto
    // a screen that is there if the old one is gone.
    self.minSize = NSSize(width: 720, height: 600)
    self.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 760), display: true)
    self.center()
    self.setFrameAutosaveName("MainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)
    FolderAccess.register(with: flutterViewController.engine.binaryMessenger)
    StayAwake.register(with: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// The macOS side of `stayAwakeProvider` in Dart. The display may go dark.
private enum StayAwake {
  static func register(with messenger: FlutterBinaryMessenger) {
    var activity: NSObjectProtocol?
    let channel = FlutterMethodChannel(
      name: "photo_sorter/stay_awake", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if let running = activity {
        ProcessInfo.processInfo.endActivity(running)
        activity = nil
      }
      if call.arguments as? Bool == true {
        activity = ProcessInfo.processInfo.beginActivity(
          options: [.userInitiated, .idleSystemSleepDisabled],
          reason: "Moving or copying photos")
      }
      result(nil)
    }
  }
}

/// The macOS side of `FolderAccessService` in Dart.
///
/// The sandbox lets the app into a folder that the person picked or dropped,
/// until the app quits. A security-scoped bookmark made in between is the only
/// way back in.
private final class FolderAccess {
  /// Folders from earlier runs that are open again. Access lasts as long as the
  /// app does, so it is never given back.
  private var folders: [URL] = []

  static func register(with messenger: FlutterBinaryMessenger) {
    let access = FolderAccess()
    let channel = FlutterMethodChannel(
      name: "photo_sorter/folder_access", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      access.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: FlutterResult) {
    guard let argument = call.arguments as? String else {
      result(FlutterError(code: "bad_argument", message: "Expected a string", details: nil))
      return
    }
    do {
      switch call.method {
      case "createBookmark":
        try result(createBookmark(of: URL(fileURLWithPath: argument, isDirectory: true)))
      case "startAccess":
        try result(startAccess(bookmark: argument))
      case "reveal":
        result(NSWorkspace.shared.open(URL(fileURLWithPath: argument, isDirectory: true)))
      default:
        result(FlutterMethodNotImplemented)
      }
    } catch {
      result(FlutterError(code: "no_access", message: error.localizedDescription, details: nil))
    }
  }

  private func createBookmark(of folder: URL) throws -> String {
    let bookmark = try folder.bookmarkData(
      options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    return bookmark.base64EncodedString()
  }

  /// Opens the folder that `bookmark` stands for. Answers with the path it has
  /// now, which is another one once the folder was renamed or moved, and with a
  /// new bookmark if the old one is out of date.
  private func startAccess(bookmark: String) throws -> [String: String] {
    var isStale = false
    let folder = try URL(
      resolvingBookmarkData: Data(base64Encoded: bookmark) ?? Data(),
      // Without these a folder on a server could ask for a password, or keep
      // the app waiting for a connection, before its window is even there.
      options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil,
      bookmarkDataIsStale: &isStale)
    guard folder.startAccessingSecurityScopedResource() else {
      throw CocoaError(.fileReadNoPermission)
    }
    folders.append(folder)

    var found = ["path": folder.path]
    if isStale {
      found["bookmark"] = try? createBookmark(of: folder)
    }
    return found
  }
}
