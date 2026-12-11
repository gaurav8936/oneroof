import Foundation

// LAB-3071 · 2.2.1 · The example desks One Roof ships (owner decision 11 Dec 2026: the "four desks" are all in the app).
// Two of the four start from the Acme 2015 reference (Documents → record, Rule change → action: Resources/references);
// the other two are example projects of their own, copied by app/scripts/bundle.sh into Resources/examples/<id> and
// required there by tools/package-app.sh. Each opens read-only under DESIGNING; "Copy to a new project…" makes it yours.

/// One example desk that ships as its own project folder.
public struct ExampleDesk: Equatable, Sendable, Identifiable {
    /// The folder name under `examples/` (in the checkout and in the app's Resources).
    public let id: String
    /// What the DESIGNING menu calls it.
    public let name: String
    /// One line on what it does.
    public let summary: String
}

public enum BundledExamples {
    /// The example desks with a folder of their own, in the order the four-desks guide takes them (desks 3 and 4).
    public static let desks: [ExampleDesk] = [
        ExampleDesk(id: "vendor-renewals", name: "Vendor renewals",
                    summary: "A contract up for renewal becomes renew, renegotiate or terminate, approved by procurement and written to the contract register."),
        ExampleDesk(id: "proposal-desk", name: "Proposal desk",
                    summary: "A sales request and a playbook become a reviewed HTML proposal."),
    ]

    public static func desk(_ id: String) -> ExampleDesk? { desks.first { $0.id == id } }

    /// The desk's folder: `Resources/examples/<id>` in the app, else `examples/<id>` in a debug build's checkout.
    /// nil when neither holds a `system.yaml`.
    public static func path(_ id: String, resources: String? = Bundle.main.resourcePath) -> String? {
        guard let p = AppResources.path(bundled: "examples/\(id)/system.yaml", checkout: "examples/\(id)/system.yaml", resources: resources) else {
            return nil
        }
        return (p as NSString).deletingLastPathComponent
    }

    /// Every desk this build has, with its folder.
    public static func available(resources: String? = Bundle.main.resourcePath) -> [(desk: ExampleDesk, path: String)] {
        desks.compactMap { d in path(d.id, resources: resources).map { (d, $0) } }
    }
}
