import Flutter
import UIKit
import UniformTypeIdentifiers

/// Folder access for iOS: the system folder picker, security-scoped bookmarks
/// that survive relaunch, scoped access around each job, and iCloud downloads
/// before a backup reads a folder.
final class FolderAccessChannel: NSObject, UIDocumentPickerDelegate, FlutterStreamHandler {
  static let shared = FolderAccessChannel()

  private var channel: FlutterMethodChannel?
  private var progressChannel: FlutterEventChannel?
  private var progressSink: FlutterEventSink?
  private var pendingPick: FlutterResult?
  /// The open folders. A backup and the schedule can hold the same one, so each
  /// counts its holders and closes after the last.
  private var activeURLs: [String: (url: URL, holders: Int)] = [:]

  private let downloadLock = NSLock()
  private var downloadRunning = false
  private var downloadCancelled = false
  private let downloadQueue = DispatchQueue(
    label: "org.syncter.folder-access.icloud",
    qos: .userInitiated
  )

  func register(with messenger: FlutterBinaryMessenger) {
    let methodChannel = FlutterMethodChannel(
      name: "org.syncter/folder_access",
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
    let progress = FlutterEventChannel(
      name: "org.syncter/folder_access_progress",
      binaryMessenger: messenger
    )
    progress.setStreamHandler(self)
    channel = methodChannel
    progressChannel = progress
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "pickFolder":
      pickFolder(result: result)
    case "create":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "bad_args", message: "path is required", details: nil))
        return
      }
      do {
        let data = try URL(fileURLWithPath: path).bookmarkData(
          options: [],
          includingResourceValuesForKeys: nil,
          relativeTo: nil
        )
        result(data.base64EncodedString())
      } catch {
        result(FlutterError(code: "bookmark_failed", message: error.localizedDescription, details: nil))
      }
    case "status":
      status(args: args, result: result)
    case "beginAccess":
      beginAccess(args: args, result: result)
    case "endAccess":
      endAccess(args: args, result: result)
    case "downloadICloud":
      startIcloudDownload(args: args, result: result)
    case "cancelICloud":
      cancelIcloudDownload()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Picker

  private func pickFolder(result: @escaping FlutterResult) {
    if pendingPick != nil {
      result(FlutterError(code: "busy", message: "A folder picker is already open", details: nil))
      return
    }
    guard let presenter = topViewController() else {
      result(FlutterError(code: "no_window", message: "No window to present the picker", details: nil))
      return
    }
    let picker = UIDocumentPickerViewController(
      forOpeningContentTypes: [UTType.folder],
      asCopy: false
    )
    picker.delegate = self
    picker.allowsMultipleSelection = false
    pendingPick = result
    presenter.present(picker, animated: true)
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController,
    didPickDocumentsAt urls: [URL]
  ) {
    guard let result = pendingPick else { return }
    pendingPick = nil
    guard let url = urls.first else {
      result(nil)
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer {
      if scoped { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let data = try url.bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      )
      result(["path": url.path, "bookmark": data.base64EncodedString()])
    } catch {
      result(FlutterError(code: "bookmark_failed", message: error.localizedDescription, details: nil))
    }
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    guard let result = pendingPick else { return }
    pendingPick = nil
    result(nil)
  }

  // MARK: - Bookmarks and scoped access

  private func resolve(bookmark encoded: String) -> (url: URL, stale: Bool)? {
    guard let data = Data(base64Encoded: encoded) else { return nil }
    var stale = false
    guard let url = try? URL(
      resolvingBookmarkData: data,
      options: [.withoutUI],
      relativeTo: nil,
      bookmarkDataIsStale: &stale
    ) else {
      return nil
    }
    return (url, stale)
  }

  private func canAccess(_ url: URL) -> Bool {
    if activeURLs.values.contains(where: { $0.url.path == url.path }) { return true }
    let started = url.startAccessingSecurityScopedResource()
    if started { url.stopAccessingSecurityScopedResource() }
    return started
  }

  private func status(args: [String: Any], result: @escaping FlutterResult) {
    guard let path = args["path"] as? String,
          let encoded = args["bookmark"] as? String else {
      result(FlutterError(code: "bad_args", message: "path and bookmark are required", details: nil))
      return
    }
    guard let resolved = resolve(bookmark: encoded) else {
      result(["state": "gone", "path": path])
      return
    }
    let url = resolved.url
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
      result(["state": "gone", "path": url.path])
      return
    }
    if !canAccess(url) {
      result(["state": "stale", "path": url.path])
      return
    }
    if resolved.stale {
      // A stale bookmark still resolves to the folder. Recreate and return it
      // so the stored copy is refreshed; only an unreadable or unresolvable
      // folder needs a new pick.
      if let refreshed = try? url.bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
      ).base64EncodedString() {
        result(["state": "ok", "path": url.path, "bookmark": refreshed])
      } else {
        result(["state": "stale", "path": url.path])
      }
      return
    }
    result(["state": "ok", "path": url.path])
  }

  private func beginAccess(args: [String: Any], result: @escaping FlutterResult) {
    guard let path = args["path"] as? String,
          let encoded = args["bookmark"] as? String else {
      result(FlutterError(code: "bad_args", message: "path and bookmark are required", details: nil))
      return
    }
    guard let resolved = resolve(bookmark: encoded) else {
      result(["granted": false, "state": "gone"])
      return
    }
    let url = resolved.url
    guard FileManager.default.fileExists(atPath: url.path) else {
      result(["granted": false, "state": "gone"])
      return
    }
    if activeURLs[path] != nil {
      activeURLs[path]?.holders += 1
      result(["granted": true, "state": "ok", "path": url.path])
      return
    }
    let started = url.startAccessingSecurityScopedResource()
    if started { activeURLs[path] = (url, 1) }
    result([
      "granted": started,
      "state": started ? "ok" : "stale",
      "path": url.path,
    ])
  }

  private func endAccess(args: [String: Any], result: @escaping FlutterResult) {
    guard let path = args["path"] as? String else {
      result(FlutterError(code: "bad_args", message: "path is required", details: nil))
      return
    }
    if let active = activeURLs[path] {
      if active.holders > 1 {
        activeURLs[path]?.holders -= 1
      } else {
        activeURLs[path] = nil
        active.url.stopAccessingSecurityScopedResource()
      }
    }
    result(nil)
  }

  // MARK: - iCloud downloads

  private func startIcloudDownload(args: [String: Any], result: @escaping FlutterResult) {
    let paths = args["paths"] as? [String] ?? []
    let placeholdersOnly = args["placeholdersOnly"] as? Bool ?? false
    downloadLock.lock()
    if downloadRunning {
      downloadLock.unlock()
      result(FlutterError(code: "busy", message: "An iCloud download is already running", details: nil))
      return
    }
    downloadRunning = true
    downloadCancelled = false
    downloadLock.unlock()

    downloadQueue.async { [weak self] in
      guard let self = self else { return }
      let outcome = self.downloadItems(roots: paths, placeholdersOnly: placeholdersOnly)
      DispatchQueue.main.async {
        self.downloadLock.lock()
        self.downloadRunning = false
        self.downloadLock.unlock()
        result(outcome)
      }
    }
  }

  private func isDownloadCancelled() -> Bool {
    downloadLock.lock()
    defer { downloadLock.unlock() }
    return downloadCancelled
  }

  private func cancelIcloudDownload() {
    downloadLock.lock()
    downloadCancelled = true
    downloadLock.unlock()
  }

  /// The file that an older iOS shows as `.name.icloud` until it is downloaded.
  private func fileBehindPlaceholder(_ url: URL) -> URL? {
    let name = url.lastPathComponent
    guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return nil }
    return url.deletingLastPathComponent()
      .appendingPathComponent(String(name.dropFirst().dropLast(7)))
  }

  private func downloadItems(roots: [String], placeholdersOnly: Bool) -> [String: Any] {
    let fm = FileManager.default
    var pending: [URL] = []
    for root in roots {
      let rootURL = URL(fileURLWithPath: root)
      guard let enumerator = fm.enumerator(
        at: rootURL,
        includingPropertiesForKeys: [
          .isDirectoryKey,
          .isUbiquitousItemKey,
          .ubiquitousItemDownloadingStatusKey,
        ],
        options: [],
        errorHandler: nil
      ) else { continue }
      for case let url as URL in enumerator {
        if placeholdersOnly && fileBehindPlaceholder(url) == nil { continue }
        guard let values = try? url.resourceValues(forKeys: [
          .isDirectoryKey,
          .isUbiquitousItemKey,
          .ubiquitousItemDownloadingStatusKey,
        ]) else { continue }
        if values.isDirectory == true { continue }
        if values.isUbiquitousItem == true,
           values.ubiquitousItemDownloadingStatus != URLUbiquitousItemDownloadingStatus.current {
          pending.append(url)
        }
      }
    }

    let total = pending.count
    var downloaded = 0
    var failed: [String] = []
    emitProgress(downloaded: downloaded, total: total, current: "", finished: total == 0)

    for url in pending {
      if isDownloadCancelled() {
        return [
          "total": total,
          "downloaded": downloaded,
          "failed": failed,
          "cancelled": true,
        ]
      }
      var ready = false
      // A stuck iCloud download must not hang the backup; report it as failed.
      let deadline = Date().addingTimeInterval(300)
      do {
        try fm.startDownloadingUbiquitousItem(at: url)
        while !isDownloadCancelled() && Date() < deadline {
          // The placeholder is gone once its file is here.
          if let file = fileBehindPlaceholder(url), fm.fileExists(atPath: file.path) {
            ready = true
            break
          }
          let values = try? url.resourceValues(forKeys: [
            .ubiquitousItemDownloadingStatusKey,
            .ubiquitousItemDownloadingErrorKey,
          ])
          if values?.ubiquitousItemDownloadingStatus == URLUbiquitousItemDownloadingStatus.current {
            ready = true
            break
          }
          if values?.ubiquitousItemDownloadingError != nil { break }
          Thread.sleep(forTimeInterval: 0.15)
        }
      } catch {
        ready = false
      }
      if isDownloadCancelled() {
        return [
          "total": total,
          "downloaded": downloaded,
          "failed": failed,
          "cancelled": true,
        ]
      }
      if !ready { failed.append(url.path) }
      downloaded += 1
      emitProgress(downloaded: downloaded, total: total, current: url.path, finished: false)
    }
    return [
      "total": total,
      "downloaded": downloaded,
      "failed": failed,
      "cancelled": false,
    ]
  }

  private func emitProgress(downloaded: Int, total: Int, current: String, finished: Bool) {
    DispatchQueue.main.async { [weak self] in
      self?.progressSink?([
        "downloaded": downloaded,
        "total": total,
        "current": current,
        "finished": finished,
      ])
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    progressSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    progressSink = nil
    return nil
  }
}
