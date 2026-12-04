import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FolderAccessChannel.register(with: flutterViewController.engine.binaryMessenger)

    // tool/perf/app_perf.sh sets this for a run: Flutter draws no frames for
    // a covered window, and a UI test waits on frames, so the window stays
    // above other windows while the journey runs.
    if UserDefaults.standard.bool(forKey: "SyncterPerfWindowOnTop") {
      self.level = .floating
    }

    super.awakeFromNib()
  }
}

/// The sandbox grants access to a folder the user picked only until the app
/// quits. Security-scoped bookmarks keep backup sources and local backup
/// locations readable on later launches (scheduled backups need this).
enum FolderAccessChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.syncter/folder_access", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "create":
        guard let path = args["path"] as? String else {
          result(FlutterError(code: "bad_args", message: "path is required", details: nil))
          return
        }
        do {
          let data = try URL(fileURLWithPath: path).bookmarkData(
            options: .withSecurityScope,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
          )
          result(data.base64EncodedString())
        } catch {
          result(FlutterError(code: "bookmark_failed", message: error.localizedDescription, details: nil))
        }
      case "resolve":
        guard let encoded = args["bookmark"] as? String, let data = Data(base64Encoded: encoded) else {
          result(FlutterError(code: "bad_args", message: "bookmark is required", details: nil))
          return
        }
        do {
          var stale = false
          let url = try URL(
            resolvingBookmarkData: data,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &stale
          )
          // Access is held for the life of the process on purpose: backups
          // and schedules may read the folder at any time.
          let granted = url.startAccessingSecurityScopedResource()
          var refreshed: String?
          if stale, granted {
            refreshed = try? url.bookmarkData(
              options: .withSecurityScope,
              includingResourceValuesForKeys: nil,
              relativeTo: nil
            ).base64EncodedString()
          }
          result(["path": url.path, "granted": granted, "bookmark": refreshed as Any])
        } catch {
          result(FlutterError(code: "resolve_failed", message: error.localizedDescription, details: nil))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
