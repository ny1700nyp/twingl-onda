import CoreML
import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  private static var didRegisterChannel = false

  override func sceneDidBecomeActive(_ scene: UIScene) {
    super.sceneDidBecomeActive(scene)
    Self.setupChannelIfNeeded(scene: scene)
  }

  private static func setupChannelIfNeeded(scene: UIScene) {
    guard !didRegisterChannel else { return }
    guard let windowScene = scene as? UIWindowScene else { return }
    guard
      let flutterViewController = windowScene.windows
        .compactMap({ $0.rootViewController as? FlutterViewController })
        .first
    else {
      return
    }

    didRegisterChannel = true
    let channel = FlutterMethodChannel(
      name: "com.twingl.onda/on_device_ai",
      binaryMessenger: flutterViewController.binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "getEnvironmentReport":
        result(Self.buildIosReport())
      case "nanoGenerateContent":
        guard let args = call.arguments as? [String: Any],
          let prompt = args["prompt"] as? String,
          !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
          result(
            FlutterError(
              code: "BAD_ARGS", message: "prompt (non-empty string) is required", details: nil))
          return
        }
        Task {
          let out = await AppleIntelligenceBridge.generate(prompt: prompt)
          await MainActor.run {
            result(out)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func buildIosReport() -> String {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    let systemVersion = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"

    let coreML: [String: Any] = [
      "framework": "linked",
      "runtimeSymbol": String(describing: MLModel.self),
      "note":
        "Core ML is Apple's on-device ML runtime. Convert models to .mlmodel / .mlpackage in Xcode and run predictions with Core ML APIs.",
    ]

    let appleIntelligence: [String: Any] = {
      var base: [String: Any] = [
        "product": "Apple Intelligence",
        "onDeviceRuntime": "FoundationModels (SystemLanguageModel / LanguageModelSession)",
        "documentation": "https://developer.apple.com/documentation/FoundationModels",
        "requirements": "iOS 26+, compatible device, Apple Intelligence enabled in Settings",
      ]
      #if canImport(FoundationModels)
      base["foundationModelsModule"] = "linked"
      #else
      base["foundationModelsModule"] = "not_in_toolchain"
      base["note"] = "Open in Xcode 26+ to compile the FoundationModels-backed bridge."
      #endif
      return base
    }()

    let root: [String: Any] = [
      "platform": "ios",
      "systemVersion": systemVersion,
      "deviceModel": UIDevice.current.model,
      "coreML": coreML,
      "appleIntelligence": appleIntelligence,
    ]

    do {
      let data = try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys, .prettyPrinted])
      return String(data: data, encoding: .utf8) ?? "{\"error\":\"utf8\"}"
    } catch {
      return "{\"error\":\"json_serialization\",\"message\":\"\(String(describing: error))\"}"
    }
  }
}
