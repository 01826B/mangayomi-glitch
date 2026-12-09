import Foundation
#if canImport(FoundationModels)
import FoundationModels

enum AppleIntelligenceFailureGlitch: Error {
  case failure(String)
}

struct AppleIntelligenceDiagnosticGlitch: Error {
  let code: String
  let mode: String
  let stage: String
  let counts: [String: Int]

  var details: [String: Any] {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    var value: [String: Any] = ["mode": mode, "stage": stage,
      "os": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"]
    for (key, count) in counts { value[key] = count }
    return value
  }
}

@available(iOS 26.0, macOS 26.0, *)
enum AppleIntelligenceGlitch {
  static func availability(languages: [String]) -> String {
    let model = SystemLanguageModel.default
    switch model.availability {
    case .available:
      return languages.allSatisfy { model.supportsLocale(Locale(identifier: $0)) }
        ? "available" : "unsupported_language"
    case .unavailable(let reason):
      switch reason {
      case .deviceNotEligible: return "device_not_eligible"
      case .appleIntelligenceNotEnabled: return "not_enabled"
      case .modelNotReady: return "model_not_ready"
      @unknown default: return "unavailable"
      }
    @unknown default: return "unavailable"
    }
  }

  static func generate(instructions: String, input: String, languages: [String],
                       schema: [String: Any]?, responseTokenReserve: Int) async throws -> String {
    var stage = "availability"
    var counts: [String: Int] = [:]
    do {
      try Task.checkCancellation()
      let status = availability(languages: languages)
      guard status == "available" else { throw AppleIntelligenceFailureGlitch.failure(status) }
      let model = SystemLanguageModel.default
      stage = "preflight"
      counts["contextTokens"] = model.contextSize
      counts["reservedTokens"] = responseTokenReserve
      guard responseTokenReserve > 0, responseTokenReserve < model.contextSize else {
        throw AppleIntelligenceFailureGlitch.failure("context_budget")
      }
      stage = "schema"
      let outputSchema = try schema.map {
        try GenerationSchema(root: dynamicSchema($0), dependencies: [])
      }
      let session = LanguageModelSession(model: model, instructions: instructions)
      stage = "preflight"
      if #available(iOS 26.4, macOS 26.4, *) {
        let instructionsTokens = try await model.tokenCount(for: Instructions(instructions))
        counts["instructionsTokens"] = instructionsTokens
        let inputTokens = try await model.tokenCount(for: Prompt(input))
        counts["inputTokens"] = inputTokens
        var schemaTokens = 0
        if let outputSchema { schemaTokens = try await model.tokenCount(for: outputSchema) }
        counts["schemaTokens"] = schemaTokens
        guard instructionsTokens + inputTokens + schemaTokens + responseTokenReserve + 64 <= model.contextSize else {
          throw AppleIntelligenceFailureGlitch.failure("context_budget")
        }
      }
      let options = GenerationOptions(samplingMode: .greedy)
      stage = "generate"
      let output: String
      if let outputSchema {
        output = try await session.respond(to: input, schema: outputSchema, options: options).content.jsonString
      } else {
        output = try await session.respond(to: input, options: options).content
      }
      try Task.checkCancellation()
      return output
    } catch {
      throw AppleIntelligenceDiagnosticGlitch(code: errorCode(error),
        mode: schema == nil ? "plain" : "guided", stage: stage, counts: counts)
    }
  }

  static func dynamicSchema(_ value: [String: Any], depth: Int = 0) throws -> DynamicGenerationSchema {
    guard depth < 8 else { throw AppleIntelligenceFailureGlitch.failure("invalid_schema") }
    switch value["type"] as? String {
    case "string": return DynamicGenerationSchema(type: String.self)
    case "integer": return DynamicGenerationSchema(type: Int.self)
    case "array":
      guard let item = value["items"] as? [String: Any] else { break }
      return try DynamicGenerationSchema(arrayOf: dynamicSchema(item, depth: depth + 1))
    case "object":
      guard let name = value["name"] as? String,
            let fields = value["properties"] as? [[String: Any]], !fields.isEmpty, fields.count <= 32 else { break }
      return try DynamicGenerationSchema(name: name, properties: fields.map { field in
        guard let key = field["name"] as? String,
              let schema = field["schema"] as? [String: Any] else {
          throw AppleIntelligenceFailureGlitch.failure("invalid_schema")
        }
        return try DynamicGenerationSchema.Property(name: key, schema: dynamicSchema(schema, depth: depth + 1))
      })
    default: break
    }
    throw AppleIntelligenceFailureGlitch.failure("invalid_schema")
  }

  static func errorCode(_ error: Error) -> String {
    if let diagnostic = error as? AppleIntelligenceDiagnosticGlitch { return diagnostic.code }
    if error is CancellationError { return "cancelled" }
    if case AppleIntelligenceFailureGlitch.failure(let code) = error { return code }
    if #available(iOS 27.0, macOS 27.0, *) {
      if let failure = error as? LanguageModelError {
        switch failure {
        case .contextSizeExceeded: return "context_budget"
        case .guardrailViolation: return "guardrail"
        case .refusal: return "refusal"
        case .unsupportedLanguageOrLocale: return "unsupported_language"
        case .rateLimited: return "busy"
        case .timeout: return "timeout"
        default: return "generation_failed"
        }
      }
      if error is SystemLanguageModel.Error { return "model_not_ready" }
      if error is LanguageModelSession.Error { return "busy" }
      return "generation_failed"
    } else {
      return legacyErrorCode(error)
    }
  }

  @available(iOS, introduced: 26.0, deprecated: 27.0)
  @available(macOS, introduced: 26.0, deprecated: 27.0)
  private static func legacyErrorCode(_ error: Error) -> String {
    if let failure = error as? LanguageModelSession.GenerationError {
      switch failure {
      case .exceededContextWindowSize: return "context_budget"
      case .assetsUnavailable: return "model_not_ready"
      case .guardrailViolation: return "guardrail"
      case .refusal: return "refusal"
      case .unsupportedLanguageOrLocale: return "unsupported_language"
      case .rateLimited, .concurrentRequests: return "busy"
      case .decodingFailure: return "invalid_output"
      default: return "generation_failed"
      }
    }
    return "generation_failed"
  }
}
#endif
