import Flutter
import UIKit
import UniformTypeIdentifiers
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    keepDataFolderOutOfBackups()
    registerBackgroundWork()
    // Without it a tap on a notification only opens the app.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// iOS wants the task known before the app has started. It runs in an engine of
  /// its own, which needs the plugins and the folders too.
  private func registerBackgroundWork() {
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
      if let registrar = registry.registrar(forPlugin: "FolderAccessChannel") {
        FolderAccessChannel.shared.register(with: registrar.messenger())
      }
    }
    WorkmanagerPlugin.registerBGProcessingTask(
      withIdentifier: "org.syncter.app.background-work"
    )
  }

  /// iCloud backs up the small copy in Library/phone_copy instead. The data
  /// folder has names of files in encrypted backups, and the state of folder
  /// syncs, which would be wrong on another iPhone.
  private func keepDataFolderOutOfBackups() {
    let files = FileManager.default
    guard var folder = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return }
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    do {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try folder.setResourceValues(values)
    } catch {
      NSLog("[AppDelegate] data folder not left out of backups: \(error.localizedDescription)")
    }
  }

  private var hasWork = false
  private var extraTime = UIBackgroundTaskIdentifier.invalid

  /// While a job runs, the screen stays on: iOS stops Syncter when it locks. After
  /// the app is left, iOS gives a short time, often enough to finish a small job.
  private func keepRunning(_ working: Bool) {
    hasWork = working
    UIApplication.shared.isIdleTimerDisabled = working
    if !working { endExtraTime() }
  }

  @objc private func leftTheApp() {
    guard hasWork, extraTime == .invalid else { return }
    extraTime = UIApplication.shared.beginBackgroundTask(withName: "org.syncter.job") {
      [weak self] in self?.endExtraTime()
    }
  }

  @objc private func endExtraTime() {
    guard extraTime != .invalid else { return }
    UIApplication.shared.endBackgroundTask(extraTime)
    extraTime = .invalid
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FolderAccessChannel.shared.register(with: messenger)
    PasskeyChannel.shared.register(with: messenger)
    SignInSheetChannel.shared.register(with: messenger)
    let deviceNameChannel = FlutterMethodChannel(
      name: "org.syncter/device_name",
      binaryMessenger: messenger
    )
    deviceNameChannel.setMethodCallHandler { call, result in
      guard call.method == "deviceName" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(UIDevice.current.name)
    }
    let keepRunningChannel = FlutterMethodChannel(
      name: "org.syncter/keep_running",
      binaryMessenger: messenger
    )
    keepRunningChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "set" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.keepRunning((call.arguments as? [String: Any])?["work"] is String)
      result(false)
    }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(leftTheApp),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(
      self, selector: #selector(endExtraTime),
      name: UIApplication.willEnterForegroundNotification, object: nil)
    let clipboardChannel = FlutterMethodChannel(
      name: "org.syncter/clipboard",
      binaryMessenger: messenger
    )
    clipboardChannel.setMethodCallHandler { call, result in
      guard call.method == "copySecret",
        let arguments = call.arguments as? [String: Any],
        let text = arguments["text"] as? String,
        let milliseconds = arguments["milliseconds"] as? Int
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      // iOS removes it by itself, also while Syncter is closed, and sends it
      // to no other device.
      UIPasteboard.general.setItems(
        [[UTType.utf8PlainText.identifier: text]],
        options: [
          .localOnly: true,
          .expirationDate: Date(timeIntervalSinceNow: Double(milliseconds) / 1000),
        ]
      )
      result(nil)
    }
  }
}
