import AppKit
import KlippyCore
import SwiftUI
import UniformTypeIdentifiers

struct ClipEditorSheet: View {
    let item: ClipItem
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draftText: String

    init(item: ClipItem, onSave: @escaping (String) -> Void) {
        self.item = item
        self.onSave = onSave
        self._draftText = State(initialValue: item.textContent ?? item.fileURLString ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Edit Clipboard Entry", systemImage: "pencil.and.outline")
                    .font(.headline)
                Spacer()
                Text("\(draftText.count) chars")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $draftText)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 220)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save & Copy") {
                    onSave(draftText)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 460, height: 340)
    }
}

struct QRCodeSheet: View {
    let item: ClipItem
    @Environment(\.dismiss) private var dismiss

    private var payload: String {
        item.textContent ?? item.fileURLString ?? ""
    }

    var body: some View {
        VStack(spacing: 14) {
            Label("QR Code", systemImage: "qrcode")
                .font(.headline)

            if let cgImage = QRCodeGenerator.generateQRCode(from: payload, scale: 10) {
                Image(decorative: cgImage, scale: 1.0)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 220, height: 220)
                    .padding(12)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(radius: 2)
            } else {
                ContentUnavailableView(
                    "Cannot Generate QR Code",
                    systemImage: "qrcode",
                    description: Text("This clipboard item does not contain text or a URL.")
                )
                .frame(height: 220)
            }

            Text(item.previewText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)

            HStack {
                Button("Copy QR Image") {
                    if let png = QRCodeGenerator.generatePNGData(from: payload, scale: 10),
                       let nsImage = NSImage(data: png) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([nsImage])
                    }
                }
                .disabled(payload.isEmpty)

                Button("Save PNG…") {
                    savePNG()
                }
                .disabled(payload.isEmpty)

                Spacer()

                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 360)
    }

    private func savePNG() {
        guard let png = QRCodeGenerator.generatePNGData(from: payload, scale: 12) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "klippy-qr.png"
        if panel.runModal() == .OK, let url = panel.url {
            try? png.write(to: url)
        }
    }
}

struct ActionRunnerSheet: View {
    let item: ClipItem
    let rules: [ClipActionRule]
    let onCopyOutput: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var statusMessage: String?

    private let engine = ActionEngine()

    private var matchingRules: [ClipActionRule] {
        engine.matchingRules(for: item, rules: rules)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Klippy Actions", systemImage: "bolt.fill")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Text(item.previewText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            List {
                if !matchingRules.isEmpty {
                    ForEach(matchingRules) { rule in
                        Section("Matched Rule: \(rule.name)") {
                            ForEach(rule.commands) { command in
                                Button {
                                    runCommand(command)
                                } label: {
                                    Label(command.title, systemImage: icon(for: command.kind))
                                }
                            }
                        }
                    }
                }

                Section("Quick Text Transforms") {
                    ForEach(TextTransform.allCases) { transform in
                        Button {
                            let cmd = ClipActionCommand(
                                title: transform.rawValue,
                                kind: .transform,
                                transform: transform,
                                outputToClipboard: true
                            )
                            runCommand(cmd)
                        } label: {
                            Label(transform.rawValue, systemImage: "wand.and.stars")
                        }
                    }
                }
            }
            .listStyle(.inset)

            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(width: 420, height: 460)
    }

    private func runCommand(_ command: ClipActionCommand) {
        Task {
            let result = await engine.execute(command, on: item)
            await MainActor.run {
                switch result {
                case .transformedText(let output, let copy):
                    if copy {
                        onCopyOutput(output)
                        statusMessage = "Copied transformed result to clipboard."
                        dismiss()
                    } else {
                        statusMessage = output
                    }
                case .openURL(let url):
                    NSWorkspace.shared.open(url)
                    dismiss()
                case .shellOutput(let output, _, let copy):
                    if copy && !output.isEmpty {
                        onCopyOutput(output)
                        statusMessage = "Copied command output to clipboard."
                        dismiss()
                    } else {
                        statusMessage = output.isEmpty ? "Command completed." : output
                    }
                case .failed(let message):
                    statusMessage = message
                }
            }
        }
    }

    private func icon(for kind: ClipActionKind) -> String {
        switch kind {
        case .openURL: return "safari"
        case .shellCommand: return "terminal"
        case .transform: return "wand.and.stars"
        case .copyTemplate: return "doc.on.doc"
        }
    }
}
