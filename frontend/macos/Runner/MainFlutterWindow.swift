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
    ClipboardChannel.register(with: flutterViewController.engine.binaryMessenger)
    PasskeyChannel.shared.register(with: flutterViewController.engine.binaryMessenger)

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

/// Copies a recovery key or code: only on this Mac, marked as a secret for
/// clipboard managers (nspasteboard.org), and gone after the given time unless
/// something else was copied since.
enum ClipboardChannel {
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.syncter/clipboard",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "copySecret",
        let arguments = call.arguments as? [String: Any],
        let text = arguments["text"] as? String,
        let milliseconds = arguments["milliseconds"] as? Int
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      let board = NSPasteboard.general
      let item = NSPasteboardItem()
      item.setString(text, forType: .string)
      for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
        item.setString("", forType: NSPasteboard.PasteboardType(type))
      }
      board.prepareForNewContents(with: .currentHostOnly)
      guard board.writeObjects([item]) else {
        result(FlutterError(code: "CLIPBOARD_ERROR", message: nil, details: nil))
        return
      }
      let ours = board.changeCount
      DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(milliseconds)) {
        if board.changeCount == ours { board.clearContents() }
      }
      result(nil)
    }
  }
}

/// The sandbox grants access to a folder the user picked only until the app
/// quits. Security-scoped bookmarks keep backup sources and local backup
/// locations readable on later launches (scheduled backups need this).
enum FolderAccessChannel {
  /// A folder on a network share that is off answers only after a time-out,
  /// so bookmarks are never opened on the main thread, and one folder never
  /// waits for another.
  private static let queue = DispatchQueue(
    label: "org.syncter.folder-access",
    qos: .userInitiated,
    attributes: .concurrent
  )

  /// Guards [activeURLs], which the calls on [queue] share.
  private static let lock = NSLock()
  private static var activeURLs: [String: URL] = [:]

  private static func isHeld(_ url: URL) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return activeURLs[url.path] != nil
  }

  private static func access(_ url: URL) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if activeURLs[url.path] != nil { return true }
    guard url.startAccessingSecurityScopedResource() else { return false }
    // Access is held for the life of the process on purpose: backups and
    // schedules may read the folder at any time.
    activeURLs[url.path] = url
    return true
  }

  private static func open(
    _ bookmark: Data,
    options: URL.BookmarkResolutionOptions = []
  ) throws -> (url: URL, stale: Bool) {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark,
      options: options.union(.withSecurityScope),
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    )
    return (url, stale)
  }

  private static func encodedBookmark(_ url: URL) throws -> String {
    try url.bookmarkData(
      options: .withSecurityScope,
      includingResourceValuesForKeys: nil,
      relativeTo: nil
    ).base64EncodedString()
  }

  private static func resolve(_ bookmark: Data) -> Any {
    do {
      // Runs at each start, when nobody waits for a password window.
      let (url, stale) = try open(bookmark, options: .withoutUI)
      let granted = access(url)
      let refreshed = stale && granted ? try? encodedBookmark(url) : nil
      return ["path": url.path, "granted": granted, "bookmark": refreshed as Any]
    } catch {
      return FlutterError(code: "resolve_failed", message: error.localizedDescription, details: nil)
    }
  }

  private static func status(storedPath: String, bookmark: Data) -> Any {
    do {
      let (url, stale) = try open(bookmark, options: .withoutUI)
      guard FileManager.default.fileExists(atPath: url.path) else {
        return ["state": "gone", "path": url.path]
      }
      return statusPayload(storedPath: storedPath, url: url, stale: stale)
    } catch {
      let nsError = error as NSError
      let cocoaDenied = nsError.domain == NSCocoaErrorDomain &&
        nsError.code == CocoaError.fileReadNoPermission.rawValue
      let posixDenied = nsError.domain == NSPOSIXErrorDomain &&
        (nsError.code == Int(EACCES) || nsError.code == Int(EPERM))
      return ["state": (cocoaDenied || posixDenied) ? "denied" : "gone", "path": storedPath]
    }
  }

  private static func statusPayload(
    storedPath: String,
    url: URL,
    stale: Bool
  ) -> [String: Any] {
    let started = url.startAccessingSecurityScopedResource()
    if !started && !isHeld(url) {
      return ["state": "denied", "path": url.path]
    }
    defer {
      if started { url.stopAccessingSecurityScopedResource() }
    }
    let moved = url.path != storedPath
    let state = moved ? "moved" : (stale ? "stale" : "ok")
    var payload: [String: Any] = ["state": state, "path": url.path]
    if stale || moved, let refreshed = try? encodedBookmark(url) {
      payload["bookmark"] = refreshed
    }
    return payload
  }

  private static func beginAccess(_ bookmark: Data) -> Any {
    guard let url = try? open(bookmark).url,
          FileManager.default.fileExists(atPath: url.path) else {
      return ["granted": false, "state": "gone"]
    }
    let granted = access(url)
    return ["granted": granted, "state": granted ? "ok" : "denied", "path": url.path]
  }

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "org.syncter/folder_access", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let path = args["path"] as? String
      let bookmark = (args["bookmark"] as? String).flatMap { Data(base64Encoded: $0) }
      func answer(_ work: @escaping () -> Any) {
        queue.async {
          let value = work()
          DispatchQueue.main.async { result(value) }
        }
      }
      func badArgs(_ message: String) {
        result(FlutterError(code: "bad_args", message: message, details: nil))
      }
      switch call.method {
      case "create":
        guard let path = path else { return badArgs("path is required") }
        do {
          result(try encodedBookmark(URL(fileURLWithPath: path)))
        } catch {
          result(FlutterError(code: "bookmark_failed", message: error.localizedDescription, details: nil))
        }
      case "resolve":
        guard let bookmark = bookmark else { return badArgs("bookmark is required") }
        answer { resolve(bookmark) }
      case "status":
        guard let path = path, let bookmark = bookmark else {
          return badArgs("path and bookmark are required")
        }
        answer { status(storedPath: path, bookmark: bookmark) }
      case "beginAccess":
        guard path != nil, let bookmark = bookmark else {
          return badArgs("path and bookmark are required")
        }
        answer { beginAccess(bookmark) }
      case "endAccess":
        // Nothing ends: see access(_:). A backup may read the same folder.
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
