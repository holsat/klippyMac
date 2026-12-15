import Foundation

/// Built-in cross-platform text transformations inspired by Klipper actions.
public enum TextTransform: String, Codable, Sendable, CaseIterable, Identifiable {
    case trimWhitespace = "Trim Whitespace"
    case uppercase = "UPPERCASE"
    case lowercase = "lowercase"
    case titleCase = "Title Case"
    case prettyJSON = "Pretty-Print JSON"
    case minifyJSON = "Minify JSON"
    case urlEncode = "URL Encode"
    case urlDecode = "URL Decode"
    case base64Encode = "Base64 Encode"
    case base64Decode = "Base64 Decode"
    case sortLines = "Sort Lines"
    case deduplicateLines = "Deduplicate Lines"
    case extractURLs = "Extract URLs"

    public var id: String { rawValue }
}

/// What kind of action a command performs when triggered.
public enum ClipActionKind: String, Codable, Sendable, CaseIterable {
    case openURL
    case shellCommand
    case transform
    case copyTemplate
}

/// A single executable command inside a `ClipActionRule`.
public struct ClipActionCommand: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var kind: ClipActionKind
    /// For `.openURL` or `.copyTemplate`: template with `%s` (raw) or `%u` (URL-encoded).
    /// For `.shellCommand`: shell script/command with `%s` placeholder.
    public var commandTemplate: String
    /// For `.transform`: which built-in transform to run.
    public var transform: TextTransform?
    /// Whether the output of a shell command or transform should replace/copy to clipboard.
    public var outputToClipboard: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        kind: ClipActionKind,
        commandTemplate: String = "%s",
        transform: TextTransform? = nil,
        outputToClipboard: Bool = true
    ) {
        self.id = id
        self.title = title
        self.kind = kind
        self.commandTemplate = commandTemplate
        self.transform = transform
        self.outputToClipboard = outputToClipboard
    }
}

/// A Klipper-style regex-triggered action rule.
public struct ClipActionRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var pattern: String
    public var isCaseSensitive: Bool
    public var isEnabled: Bool
    /// When true, Klippy can automatically offer/popup actions when matching text is copied.
    public var autoTrigger: Bool
    public var commands: [ClipActionCommand]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        pattern: String,
        isCaseSensitive: Bool = false,
        isEnabled: Bool = true,
        autoTrigger: Bool = false,
        commands: [ClipActionCommand],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.isCaseSensitive = isCaseSensitive
        self.isEnabled = isEnabled
        self.autoTrigger = autoTrigger
        self.commands = commands
        self.updatedAt = updatedAt
    }

    public static let defaultRules: [ClipActionRule] = [
        ClipActionRule(
            name: "Web URLs",
            pattern: #"^https?://[^\s/$.?#].[^\s]*$"#,
            isEnabled: true,
            autoTrigger: true,
            commands: [
                ClipActionCommand(
                    title: "Open in Browser",
                    kind: .openURL,
                    commandTemplate: "%s",
                    outputToClipboard: false
                ),
                ClipActionCommand(
                    title: "URL Decode",
                    kind: .transform,
                    transform: .urlDecode,
                    outputToClipboard: true
                )
            ]
        ),
        ClipActionRule(
            name: "Email Address",
            pattern: #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#,
            isEnabled: true,
            autoTrigger: false,
            commands: [
                ClipActionCommand(
                    title: "Compose Email",
                    kind: .openURL,
                    commandTemplate: "mailto:%s",
                    outputToClipboard: false
                )
            ]
        ),
        ClipActionRule(
            name: "JSON Payload",
            pattern: #"^\s*[\{\[].*[\}\]]\s*$"#,
            isEnabled: true,
            autoTrigger: false,
            commands: [
                ClipActionCommand(
                    title: "Pretty-Print JSON",
                    kind: .transform,
                    transform: .prettyJSON,
                    outputToClipboard: true
                ),
                ClipActionCommand(
                    title: "Minify JSON",
                    kind: .transform,
                    transform: .minifyJSON,
                    outputToClipboard: true
                )
            ]
        ),
        ClipActionRule(
            name: "Unix File Path",
            pattern: #"^(/[^\0\n]+)+$"#,
            isEnabled: true,
            autoTrigger: false,
            commands: [
                ClipActionCommand(
                    title: "Reveal in Finder",
                    kind: .shellCommand,
                    commandTemplate: "open -R \"%s\"",
                    outputToClipboard: false
                ),
                ClipActionCommand(
                    title: "Copy as file:// URL",
                    kind: .copyTemplate,
                    commandTemplate: "file://%s",
                    outputToClipboard: true
                )
            ]
        )
    ]
}
