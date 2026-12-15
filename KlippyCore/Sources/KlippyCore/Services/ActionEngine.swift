import Foundation

/// Outcome of executing a `ClipActionCommand`.
public enum ActionExecutionResult: Sendable, Equatable {
    case transformedText(String, copyToClipboard: Bool)
    case openURL(URL)
    case shellOutput(String, exitCode: Int32, copyToClipboard: Bool)
    case failed(String)
}

/// Evaluates Klipper-style regex action rules and executes transforms, URL actions, and macOS shell commands.
public struct ActionEngine: Sendable {
    public init() {}

    /// Returns all enabled rules whose regex matches the item's text or file path.
    public func matchingRules(for item: ClipItem, rules: [ClipActionRule]) -> [ClipActionRule] {
        guard let targetText = matchableText(for: item), !targetText.isEmpty else {
            return []
        }

        return rules.filter { rule in
            guard rule.isEnabled else { return false }
            let options: NSRegularExpression.Options = rule.isCaseSensitive ? [] : [.caseInsensitive]
            guard let regex = try? NSRegularExpression(pattern: rule.pattern, options: options) else {
                return false
            }
            let range = NSRange(targetText.startIndex..<targetText.endIndex, in: targetText)
            return regex.firstMatch(in: targetText, options: [], range: range) != nil
        }
    }

    /// Executes a command against a `ClipItem`.
    public func execute(_ command: ClipActionCommand, on item: ClipItem) async -> ActionExecutionResult {
        let input = matchableText(for: item) ?? ""

        switch command.kind {
        case .transform:
            guard let transform = command.transform else {
                return .failed("No transform configured.")
            }
            guard let output = apply(transform, to: input) else {
                return .failed("Could not apply \(transform.rawValue) to this item.")
            }
            return .transformedText(output, copyToClipboard: command.outputToClipboard)

        case .copyTemplate:
            let formatted = substitutePlaceholders(in: command.commandTemplate, text: input)
            return .transformedText(formatted, copyToClipboard: true)

        case .openURL:
            let urlString = substitutePlaceholders(in: command.commandTemplate, text: input)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: urlString), url.scheme != nil else {
                return .failed("Invalid URL: \(urlString)")
            }
            return .openURL(url)

        case .shellCommand:
            #if os(macOS)
            return await runShellCommand(
                command.commandTemplate,
                input: input,
                outputToClipboard: command.outputToClipboard
            )
            #else
            return .failed("Shell commands are only supported on macOS.")
            #endif
        }
    }

    public func apply(_ transform: TextTransform, to text: String) -> String? {
        switch transform {
        case .trimWhitespace:
            return text.trimmingCharacters(in: .whitespacesAndNewlines)

        case .uppercase:
            return text.uppercased()

        case .lowercase:
            return text.lowercased()

        case .titleCase:
            return text.localizedCapitalized

        case .prettyJSON:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                  let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]),
                  let result = String(data: pretty, encoding: .utf8) else {
                return nil
            }
            return result

        case .minifyJSON:
            guard let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                  let compact = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
                  let result = String(data: compact, encoding: .utf8) else {
                return nil
            }
            return result

        case .urlEncode:
            return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)

        case .urlDecode:
            return text.removingPercentEncoding

        case .base64Encode:
            return Data(text.utf8).base64EncodedString()

        case .base64Decode:
            guard let data = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  let decoded = String(data: data, encoding: .utf8) else {
                return nil
            }
            return decoded

        case .sortLines:
            let lines = text.components(separatedBy: .newlines)
            return lines.sorted().joined(separator: "\n")

        case .deduplicateLines:
            var seen = Set<String>()
            let unique = text.components(separatedBy: .newlines).filter { line in
                seen.insert(line).inserted
            }
            return unique.joined(separator: "\n")

        case .extractURLs:
            guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
                return nil
            }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            let urls = detector.matches(in: text, options: [], range: range)
                .compactMap { $0.url?.absoluteString }
            return urls.isEmpty ? nil : urls.joined(separator: "\n")
        }
    }

    private func matchableText(for item: ClipItem) -> String? {
        switch item.contentType {
        case .text, .richText, .url:
            return item.textContent
        case .fileURL:
            return item.fileURLString
        case .image:
            return nil
        }
    }

    private func substitutePlaceholders(in template: String, text: String) -> String {
        let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return template
            .replacingOccurrences(of: "%s", with: text)
            .replacingOccurrences(of: "%u", with: encoded)
    }

    #if os(macOS)
    private func runShellCommand(_ template: String, input: String, outputToClipboard: Bool) async -> ActionExecutionResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let escaped = "'" + input.replacingOccurrences(of: "'", with: "'\\''") + "'"
                let script = template
                    .replacingOccurrences(of: "\"%s\"", with: escaped)
                    .replacingOccurrences(of: "%s", with: escaped)

                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", script]

                var env = ProcessInfo.processInfo.environment
                env["KLIPPY_TEXT"] = input
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                do {
                    try process.run()
                    process.waitUntilExit()

                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let outText = String(data: outData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""
                    let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .newlines) ?? ""

                    if process.terminationStatus == 0 {
                        continuation.resume(returning: .shellOutput(outText, exitCode: 0, copyToClipboard: outputToClipboard))
                    } else {
                        let message = errText.isEmpty ? "Command exited with code \(process.terminationStatus)" : errText
                        continuation.resume(returning: .failed(message))
                    }
                } catch {
                    continuation.resume(returning: .failed(error.localizedDescription))
                }
            }
        }
    }
    #endif
}
