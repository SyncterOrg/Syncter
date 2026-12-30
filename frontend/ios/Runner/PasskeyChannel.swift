import AuthenticationServices
import CryptoKit

#if os(macOS)
  import Cocoa
  import FlutterMacOS
#else
  import Flutter
  import UIKit
#endif

/// The system's passkey prompt on iOS and macOS. It takes and answers the
/// WebAuthn JSON that browsers and Android use.
final class PasskeyChannel: NSObject {
  static let shared = PasskeyChannel()

  private var controller: ASAuthorizationController?
  private var pending: FlutterResult?

  func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "org.syncter/passkeys",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method == "cancel" {
        if #available(iOS 16.0, *) { self.controller?.cancel() }
        result(nil)
        return
      }
      guard #available(iOS 16.0, *) else {
        result(
          FlutterError(code: "passkey_no_provider", message: "Passkeys need iOS 16", details: nil))
        return
      }
      let json = (call.arguments as? String).flatMap { $0.data(using: .utf8) }
      let options = json.flatMap { try? JSONSerialization.jsonObject(with: $0) }
      guard let options = options as? [String: Any],
        let requests = self.requests(call.method, options)
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      #if os(macOS)
        if !self.canAnswer(options) {
          result(
            FlutterError(
              code: "passkey_app_not_linked", message: "Not in this app or macOS", details: nil))
          return
        }
      #endif
      self.show(requests, result)
    }
  }

  #if os(macOS)
    /// Whether this app and this macOS can answer. An app that you build yourself
    /// has no domain in its signature, and only macOS 15 gives the key output that
    /// an unlock needs.
    private func canAnswer(_ options: [String: Any]) -> Bool {
      let prf = (options["extensions"] as? [String: Any])?["prf"] as? [String: Any]
      if prf?["evalByCredential"] != nil, #unavailable(macOS 15.0) { return false }
      let domain = options["rpId"] ?? (options["rp"] as? [String: Any])?["id"]
      guard let domain = domain as? String, let task = SecTaskCreateFromSelf(nil) else {
        return false
      }
      let claimed = SecTaskCopyValueForEntitlement(
        task, "com.apple.developer.associated-domains" as CFString, nil)
      return (claimed as? [String])?.contains("webcredentials:\(domain)") ?? false
    }
  #endif

  @available(iOS 16.0, *)
  private func show(_ requests: [ASAuthorizationRequest], _ result: @escaping FlutterResult) {
    let previous = controller
    finish(FlutterError(code: "cancelled", message: "Another prompt opened", details: nil))
    previous?.cancel()
    pending = result
    let controller = ASAuthorizationController(authorizationRequests: requests)
    controller.delegate = self
    controller.presentationContextProvider = self
    self.controller = controller
    controller.performRequests()
  }

  private func finish(_ answer: Any?) {
    let result = pending
    pending = nil
    controller = nil
    result?(answer)
  }

  @available(iOS 16.0, *)
  private func requests(_ method: String, _ options: [String: Any]) -> [ASAuthorizationRequest]? {
    guard let challenge = bytes(options["challenge"]) else { return nil }
    let extensions = options["extensions"] as? [String: Any]
    let prf = extensions?["prf"] as? [String: Any]
    switch method {
    case "register":
      return registerRequest(options, challenge, prf).map { [$0] }
    case "authenticate":
      return authenticateRequests(options, challenge, prf)
    default:
      return nil
    }
  }

  @available(iOS 16.0, *)
  private func registerRequest(
    _ options: [String: Any], _ challenge: Data, _ prf: [String: Any]?
  ) -> ASAuthorizationRequest? {
    guard let domain = (options["rp"] as? [String: Any])?["id"] as? String,
      let user = options["user"] as? [String: Any],
      let userID = bytes(user["id"]),
      let name = user["name"] as? String
    else { return nil }
    let selection = options["authenticatorSelection"] as? [String: Any]
    let known = credentialIDs(options["excludeCredentials"])
    if selection?["authenticatorAttachment"] as? String == "cross-platform" {
      let request = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(
        relyingPartyIdentifier: domain
      ).createCredentialRegistrationRequest(
        challenge: challenge, displayName: name, name: name, userID: userID)
      let algorithms = (options["pubKeyCredParams"] as? [[String: Any]] ?? [])
        .compactMap { $0["alg"] as? Int }
      request.credentialParameters = algorithms.map {
        ASAuthorizationPublicKeyCredentialParameters(algorithm: ASCOSEAlgorithmIdentifier($0))
      }
      request.residentKeyPreference = .discouraged
      if #available(iOS 17.4, macOS 14.4, *) {
        request.excludedCredentials = known.map(securityKey)
      }
      return request
    }
    let request = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: domain
    ).createCredentialRegistrationRequest(challenge: challenge, name: name, userID: userID)
    if #available(iOS 17.4, macOS 14.4, *) {
      request.excludedCredentials = known.map {
        ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
      }
    }
    if #available(iOS 18.0, macOS 15.0, *), let salt = salt(prf?["eval"]) {
      request.prf = .inputValues(salt)
    }
    return request
  }

  /// One request for passkeys and one for security keys: the person uses either.
  @available(iOS 16.0, *)
  private func authenticateRequests(
    _ options: [String: Any], _ challenge: Data, _ prf: [String: Any]?
  ) -> [ASAuthorizationRequest]? {
    guard let domain = options["rpId"] as? String else { return nil }
    let allowed = credentialIDs(options["allowCredentials"])
    let passkey = ASAuthorizationPlatformPublicKeyCredentialProvider(
      relyingPartyIdentifier: domain
    ).createCredentialAssertionRequest(challenge: challenge)
    passkey.allowedCredentials = allowed.map {
      ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0)
    }
    if #available(iOS 18.0, macOS 15.0, *) {
      // An unlock sends the salt of each passkey.
      var salts: [Data: ASAuthorizationPublicKeyCredentialPRFAssertionInput.InputValues] = [:]
      for (id, value) in prf?["evalByCredential"] as? [String: Any] ?? [:] {
        if let id = bytes(id), let salt = salt(value) { salts[id] = salt }
      }
      if !salts.isEmpty {
        passkey.prf = .perCredentialInputValues(salts)
      } else if let salt = salt(prf?["eval"]) {
        passkey.prf = .inputValues(salt)
      }
    }
    // This prompt gets no key output from a security key, and an unlock needs one.
    if prf?["evalByCredential"] != nil { return [passkey] }
    let key = ASAuthorizationSecurityKeyPublicKeyCredentialProvider(
      relyingPartyIdentifier: domain
    ).createCredentialAssertionRequest(challenge: challenge)
    key.allowedCredentials = allowed.map(securityKey)
    return [passkey, key]
  }

  private func securityKey(_ id: Data) -> ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor {
    ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor(
      credentialID: id,
      transports: ASAuthorizationSecurityKeyPublicKeyCredentialDescriptor.Transport.allSupported)
  }

  @available(iOS 18.0, macOS 15.0, *)
  private func salt(_ value: Any?) -> ASAuthorizationPublicKeyCredentialPRFAssertionInput
    .InputValues?
  {
    bytes((value as? [String: Any])?["first"]).map { .init(saltInput1: $0) }
  }

  private func credentialIDs(_ list: Any?) -> [Data] {
    (list as? [[String: Any]] ?? []).compactMap { bytes($0["id"]) }
  }

  /// The bytes of base64url text.
  private func bytes(_ value: Any?) -> Data? {
    guard var text = value as? String else { return nil }
    text = text.replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    text += String(repeating: "=", count: (4 - text.count % 4) % 4)
    return Data(base64Encoded: text)
  }
}

@available(iOS 16.0, *)
extension PasskeyChannel: ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    #if os(macOS)
      return NSApp.keyWindow ?? NSApp.mainWindow ?? ASPresentationAnchor()
    #else
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
      return scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        ?? ASPresentationAnchor()
    #endif
  }

  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    guard controller === self.controller else { return }
    var response: [String: Any] = [:]
    var results: [String: Any] = [:]
    let id: Data
    switch authorization.credential {
    case let made as ASAuthorizationPublicKeyCredentialRegistration:
      id = made.credentialID
      response["clientDataJSON"] = text(made.rawClientDataJSON)
      response["attestationObject"] = made.rawAttestationObject.map(text)
      if #available(iOS 18.0, macOS 15.0, *),
        let prf = (made as? ASAuthorizationPlatformPublicKeyCredentialRegistration)?.prf
      {
        results["prf"] = output(prf.first, enabled: prf.isSupported)
      }
    case let used as ASAuthorizationPublicKeyCredentialAssertion:
      id = used.credentialID
      response["clientDataJSON"] = text(used.rawClientDataJSON)
      response["authenticatorData"] = text(used.rawAuthenticatorData)
      response["signature"] = text(used.signature)
      response["userHandle"] = (used.userID as Data?).map(text)
      if #available(iOS 18.0, macOS 15.0, *),
        let prf = (used as? ASAuthorizationPlatformPublicKeyCredentialAssertion)?.prf
      {
        results["prf"] = output(prf.first, enabled: true)
      }
    default:
      finish(FlutterError(code: "passkey_prompt_failed", message: "Not a passkey", details: nil))
      return
    }
    let credential: [String: Any] = [
      "id": text(id),
      "rawId": text(id),
      "type": "public-key",
      "response": response,
      "clientExtensionResults": results,
    ]
    let json = try? JSONSerialization.data(withJSONObject: credential)
    finish(json.flatMap { String(data: $0, encoding: .utf8) })
  }

  func authorizationController(
    controller: ASAuthorizationController, didCompleteWithError error: Error
  ) {
    guard controller === self.controller else { return }
    let message = error.localizedDescription
    var code = "passkey_prompt_failed"
    if message.contains("not associated with domain") {
      code = "passkey_app_not_linked"
    } else if let error = error as? ASAuthorizationError {
      if error.code == .canceled { code = "cancelled" }
      if #available(iOS 18.0, macOS 15.0, *), error.code == .matchedExcludedCredential {
        code = "passkey_exists"
      }
    }
    finish(FlutterError(code: code, message: message, details: nil))
  }

  /// The key output as WebAuthn JSON. It goes to the engine and nowhere else.
  private func output(_ key: SymmetricKey?, enabled: Bool) -> [String: Any] {
    guard let key = key else { return ["enabled": enabled] }
    return ["enabled": enabled, "results": ["first": text(key.withUnsafeBytes { Data($0) })]]
  }

  private func text(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}
