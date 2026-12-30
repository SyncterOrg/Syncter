import AuthenticationServices
import Flutter
import UIKit

/// The system's sign-in sheet. Apple wants a sign-in to stay in the app instead of
/// going to Safari (App Review Guideline 4).
final class SignInSheetChannel: NSObject, ASWebAuthenticationPresentationContextProviding {
  static let shared = SignInSheetChannel()

  private var session: ASWebAuthenticationSession?

  /// Answers the open call once. The sheet may stay silent when the app closes it.
  private var finish: ((Any?) -> Void)?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.syncter/sign_in_sheet",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "open":
        guard let url = (call.arguments as? String).flatMap(URL.init(string:)) else {
          result(FlutterError(code: "sign_in_sheet_failed", message: "Not an address", details: nil))
          return
        }
        self?.open(url, result)
      case "close":
        self?.close()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func close() {
    session?.cancel()
    session = nil
    finish?(nil)
    finish = nil
  }

  /// Answers with the `syncter://` address the page went to, or with nil when the
  /// sheet was closed before.
  private func open(_ url: URL, _ result: @escaping FlutterResult) {
    close()
    var waiting: FlutterResult? = result
    let finish: (Any?) -> Void = { answer in
      waiting?(answer)
      waiting = nil
    }
    let failed = { (message: String) in
      finish(FlutterError(code: "sign_in_sheet_failed", message: message, details: nil))
    }
    let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "syncter") {
      answer, error in
      if let error = error,
        (error as? ASWebAuthenticationSessionError)?.code != .canceledLogin
      {
        failed(error.localizedDescription)
      } else {
        finish(answer?.absoluteString)
      }
    }
    session.presentationContextProvider = self
    self.session = session
    self.finish = finish
    if !session.start() { failed("The sheet did not open") }
  }

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
      ?? ASPresentationAnchor()
  }
}
