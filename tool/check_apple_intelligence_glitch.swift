import Foundation
import FoundationModels

@main
struct CheckAppleIntelligenceGlitch {
  static func main() async throws {
    guard #available(macOS 26.0, *) else { print("SKIP: OS"); return }
    let schema: [String: Any] = [
      "type": "object", "name": "SyntheticTranslation", "properties": [
        ["name": "id", "schema": ["type": "integer"]],
        ["name": "text", "schema": ["type": "string"]]
      ]
    ]
    _ = try GenerationSchema(root: AppleIntelligenceGlitch.dynamicSchema(schema), dependencies: [])
    do {
      _ = try AppleIntelligenceGlitch.dynamicSchema(["type": "unsupported"])
      preconditionFailure("invalid schema accepted")
    } catch { precondition(AppleIntelligenceGlitch.errorCode(error) == "invalid_schema") }
    precondition(AppleIntelligenceGlitch.errorCode(CancellationError()) == "cancelled")
    print("PASS: schema and cancellation fixtures")
    guard CommandLine.arguments.contains("--generate") else { return }
    let status = AppleIntelligenceGlitch.availability(languages: ["ja", "ko"])
    print("availability: \(status)")
    guard status == "available" else { print("SKIP: real model"); return }
    let plain = try await AppleIntelligenceGlitch.generate(
      instructions: "Translate Japanese to Korean. Return only the translation.",
      input: "猫は窓のそばにいます。", languages: ["ja", "ko"], schema: nil, responseTokenReserve: 256)
    precondition(!plain.isEmpty)
    print("synthetic plain: \(plain)")
    let structured = try await AppleIntelligenceGlitch.generate(
      instructions: "Translate Japanese to Korean. Copy the supplied integer id exactly.",
      input: "id: 7, text: 猫は窓のそばにいます。", languages: ["ja", "ko"], schema: schema, responseTokenReserve: 256)
    let value = try JSONSerialization.jsonObject(with: Data(structured.utf8)) as! [String: Any]
    precondition(value["id"] as? Int == 7 && !(value["text"] as! String).isEmpty)
    print("synthetic structured: \(structured)")
    do {
      _ = try await AppleIntelligenceGlitch.generate(
        instructions: "Translate.", input: String(repeating: "猫", count: 10000),
        languages: ["ja", "ko"], schema: nil, responseTokenReserve: 256)
      preconditionFailure("context overflow accepted")
    } catch {
      precondition(AppleIntelligenceGlitch.errorCode(error) == "context_budget")
      let diagnostic = error as! AppleIntelligenceDiagnosticGlitch
      precondition(diagnostic.mode == "plain")
      if #available(macOS 26.4, *) {
        precondition(diagnostic.stage == "preflight" && diagnostic.counts["inputTokens"]! > 0)
      }
      precondition(diagnostic.details["input"] == nil && diagnostic.details["instructions"] == nil)
    }
    do {
      _ = try await AppleIntelligenceGlitch.generate(instructions: "Translate", input: "test",
        languages: ["zz-XX"], schema: nil, responseTokenReserve: 256)
      preconditionFailure("unsupported language accepted")
    } catch {
      precondition(AppleIntelligenceGlitch.errorCode(error) == "unsupported_language")
      let diagnostic = error as! AppleIntelligenceDiagnosticGlitch
      precondition(diagnostic.stage == "availability" && diagnostic.counts.isEmpty)
    }
    let cancelled = Task {
      try await AppleIntelligenceGlitch.generate(
        instructions: "Write a long fictional story about a cat.", input: "Begin.",
        languages: ["en"], schema: nil, responseTokenReserve: 1024)
    }
    try await Task.sleep(for: .milliseconds(100))
    cancelled.cancel()
    do {
      _ = try await cancelled.value
      preconditionFailure("cancelled generation completed")
    } catch { precondition(AppleIntelligenceGlitch.errorCode(error) == "cancelled") }
    let recovered = try await AppleIntelligenceGlitch.generate(
      instructions: "Reply with one word.", input: "Say hello.",
      languages: ["en"], schema: nil, responseTokenReserve: 128)
    precondition(!recovered.isEmpty)
    print("PASS: real model, context budget, unsupported language, cancellation and recovery")
  }
}
