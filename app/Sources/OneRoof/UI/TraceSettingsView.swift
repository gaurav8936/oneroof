import SwiftUI
import OneRoofCore

/// LAB-2998 / LAB-2997 / LAB-2993 · Trace › Settings: what is kept and for how long, what is redacted, when an alert
/// fires, and the optional export to a self-hosted Langfuse.
struct TraceSettingsPage: View {
    @Environment(\.theme) private var t
    @ObservedObject var tel = AppTelemetry.shared
    @State private var s = AppTelemetry.shared.settings
    @State private var custom = AppTelemetry.shared.settings.redaction.custom.joined(separator: "\n")
    @State private var secret = ""
    @State private var hasSecret = false
    @State private var confirmClear = false
    @State private var bytes = 0
    @State private var sample = "key sk-ant-api03-EXAMPLEEXAMPLEEXAMPLE and a.person@example.com"   // ae:allow-secret (fictitious sample)

    var body: some View {
        Form {
            if s.export.enabled, let st = tel.exportStatus {
                Section("Export to Langfuse") {
                    Text(st).font(.system(size: 12, design: .monospaced)).foregroundStyle(st.hasPrefix("Sent") ? t.text.color : t.needsText.color).textSelection(.enabled)
                    Text("To \(s.export.tracesURL?.absoluteString ?? s.export.baseURL) · settings below").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Kept on this Mac") {
                Text("Spans and metrics are written to \(Tracer.shared.store.dir.replacingOccurrences(of: NSHomeDirectory(), with: "~")) (\(ResourceFormat.bytes(UInt64(bytes))) now). Nothing leaves the Mac unless you turn on the export below.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                // ONR-101: kept forever by default; a limit is an explicit opt-in.
                Toggle("Keep spans forever", isOn: $s.keepForever)
                if !s.keepForever {
                    Stepper("Delete spans older than \(s.retentionDays) days", value: $s.retentionDays, in: 1...180)
                }
                Stepper("Read agent transcripts from the last \(s.transcriptDays) days", value: $s.transcriptDays, in: 1...30)
                Picker("Keep ordinary One Roof spans", selection: $s.sampleRate) {
                    Text("All").tag(1.0); Text("Half").tag(0.5); Text("One in ten").tag(0.1)
                }
                Text("Errors, agent turns and tool calls are always kept; sampling thins only the app's routine spans (place opens, launches).")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Clear all…", role: .destructive) { confirmClear = true }
                    Text("Deletes every span, metric and agent trace on this Mac (your settings stay).").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Redaction") {
                Toggle("API keys and tokens (OpenAI, GitHub, Slack and AWS keys, JWTs, Bearer, key=…)", isOn: $s.redaction.keys)
                Toggle("Email addresses", isOn: $s.redaction.emails)
                Toggle("Passwords in addresses (https://user:password@host)", isOn: $s.redaction.urlPasswords)   // ae:allow-secret (a label, not a credential)
                Toggle("Private keys (-----BEGIN … PRIVATE KEY-----)", isOn: $s.redaction.privateKeys)
                Stepper("Cut payloads at \(s.redaction.maxPayload) characters", value: $s.redaction.maxPayload, in: 200...20_000, step: 200)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your own patterns (regular expressions, one per line)").font(.caption)
                    TextEditor(text: $custom).font(.system(size: 12, design: .monospaced)).frame(height: 54)
                    let bad = Redactor.invalid(lines(custom))
                    if !bad.isEmpty { Text("Not a valid pattern: " + bad.joined(separator: ", ")).font(.caption).foregroundStyle(t.needsText.color) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Try it").font(.caption)
                    TextField("Text to try", text: $sample).font(.system(size: 12, design: .monospaced))
                    Text(Redactor(rules()).redact(sample).text).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Text("Redaction runs before a span is stored, so what is stored (and what any export sends) is already redacted. A change applies to new spans; agent traces are re-read with it after Clear all.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Alerts") {
                Toggle("Post an alert when a line is crossed (Settings › Notifications rules apply)", isOn: $s.alerts.enabled)
                numberRow("Agent cost today over ($, 0 = off)", value: $s.alerts.dailyCostUSD)
                Stepper("Errors in an hour: \(s.alerts.errorsPerHour == 0 ? "off" : "\(s.alerts.errorsPerHour)")", value: $s.alerts.errorsPerHour, in: 0...500, step: 5)
                numberRow("A tool call slower than (seconds, 0 = off)", value: $s.alerts.slowToolSeconds)
                numberRow("A seat's quota over (%, 0 = off)", value: $s.alerts.quotaPercent)
                Text("Checked once a minute. Each alert fires once per day (cost, quota), per hour (errors) or per call (slow tool).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Export to Langfuse (optional, off by default)") {
                Toggle("Send traces to my self-hosted Langfuse", isOn: $s.export.enabled)
                TextField("Langfuse address", text: $s.export.baseURL, prompt: Text("http://localhost:3000"))
                TextField("Public key", text: $s.export.publicKey, prompt: Text("pk-lf-…"))
                HStack {
                    SecureField("Secret key", text: $secret, prompt: Text(hasSecret ? "saved in the Keychain" : "sk-lf-…"))
                    Button("Save key") {
                        if AppTelemetry.saveSecret(secret, publicKey: s.export.publicKey) { hasSecret = !secret.isEmpty; secret = "" }
                    }.disabled(s.export.publicKey.isEmpty)
                }
                Toggle("Also send payloads (redacted inputs and outputs)", isOn: $s.export.sendPayloads)
                Text("Spans go to <address>/api/public/otel/v1/traces over OTLP/HTTP with your public and secret key (Langfuse › Settings › API keys). Without payloads only names, times, tokens, cost and errors leave the Mac. The secret key stays in the Keychain.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button(tel.exporting ? "Sending…" : "Send now") { save(); tel.export() }.disabled(tel.exporting)
                    if let st = tel.exportStatus { Text(st).font(.caption).foregroundStyle(st.hasPrefix("Sent") ? t.text2.color : t.needsText.color).textSelection(.enabled) }
                    else if let p = OTLPTrace.problem(s.export, hasSecret: hasSecret), s.export.enabled { Text(p).font(.caption).foregroundStyle(t.needsText.color) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
        .onChange(of: s) { _, _ in save() }
        .onChange(of: custom) { _, _ in save() }
        .confirmationDialog("Clear every span, metric and agent trace on this Mac?", isPresented: $confirmClear) {
            Button("Clear all", role: .destructive) { tel.clearAll(); bytes = Tracer.shared.store.bytesOnDisk() }
        } message: { Text("This cannot be undone. Your agents' own transcripts are not touched.") }
    }

    private func lines(_ s: String) -> [String] { s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private func rules() -> RedactionRules { var r = s.redaction; r.custom = lines(custom).filter { Redactor.invalid([$0]).isEmpty }; return r }

    private func load() {
        s = tel.settings
        custom = s.redaction.custom.joined(separator: "\n")
        hasSecret = AppTelemetry.secretKey(publicKey: s.export.publicKey) != nil
        DispatchQueue.global(qos: .utility).async { let b = Tracer.shared.store.bytesOnDisk(); DispatchQueue.main.async { bytes = b } }
    }

    private func save() {
        var n = s
        n.redaction = rules()
        if n != tel.settings { tel.update(n) }
    }

    private func numberRow(_ label: String, value: Binding<Double>) -> some View {
        LabeledContent(label) {
            TextField("", value: value, format: .number).frame(width: 80).multilineTextAlignment(.trailing)
        }
    }
}
