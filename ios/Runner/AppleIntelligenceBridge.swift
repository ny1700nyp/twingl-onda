import Foundation
import UIKit

#if canImport(FoundationModels)
import FoundationModels
#endif

/// On-device text via **Apple Intelligence** using Apple's **Foundation Models** framework
/// (`SystemLanguageModel` / `LanguageModelSession`). Requires iOS 26+ and a toolchain
/// that ships the `FoundationModels` module (Xcode 26+).
enum AppleIntelligenceBridge {
  /// Plain text for Flutter, or a line prefixed with `[[apple_error]]` on failure.
  static func generate(prompt: String) async -> String {
    #if canImport(FoundationModels)
    if #available(iOS 26.0, *) {
      return await generateWithFoundationModels(prompt: prompt)
    }
    #endif
    return "[[apple_error]] Requires iOS 26+ with Apple Intelligence / Foundation Models available."
  }

  #if canImport(FoundationModels)
  @available(iOS 26.0, *)
  private static func generateWithFoundationModels(prompt: String) async -> String {
    let model = SystemLanguageModel.default
    switch model.availability {
    case .available:
      break
    case .unavailable(let reason):
      return "[[apple_error]] Model unavailable: \(String(describing: reason))"
    }

    do {
      let session = LanguageModelSession(
        instructions: """
          You help the TwinglOnda prompt-chaining app. Answer briefly (under ~200 words). \
          Be concrete and actionable. If the user language is Korean, reply in Korean.
          """
      )
      let response = try await session.respond(to: Prompt(prompt))
      return response.content
    } catch {
      return "[[apple_error]] \(String(describing: error))"
    }
  }
  #endif
}
