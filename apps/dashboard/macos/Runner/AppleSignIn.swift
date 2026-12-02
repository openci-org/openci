import AuthenticationServices
import Cocoa
import FlutterMacOS

final class AppleSignIn: NSObject, FlutterPlatformViewFactory, ASAuthorizationControllerDelegate,
  ASAuthorizationControllerPresentationContextProviding
{
  private static let buttonType = "org.openci.dashboard/apple_button"
  private let messenger: FlutterBinaryMessenger
  private weak var window: NSWindow?
  private var pendingResult: FlutterResult?
  private var authorizationController: ASAuthorizationController?

  init(registrar: FlutterPluginRegistrar, window: NSWindow) {
    self.messenger = registrar.messenger
    self.window = window
    super.init()
    registrar.register(self, withId: Self.buttonType)
    let channel = FlutterMethodChannel(
      name: "org.openci.dashboard/apple_sign_in", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "requestCredential" else { return result(FlutterMethodNotImplemented) }
      guard let self, let args = call.arguments as? [String: Any],
        let nonce = args["nonce"] as? String, let requestProfile = args["requestProfile"] as? Bool
      else {
        return result(FlutterError(code: "invalid-request", message: nil, details: nil))
      }
      guard self.pendingResult == nil else {
        return result(FlutterError(code: "operation-in-progress", message: nil, details: nil))
      }
      let request = ASAuthorizationAppleIDProvider().createRequest()
      request.nonce = nonce
      request.requestedScopes = requestProfile ? [.email, .fullName] : []
      let controller = ASAuthorizationController(authorizationRequests: [request])
      self.pendingResult = result
      self.authorizationController = controller
      controller.delegate = self
      controller.presentationContextProvider = self
      controller.performRequests()
    }
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    let options = args as? [String: Any]
    let style: ASAuthorizationAppleIDButton.Style =
      options?["dark"] as? Bool == true ? .white : .black
    let button = ASAuthorizationAppleIDButton(type: .continue, style: style)
    button.tag = Int(viewId)
    button.isEnabled = options?["enabled"] as? Bool == true
    button.setAccessibilityLabel(options?["label"] as? String)
    button.target = self
    button.action = #selector(pressed(_:))
    return button
  }

  @objc private func pressed(_ sender: NSControl) {
    let button = FlutterMethodChannel(
      name: "\(Self.buttonType)/\(sender.tag)", binaryMessenger: messenger)
    button.invokeMethod("pressed", arguments: nil)
  }

  func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
    window ?? NSApp.keyWindow ?? ASPresentationAnchor()
  }

  func authorizationController(
    controller: ASAuthorizationController,
    didCompleteWithAuthorization authorization: ASAuthorization
  ) {
    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
      let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) })
    else {
      return finish(FlutterError(code: "invalid-credential", message: nil, details: nil))
    }
    var response = ["identityToken": token]
    response["authorizationCode"] = credential.authorizationCode.flatMap {
      String(data: $0, encoding: .utf8)
    }
    response["givenName"] = credential.fullName?.givenName
    response["familyName"] = credential.fullName?.familyName
    finish(response)
  }

  func authorizationController(
    controller: ASAuthorizationController, didCompleteWithError error: Error
  ) {
    if (error as? ASAuthorizationError)?.code == .canceled { return finish(nil) }
    finish(
      FlutterError(code: "apple-sign-in-failed", message: error.localizedDescription, details: nil))
  }

  private func finish(_ value: Any?) {
    let result = pendingResult
    pendingResult = nil
    authorizationController = nil
    result?(value)
  }
}
