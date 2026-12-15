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
        guard let connection = base.choosing(model: session.model) else {
            lastError = "Choose one of the connection's verified models for this hosted session."
            return
        }
        guard session.agentArgs.isEmpty, (session.permissionMode ?? .manual) == .manual,
              session.model == connection.model else {
            lastError = "Hosted sessions use the connection's exact model, Manual permissions and no extra CLI arguments."
            return
        }
        let shared = Workspace.expand(settings.sharedFolder) + "/docs"
        busy.insert(session.id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { () throws -> HostedPreparedLaunch in
                let plan = try HostedPreparation.plan(connection: connection, runtime: runtime,
                    agent: session.agent, repo: session.repoPath, sharedDocs: shared)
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
                case .failure(let error): self.lastError = String(describing: error)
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
    /// At launch and every 10 minutes: adopt the keys saved in Evals › Setup as hosted connections (by reference, the
    /// same key file), and the hosted runtime from its default place when none is saved. Writes settings only on change.
    func adoptHostedKeys() {
        guard !SelfTest.isActive else { return }
        let evalsDir = ProcessInfo.processInfo.environment["ONEROOF_EVALS_DIR"]
            ?? NSHomeDirectory() + "/Library/Application Support/One Roof/evals"
        let keys = HostedKeyAdoption.evalsKeyFiles(FileManager.default.contents(atPath: evalsDir + "/providers.json"))
        let conns = HostedKeyAdoption.adopt(saved: settings.hostedConnections, evalsKeyFiles: keys)
        if conns != settings.hostedConnections {
            NSLog("One Roof: adopted \(conns.count - settings.hostedConnections.count) Evals provider key(s) as hosted connections (ONR-58)")
            settings.hostedConnections = conns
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
