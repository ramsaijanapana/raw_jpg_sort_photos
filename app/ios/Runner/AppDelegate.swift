import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "FolderAccess") {
      FolderAccess.register(with: registrar)
    }
    // The iOS side of `stayAwakeProvider` in Dart.
    FlutterMethodChannel(
      name: "photo_sorter/stay_awake",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { call, result in
      UIApplication.shared.isIdleTimerDisabled = call.arguments as? Bool == true
      result(nil)
    }
  }
}

/// The iOS side of `FolderAccessService` in Dart.
///
/// The app is let into a folder outside its own when the person chooses it in
/// the system's folder picker, until the app quits. A bookmark made in between
/// is the only way back in.
private final class FolderAccess: NSObject, UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate
{
  /// Knows the view controller on the screen, also after a scene came back.
  private let registrar: FlutterPluginRegistrar

  /// Folders the app was let into. Access lasts as long as the app does, so it
  /// is never given back.
  private var folders: [URL] = []

  /// Waits for the choice while the picker is on the screen.
  private var onPicked: FlutterResult?

  static func register(with registrar: FlutterPluginRegistrar) {
    let access = FolderAccess(registrar: registrar)
    let channel = FlutterMethodChannel(
      name: "photo_sorter/folder_access", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      access.handle(call, result: result)
    }
  }

  private init(registrar: FlutterPluginRegistrar) {
    self.registrar = registrar
    super.init()
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "pickFolder":
      pickFolder(result: result)
    case "startAccess":
      guard let bookmark = call.arguments as? String else {
        result(FlutterError(code: "bad_argument", message: "Expected a string", details: nil))
        return
      }
      do {
        try result(startAccess(bookmark: bookmark))
      } catch {
        result(FlutterError(code: "no_access", message: error.localizedDescription, details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Picking a folder

  private func pickFolder(result: @escaping FlutterResult) {
    guard let screen = registrar.viewController else {
      result(FlutterError(code: "no_screen", message: "No view to show the picker on", details: nil))
      return
    }
    guard screen.presentedViewController == nil else {
      // A second tap while the picker is on its way.
      result(nil)
      return
    }
    // The newer initializer takes a UTType, which iOS 13 does not have.
    let picker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
    picker.delegate = self
    picker.presentationController?.delegate = self
    answer(nil)
    onPicked = result
    screen.present(picker, animated: true)
  }

  private func answer(_ folder: [String: String]?) {
    onPicked?(folder)
    onPicked = nil
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard let folder = urls.first else {
      answer(nil)
      return
    }
    // False only means that there was nothing to open. Dart finds out whether
    // the folder can be read.
    _ = folder.startAccessingSecurityScopedResource()
    folders.append(folder)

    var picked = ["path": folder.path]
    picked["bookmark"] = try? createBookmark(of: folder)
    answer(picked)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    answer(nil)
  }

  /// The picker was swiped away.
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    answer(nil)
  }

  // MARK: - Coming back to a folder

  private func createBookmark(of folder: URL) throws -> String {
    let bookmark = try folder.bookmarkData(
      options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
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
      // the app waiting for a connection, before its first screen is even there.
      options: [.withoutUI, .withoutMounting],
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
