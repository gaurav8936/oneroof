import SwiftUI

/// First run: pair with the Mac. The easy way is the QR code from `bridge/pair.sh` (the Camera app opens it here);
/// otherwise paste the pairing link or type the address and token.
struct PairView: View {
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
                Section("Pair with your Mac") {
                    Label("On the Mac, run the pairing script. It shows a QR code.", systemImage: "1.circle")
                    Label("Point this iPhone's Camera at it and tap the link.", systemImage: "2.circle")
                }
                Section("Or paste the pairing link") {
                    TextField("oneroof://pair?…", text: $link, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Pair") {
                        if let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), model.pair(url) { if adding { dismiss() }; return }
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
                if let message {
                    Section { Text(message).foregroundStyle(.red) }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
