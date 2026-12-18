import Foundation
import OneRoofCore

extension AppModel {
    /// Installation and native version probes never block the window's main thread.
    func prepareHostedLaunch(_ session: Session, foundationsChecked: Bool) {
        guard !busy.contains(session.id) else { return }
        guard let runtime = settings.hostedRuntime,
              let id = session.hostedConnectionID,
              let base = settings.hostedConnections.first(where: { $0.id == id }) else {
            lastError = "Choose a hosted connection in Settings › Seats & accounts, then select it for this session."
            return
        }
        // LAB-1930: the session may pick any verified model of the connection's provider.
        guard HostedModel.notOffered[session.model ?? ""] == nil, let connection = base.choosing(model: session.model) else {
            lastError = HostedModel.unavailableReason(session.model)   // ONR-79 review R1 #2
            return
        }
        guard session.agentArgs.isEmpty, (session.permissionMode ?? .manual) == .manual,
              session.model == connection.model else {
            lastError = "Hosted sessions use the connection's exact model, Manual permissions and no extra CLI arguments."
            return
        }
        // ONR-82: a missing key says so in words (and where to add it), not as a launcher error.
        guard HostedRoutePicker.keyReadable(connection.keyFile) else {
            lastError = HostedAccess.keyMissing(connection.provider, keyFile: connection.keyFile).message.map { $0 + " (New session › Open-Weight › Add key)" }
            catalogFinished(session.id, error: lastError ?? "")
            return
        }
        let shared = Workspace.expand(settings.sharedFolder) + "/docs"
        // ONR-78 review R1 #1: every key file One Roof knows, so each credential folder stays off limits.
        let otherKeys = HostedKeyAdoption.knownKeyFiles(connections: settings.hostedConnections, evalsDirectory: Self.evalsDirectory)
        busy.insert(session.id)
        let unattended = settings.noWaitingTrustAndFences   // ONR-143
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> HostedPreparedLaunch in
                let plan = try HostedPreparation.plan(connection: connection, runtime: runtime,
                    agent: session.agent, repo: session.repoPath, sharedDocs: shared, otherKeyFiles: otherKeys,
                    unattended: unattended)
                return try HostedPreparation.apply(plan, baseMCP: runtime.baseConfigPath)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy.remove(session.id)
                guard var current = self.item(session.id)?.session,
                      current.agent == session.agent, current.repoPath == session.repoPath,
                      current.hostedConnectionID == connection.id, current.model == connection.model,
                      self.settings.hostedRuntime == runtime,
                      self.settings.hostedConnections.resolved(id: connection.id, model: current.model) == connection else { return }
                switch result {
                case .failure(let error):
                    self.catalogFinished(session.id, error: String(describing: error))
                    self.lastError = String(describing: error)
                case .success(let prepared):
                    current.hostedLaunch = prepared
                    self.save(current)
                    if let item = self.item(current.id) { self.launch(item, foundationsChecked: true) }
                }
            }
        }
    }
}

// MARK: ONR-58 · one key store: Evals keys and the installed runtime are New Session's too

extension AppModel {
    static var evalsDirectory: String { HostedKeyAdoption.evalsDirectory }

    /// At launch and every 10 minutes: adopt the keys saved in Evals › Setup as hosted connections (by reference, the
    /// same key file), and the hosted runtime from its default place when none is saved. Writes settings only on change.
    /// ONR-141: one background build of OpenCode's plugin package cache at a time.
    private static var depsSeeding = false

    func adoptHostedKeys() {
        guard !SelfTest.isActive else { return }
        // ONR-141: build OpenCode's plugin package cache in the background (once per OpenCode version), so a new
        // OpenCode session starts in about a second instead of installing it for a minute.
        if let r = settings.hostedRuntime, let oc = r.nativeExecutables["opencode"], !Self.depsSeeding {
            Self.depsSeeding = true
            let storage = (r.storageDirectory as NSString).expandingTildeInPath, binary = (oc as NSString).expandingTildeInPath
            DispatchQueue.global(qos: .utility).async {
                if let v = HostedDepsCache.version(of: binary), !HostedDepsCache.isReady(HostedDepsCache.cacheDirectory(storage: storage, version: v)) {
                    let ok = HostedDepsCache.seedIfNeeded(storage: storage, version: v, opencode: binary)
                    NSLog("One Roof: OpenCode %@ plugin package cache %@ (ONR-141)", v, ok ? "ready" : "could not be built; sessions install it themselves")
                }
                DispatchQueue.main.async { Self.depsSeeding = false }
            }
        }
        let keys = HostedKeyAdoption.evalsKeyFiles(FileManager.default.contents(atPath: Self.evalsDirectory + "/providers.json"))
        let conns = HostedKeyAdoption.adopt(saved: settings.hostedConnections, evalsKeyFiles: keys)
        if conns != settings.hostedConnections {
            NSLog("One Roof: adopted \(conns.count - settings.hostedConnections.count) Evals provider key(s) as hosted connections (ONR-58)")
            settings.hostedConnections = conns
        }
        // ONR-78: a runtime saved with a kit that has no launcher (the bundled deck before it carried ae/) moves to the
        // deck when the deck has it; without this no OpenCode/Goose session could start.
        if let r = settings.hostedRuntime,
           let fixed = HostedKeyAdoption.repaired(r, kit: AEFolder.deckRoot(settings.agenticEngineering.path)) {
            NSLog("One Roof: hosted runtime kit had no launcher; using \(fixed.kitDirectory) (ONR-78)")
            settings.hostedRuntime = fixed
        }
        if settings.hostedRuntime == nil {
            let kit = AEFolder.deckRoot(settings.agenticEngineering.path) ?? settings.agenticEngineering.path
            if let r = HostedKeyAdoption.defaultRuntime(appSupport: NSHomeDirectory() + "/Library/Application Support/One Roof",
                                                        kit: kit, isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }) {
                NSLog("One Roof: using the hosted runtime installed at \(r.pythonExecutable) (ONR-58)")
                settings.hostedRuntime = r
            }
        }
    }
}
