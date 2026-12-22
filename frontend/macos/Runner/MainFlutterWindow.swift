import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // Paint the Screen tone canvas for the current system appearance before
    // Flutter's first frame, so dark mode never flashes white.
    self.backgroundColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .black : .white
    }

    RegisterGeneratedPlugins(registry: flutterViewController)
    FolderAccessChannel.register(with: flutterViewController.engine.binaryMessenger)
    DeviceNameChannel.register(with: flutterViewController.engine.binaryMessenger)

    // tool/perf/app_perf.sh sets this for a run: Flutter draws no frames for
    // a covered window, and a UI test waits on frames, so the window stays
    // above other windows while the journey runs.
    if UserDefaults.standard.bool(forKey: "SyncterPerfWindowOnTop") {
      self.level = .floating
    }

    super.awakeFromNib()
  }
}

/// The computer's Sharing name (System Settings > General > Sharing) for the
/// empty Backup card. The app is sandboxed, so it cannot spawn scutil.
enum DeviceNameChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.syncter/device_name",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "computerName" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(Host.current().localizedName ?? "")
    }
  }
}

/// The sandbox grants access to a folder the user picked only until the app
/// quits. Security-scoped bookmarks keep backup sources and local backup
/// locations readable on later launches (scheduled backups need this).
enum FolderAccessChannel {
  private static var activeURLs: [String: URL] = [:]

  private static func access(_ url: URL) -> Bool {
    if activeURLs[url.path] != nil { return true }
    guard url.startAccessingSecurityScopedResource() else { return false }
    // Access is held for the life of the process on purpose: backups and
    // schedules may read the folder at any time.
    activeURLs[url.path] = url
    return true
  }

  private static func statusPayload(
    storedPath: String,
    url: URL,
    stale: Bool
  ) -> [String: Any] {
    let started = url.startAccessingSecurityScopedResource()
    let alreadyHeld = activeURLs.values.contains(where: { $0.path == url.path })
    if !started && !alreadyHeld {
      return ["state": "denied", "path": url.path]
    }
    defer {
      if started { url.stopAccessingSecurityScopedResource() }
    }
    let moved = url.path != storedPath
    let refreshed: String?
    if stale || moved {
      refreshed = try? url.bookmarkData(
        options: .withSecurityScope,
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      ).base64EncodedString()
    } else {
      refreshed = nil
    }
    let state = moved ? "moved" : (stale ? "stale" : "ok")
    var payload: [String: Any] = ["state": state, "path": url.path]
    if let refreshed = refreshed { payload["bookmark"] = refreshed }
    return payload
  }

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
          let granted = access(url)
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
      case "status":
        guard let storedPath = args["path"] as? String,
              let encoded = args["bookmark"] as? String,
              let data = Data(base64Encoded: encoded) else {
          result(FlutterError(code: "bad_args", message: "path and bookmark are required", details: nil))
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
          var isDirectory: ObjCBool = false
          guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            result(["state": "gone", "path": url.path])
            return
          }
          result(statusPayload(storedPath: storedPath, url: url, stale: stale))
        } catch {
          let nsError = error as NSError
          let cocoaDenied = nsError.domain == NSCocoaErrorDomain &&
            nsError.code == CocoaError.fileReadNoPermission.rawValue
          let posixDenied = nsError.domain == NSPOSIXErrorDomain &&
            (nsError.code == Int(EACCES) || nsError.code == Int(EPERM))
          result(["state": (cocoaDenied || posixDenied) ? "denied" : "gone", "path": storedPath])
        }
      case "beginAccess":
        guard let path = args["path"] as? String,
              let encoded = args["bookmark"] as? String,
              let data = Data(base64Encoded: encoded) else {
          result(FlutterError(code: "bad_args", message: "path and bookmark are required", details: nil))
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
          guard FileManager.default.fileExists(atPath: url.path) else {
            result(["granted": false, "state": "gone"])
            return
          }
          if activeURLs[path] != nil {
            result(["granted": true, "state": "ok", "path": url.path])
            return
          }
          let started = url.startAccessingSecurityScopedResource()
          if started { activeURLs[path] = url }
          result([
            "granted": started,
            "state": started ? "ok" : "denied",
            "path": url.path,
          ])
        } catch {
          result(["granted": false, "state": "gone"])
        }
      case "endAccess":
        guard let path = args["path"] as? String else {
          result(FlutterError(code: "bad_args", message: "path is required", details: nil))
          return
        }
        if let url = activeURLs.removeValue(forKey: path) {
          url.stopAccessingSecurityScopedResource()
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
