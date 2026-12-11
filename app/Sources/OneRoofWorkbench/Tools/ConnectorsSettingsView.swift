import SwiftUI
import OneRoofCore

// 2.2.0 · LAB-2988 · Settings › Connectors: the connections this Mac has (connections.yaml), each with its account,
// scopes, secret reference, health and where it may be used; add one from the starter set, authorise it (a pasted token
// goes straight to the Keychain), test it, remove it. The hosted model connections and the agents' accounts are listed
// read-only, where they already live. A connection that cannot be tested here says "not connected", never green.

@MainActor
public final class ConnectorsSettingsModel: ObservableObject {
    @Published public private(set) var registry: ConnectionRegistry
    @Published public private(set) var folded: [Connection] = []
    @Published public private(set) var testing: Set<String> = []
    @Published public var editing: String?
    @Published public var note: String?
    public let canSave: Bool

    public init(file: String = ConnectionRegistry.defaultFile, hosted: [HostedConnection] = [], accounts: [AgentAccount] = [], canSave: Bool = true) {
        registry = ConnectionRegistry.load(file: file)
        folded = ConnectionRegistry(file: file).withFolded(hosted: hosted, accounts: accounts).connections
        self.canSave = canSave
    }

    func save() {
        guard canSave else { return }
        do { try registry.save() } catch { note = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func test(_ id: String) {
        guard let c = registry.connection(id) else { return }
        testing.insert(id)
        Task.detached {
            let h = ConnectorActions.test(c)
            await MainActor.run {
                self.testing.remove(id)
                guard var x = self.registry.connection(id) else { return }
                x.health = h
                if let a = h.account, x.account == nil || x.account?.isEmpty == true { x.account = a }
                self.registry.upsert(x)
                self.save()
            }
        }
    }

    public func testAll() { for c in registry.connections where c.source == .registry { test(c.id) } }

    public func add(_ s: ConnectorService) {
        var id = s.rawValue, n = 2
        while registry.connection(id) != nil { id = "\(s.rawValue)-\(n)"; n += 1 }
        registry.upsert(Connection(id: id, service: s))
        editing = id
        save()
    }

    public func remove(_ id: String) { registry.remove(id); save() }

    public func update(_ id: String, endpoint: String? = nil, account: String? = nil, scopes: String? = nil, allowed: String? = nil, secret: String? = nil) {
        guard var c = registry.connection(id) else { return }
        if let e = endpoint { c.endpoint = e.isEmpty ? nil : e }
        if let a = account { c.account = a.isEmpty ? nil : a }
        if let s = scopes { c.scopes = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        if let a = allowed { let l = a.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }; c.allowed = l.isEmpty ? ["*"] : l }
        if let s = secret {
            if let p = ConnectionSecret.problem(s) { note = "\(id): \(p)"; return }
            c.secret = s
        }
        c.health = .untested
        registry.upsert(c)
        save()
    }

    /// The person pasted a token: it goes to the Keychain under the connection's `keychain:` item, never to a file.
    public func authorise(_ id: String, token: String) {
        guard var c = registry.connection(id) else { return }
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if !c.secret.hasPrefix("keychain:") { c.secret = "keychain:\(id)" }
        let item = String(c.secret.dropFirst("keychain:".count))
        if ConnectorKeychain.disabled { note = "The Keychain is off in this test run: nothing was saved."; return }
        note = ConnectorKeychain.save(item, value: t) ? "Saved to the Keychain as \(item) (service \(ConnectorKeychain.service))." : "The Keychain refused to save the token."
        registry.upsert(c)
        save()
        test(id)
    }
}

public struct ConnectorsSettingsView: View {
    @ObservedObject var model: ConnectorsSettingsModel
    let theme: ThemeName

    public init(model: ConnectorsSettingsModel, theme: ThemeName = .daylight) { self.model = model; self.theme = theme }

    public var body: some View {
        let t = theme.tokens
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("The connection lives here (account, scopes, a secret by reference, health, where it may be used). What agents can do with it are tools (Tools › Connectors); a hosted environment names it in Ship › Connectors.")
                        .wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(ConnectorService.allCases, id: \.self) { s in Button(s.title) { model.add(s) } }
                    } label: { Text("Add a connection").wbFont(12.5, .semibold) }
                        .menuStyle(.borderlessButton).fixedSize()
                        .accessibilityIdentifier("connectors.add")
                    SmallButton(title: "Test all", primary: true) { model.testAll() }.accessibilityIdentifier("connectors.testAll")
                }
                if let n = model.note { Text(n).wbFont(12.5).foregroundStyle(t.mockInk.color) }
                ForEach(model.registry.connections) { c in ConnectionCard(model: model, connection: c) }
                if !model.folded.isEmpty {
                    Text("ALSO CONNECTED, MANAGED ELSEWHERE").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 6)
                    ForEach(model.folded) { c in
                        HStack(spacing: 8) {
                            Text(c.title).wbFont(12.5).foregroundStyle(t.text.color)
                            Text(c.account ?? "").wbFont(11.5, mono: true).foregroundStyle(t.text2.color).lineLimit(1)
                            Spacer()
                            Text(c.source.rawValue).wbFont(11.5).foregroundStyle(t.text2.color)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
                Text("Kept in \((model.registry.file as NSString).abbreviatingWithTildeInPath). Secrets are references only: keychain:, gh-cli:, oneroof-linear:, vault:.")
                    .wbFont(11.5).foregroundStyle(t.text2.color)
            }
            .padding(18)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }
}

struct ConnectionCard: View {
    @ObservedObject var model: ConnectorsSettingsModel
    let connection: Connection
    @Environment(\.wbTheme) private var t
    @State private var token = ""

    var body: some View {
        let c = connection
        let h = c.health
        let open = model.editing == c.id
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(c.title).wbFont(14.5, .semibold).foregroundStyle(t.text.color)
                Text(c.id).wbFont(11, mono: true).foregroundStyle(t.text2.color)
                Spacer()
                TrialsPill(text: model.testing.contains(c.id) ? "testing…" : h.word,
                           kind: h.status == .ok ? .pass : h.status == .failing ? .fail : h.status == .notConnected ? .amber : .neutral)
                    .accessibilityIdentifier("connectors.health.\(c.id)")
                SmallButton(title: "Test") { model.test(c.id) }.accessibilityIdentifier("connectors.test.\(c.id)")
                SmallButton(title: open ? "Done" : "Edit") { model.editing = open ? nil : c.id }
            }
            Text(h.detail + (h.ms.map { String(format: " · %.0f ms", $0) } ?? "")).wbFont(12).foregroundStyle(t.text2.color).lineLimit(2)
            HStack(spacing: 16) {
                field("Account", c.account ?? h.account ?? "—")
                field("Scopes", (h.scopes ?? c.scopes).joined(separator: ", "))
                field("Secret", c.secret)
                field("May be used in", c.allowed.joined(separator: ", "))
            }
            Text("\(ConnectorActions.actions(for: c.service).count) action\(ConnectorActions.actions(for: c.service).count == 1 ? "" : "s") in Tools: " + ConnectorActions.actions(for: c.service).map(\.name).joined(separator: " · "))
                .wbFont(11.5).foregroundStyle(t.text2.color)
            if open { editor(c) }
        }
        .padding(14)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(c.title), \(h.word)")
    }

    private func field(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(k.uppercased()).wbFont(9.5, .bold).foregroundStyle(t.text2.color)
            Text(v.isEmpty ? "—" : v).wbFont(11.5, mono: true).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private func editor(_ c: Connection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("AUTHORISE").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            Text(c.service.authorise).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if c.service == .slack || c.service == .postgres || c.service == .http || c.secret.hasPrefix("keychain:") {
                HStack {
                    SecureField("Paste the token (goes to the Keychain)", text: $token).textFieldStyle(.roundedBorder)
                    SmallButton(title: "Save to Keychain", primary: true) { model.authorise(c.id, token: token); token = "" }
                }
            }
            row("Endpoint", c.endpoint ?? "", c.service == .sqlite ? "/path/to/file.sqlite" : c.service == .postgres ? "postgresql://user@host/db" : "https://…") { model.update(c.id, endpoint: $0) }
            row("Account", c.account ?? "", "the account it signs in as") { model.update(c.id, account: $0) }
            row("Scopes", c.scopes.joined(separator: ", "), "comma separated") { model.update(c.id, scopes: $0) }
            row("Secret reference", c.secret, "keychain:<item> · gh-cli: · oneroof-linear: · none") { model.update(c.id, secret: $0) }
            row("May be used in", c.allowed.joined(separator: ", "), "* or project folder names, comma separated") { model.update(c.id, allowed: $0) }
            HStack {
                Spacer()
                SmallButton(title: "Remove", destructive: true) { model.remove(c.id) }
            }
        }
        .padding(.top, 4)
    }

    private func row(_ k: String, _ v: String, _ placeholder: String, commit: @escaping (String) -> Void) -> some View {
        HStack {
            Text(k).wbFont(12).foregroundStyle(t.text2.color).frame(width: 130, alignment: .leading)
            FieldBox(text: v, placeholder: placeholder, mono: true, commit: commit)
        }
    }
}
