import SwiftUI

// LAB-2776 / 2777 / 2778 · Settings › Mac: how this iPhone is paired, the Mac's paired iPhones (revoke one, or this
// one) and the Mac's audit log of phone actions. Helper 0.8.0+; nothing here for the demo Mac or an older helper.

struct SecurityRows: View {
    @Environment(AppModel.self) private var model
    let pairing: Pairing
    let hello: Hello?

    private var client: BridgeClient? { model.allClients.first { $0.pairing.name == pairing.name } }

    var body: some View {
        if !pairing.isDemo {
            if pairing.usesKeys {
                LabeledContent("Security", value: "Own key · sealed")
            } else if hello?.offersKeys == true {
                Text("Paired with the Mac's shared token. For this \(thisDevice)'s own key and sealed traffic: on the Mac run roof-phone pair, then scan the new code.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let client, pairing.usesKeys || hello?.auth != nil {
                NavigationLink("Paired iPhones") { DevicesView(client: client, mac: pairing.name) }
                NavigationLink("Activity on this Mac") { AuditView(client: client, mac: pairing.name) }
            }
        }
    }
}

struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let client: BridgeClient
    let mac: String
    @State private var devices: [PairedDevice] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var confirm: PairedDevice?

    var body: some View {
        List {
            Section {
                ForEach(devices) { d in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(d.isThisPhone ? "This \(thisDevice)" : d.name).font(.body.weight(.medium))
                            if d.isThisPhone { Text(d.name).font(.caption).foregroundStyle(.secondary) }
                            Text(detail(d)).font(.caption).foregroundStyle(.secondary)
                            Text(d.id).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("Revoke", role: .destructive) { confirm = d }.buttonStyle(.borderless)
                    }
                }
                if loaded, devices.isEmpty, error == nil { Text("No iPhones paired with their own key yet.").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            } footer: {
                Text("Revoking an iPhone ends its sessions and live views on \(mac) at once; it can pair again only with a new code from roof-phone pair. On the Mac: roof-phone devices, roof-phone revoke <id>.")
            }
        }
        .navigationTitle("Paired iPhones")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog(confirm.map { $0.isThisPhone ? "Remove this \(thisDevice) from \(mac)?" : "Revoke \($0.name)?" } ?? "",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), titleVisibility: .visible) {
            Button("Revoke", role: .destructive) { if let d = confirm { Task { await revoke(d) } } }
        } message: {
            Text(confirm?.isThisPhone == true ? "This \(thisDevice) stops seeing \(mac)'s sessions until you pair again." : "It stops reaching \(mac) now.")
        }
    }

    private func detail(_ d: PairedDevice) -> String {
        var parts: [String] = []
        if let a = d.added { parts.append("added " + Date(timeIntervalSince1970: a).formatted(date: .abbreviated, time: .omitted)) }
        if let s = d.lastSeen { parts.append("seen " + Date(timeIntervalSince1970: s).formatted(.relative(presentation: .named))) }
        if let addr = d.lastAddr, !addr.isEmpty { parts.append(addr) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        do { devices = try await client.pairedDevices(); error = nil } catch { self.error = error.localizedDescription }
        loaded = true
    }

    private func revoke(_ d: PairedDevice) async {
        do {
            if try await client.revoke(d.id) {   // this iPhone: forget the Mac here too
                model.unpair(mac)
                dismiss()
                return
            }
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

struct AuditView: View {
    let client: BridgeClient
    let mac: String
    @State private var entries: [AuditEntry] = []
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                ForEach(entries) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Image(systemName: icon(e.action)).foregroundStyle(.secondary).frame(width: 18)
                            Text(e.action.capitalized).font(.subheadline.weight(.medium))
                            Spacer()
                            Text(e.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        if !e.summary.isEmpty { Text(e.summary).font(.caption.monospaced()).lineLimit(2) }
                        Text("\(e.name) · \(e.addr)\(e.session.isEmpty ? "" : " · \(e.session)")")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                if loaded, entries.isEmpty, error == nil { Text("No phone actions yet.").foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.orange).font(.caption) }
            } footer: {
                Text("Every phone action on \(mac): who, what, when and from which address. Typed text is cut to 80 characters; keys and codes are never logged. On the Mac: roof-phone audit.")
            }
        }
        .navigationTitle("Activity")
        .task { await load() }
        .refreshable { await load() }
    }

    private func icon(_ action: String) -> String {
        switch action {
        case "input", "answer": return "keyboard"
        case "attach", "detach": return "rectangle.on.rectangle"
        case "create": return "plus.circle"
        case "close": return "xmark.circle"
        case "interrupt": return "stop.circle"
        case "pair": return "iphone.and.arrow.forward"
        case "revoke": return "iphone.slash"
        case "preview": return "safari"
        case "image": return "photo"
        default: return "circle"
        }
    }

    private func load() async {
        do { entries = try await client.audit(limit: 200); error = nil } catch { self.error = error.localizedDescription }
        loaded = true
    }
}
