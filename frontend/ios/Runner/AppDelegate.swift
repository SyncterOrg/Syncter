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

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FolderAccessChannel.shared.register(with: messenger)
    PasskeyChannel.shared.register(with: messenger)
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
