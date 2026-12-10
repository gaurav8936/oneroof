import SwiftUI

/// First run: pair with the Mac. The easy way is the QR code from `roof-phone pair` (bridge/pair.sh on older helpers) (the Camera app opens it here);
/// otherwise paste the pairing link or type the address and token.
struct PairView: View {
    static let installCommand = "curl -fsSL https://gaurav8936.github.io/oneroof/helper/install.sh | bash"
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// From Settings: pair another Mac (LAB-2667); the first one stays.
    var adding = false
    @State private var link = ""
    @State private var host = ""
    @State private var token = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        RoofMark(height: 44)
                        Text("One Roof").font(.largeTitle.bold())
                        Text("See and answer the sessions running on your Mac.").foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
                Section {   // LAB-2744: for anyone, not just a Mac that already has the helper
                    Label {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("On the Mac, install the helper in Terminal:")
                            Text(Self.installCommand).font(.caption.monospaced()).textSelection(.enabled)
                            ShareLink(item: Self.installCommand) { Text("Send it to your Mac").font(.caption) }
                        }
                    } icon: { Image(systemName: "1.circle") }
                    Label("Then run roof-phone pair. It shows a QR code.", systemImage: "2.circle")
                    Label("Point this \(thisDevice)'s Camera at it and tap the link.", systemImage: "3.circle")
                } header: { Text("Pair with your Mac") } footer: {
                    Text("Already use the One Roof Mac app? Its sessions show here too. Help: gaurav8936.github.io/oneroof/iphone")
                }
                Section("Or paste the pairing link") {
                    TextField("oneroof://pair?…", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Pair") {
                        if let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), model.pair(url) {
                            if adding && model.pairingWith == nil { dismiss() }   // a v2 link closes when the Mac says yes
                            return
                        }
                        message = "That isn't a One Roof pairing link."
                    }.disabled(link.isEmpty)
                }
                Section("Or type it in") {
                    TextField("Mac address, e.g. MacBook-Pro.local:3972", text: $host)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("Token", text: $token)
                    Button("Connect") {
                        let h = host.trimmingCharacters(in: .whitespaces)
                        let p = Pairing(hosts: [h.contains(":") ? h : h + ":3972"], token: token.trimmingCharacters(in: .whitespaces),
                                        name: adding ? h.components(separatedBy: ":").first ?? h : "Mac")
                        if adding { model.pairings.append(p); dismiss() } else { model.pairing = p }
                    }.disabled(host.isEmpty || token.isEmpty)
                }
                if !adding {   // LAB-2745: a look around before installing anything on the Mac (and for App Review)
                    Section {
                        Button("Try the demo") { model.pairing = DemoMac.pairing }
                    } footer: {
                        Text("A made-up Mac with three sessions, on this \(thisDevice) only. No Mac or network needed.")
                    }
                }
                if let mac = model.pairingWith {   // LAB-2776: sending this iPhone's key to the Mac
                    Section { Label { Text("Pairing with \(mac)…") } icon: { ProgressView() } }
                }
                if let message = message ?? model.pairMessage {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: model.pairingWith) { _, now in
                if adding, now == nil, model.pairMessage == nil { dismiss() }
            }
        }
    }
}
