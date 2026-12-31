import Foundation
import Security
import RocketCore

/// One live line from the build computer, shown in the chat while a change is building.
struct WorkerEvent: Identifiable, Equatable {
    /// The tool a progress step came from.
    var tool: String?
    let id = UUID()
    var type: String
    var text: String
    var jobId: String
    var requestId: String?
    var actionHash: String?
    var commitSha: String?
    var costUsd: Double?
    var threadId: String?
    var replyId: String?
    /// How the run ended, when the computer checked it (RunEnding), and what's still open.
    var ending: String?
    var left: String?
    /// The API's token count for this chat after the reply (context meter).
    var contextTokens: Int?
    /// What that count is made of (chat, work, tools, rules), estimated by the build computer.
    var contextSplit: [String: Int]?
    /// A Plan Mode reply (it gets Build this plan when it holds one).
    var plan = false
    /// False when its checkpoint only holds what came with the chat (an attached photo).
    var appChanged = true
    /// The job's own result status (paused_cap, passed…).
    var status: String?
    var roadmapFinished = false
    /// The finished run's step list and how long it took (they go on the reply).
    var steps: [ChatStep]?
    var workedMs: Int?
    /// What the finished run worked on, in a few words.
    var title: String?
    /// Files the AI sent with the reply.
    var files: [ChatFile]?
    /// Messages sent while it worked that it never read (their ids).
    var unread: [String]?
    /// The parts of what was asked, and which are done.
    var parts: [RunPart]?

    /// How the run ended, for the Lock Screen and the notification.
    var end: RunEnd { RunEnd(failed: type == "failed", text: text, title: title, ending: ending.flatMap(RunEnding.init), left: left) }
}

extension KnownModels {
    private static let key = "knownModels"
    /// As they were when Rocket was last open.
    static let saved: KnownModels = LaunchOptions.demo ? KnownModels()
        : UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(KnownModels.self, from: $0) } ?? KnownModels()
    var all: [ProviderModel] { own + fly }
    func save() {
        guard !LaunchOptions.demo, let d = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(d, forKey: Self.key)
    }
}

/// What a running job shows in the chat.
@MainActor
@Observable
final class LiveRunState {
    var steps = LiveSteps()
    /// Its thinking, word by word, until the step ends.
    var thought = ""
    var progress: RunProgress?
    var now = RunNow()
    /// This computer says what it's doing while it does it. One that isn't updated yet only tells when a step is over.
    var tellsNow = false
}

/// The phone's side of the build computer (build step 2): creates, wakes and talks to it.
/// Keys never go to it directly: the phone stores them as locked E2B Secrets that E2B adds
/// to outgoing requests (rule 1).
@MainActor
@Observable
final class BuildComputer {
    enum Status: Equatable { case notSetUp, working(String), ready, failed(String) }

    static let templateID = "rocket-worker"
    var status: Status = .notSetUp
    /// The real reason behind the last failure, shown under "Details".
    var failureDetail: String?
    /// Questions a running job waits on.
    var events: [String: [WorkerEvent]] = [:]
    /// What each running job shows, by job. Each in an object of its own: a word of its thinking redraws one line, not the
    /// whole chat (it did several times a second, which made the phone slow on long chats).
    var runs: [String: LiveRunState] = [:]
    /// The owner's vault: what Rocket has, by name, and the open boxes. Values never come back to the phone.
    var vault = Vault()
    /// What was put in a box (or turned down) during the runs that are going.
    var secretAnswers: [SecretAnswer] = []
    /// The connection to Rocket's computer is down right now. Whatever runs there goes on.
    var offline = false
    /// Tool names each running job used (to tell a clone or a plain answer from a new app version).
    var jobTools: [String: [String]] = [:]
    /// What each running job is working on, in a few words, as the AI put it.
    var jobTitles: [String: String] = [:]
    /// Jobs that build by their nature (play a milestone, publish): they show "Building" from the start.
    var buildJobs: Set<String> = []
    /// True only while the run really changes the app (it has written a file or run a build step, or it is a build job).
    /// A question answered by looking, searching and reading never shows a building state.
    func isBuilding(_ slug: String) -> Bool {
        guard let job = runningJob[slug] else { return false }
        return buildJobs.contains(job) || RunOutcome.changesFiles(tools: jobTools[job] ?? [])
    }
    var runningJob: [String: String] = [:] {
        didSet {
            // Kept on the phone, so a run still shows (and its end arrives) after the app was closed or crashed.
            UserDefaults.standard.set(runningJob, forKey: "bc.runningJob")
            // The screenshot run shows a build without a Lock Screen card or a notification prompt.
            guard !LaunchOptions.demo else { return }
            StayAwake.shared.working = !runningJob.isEmpty
            for (slug, job) in runningJob where oldValue[slug] != job {
                live.start(job: job, slug: slug, project: projectName?(slug) ?? slug, since: jobStarted[job])
                Notifier.shared.askOnce()
            }
        }
    }
    @ObservationIgnored let live = LiveBuilds()
    /// Jobs whose end was already shown, so an end read back after a reconnect never shows twice.
    @ObservationIgnored private var endedJobs: Set<String> = []
    /// Set by the app so the Lock Screen card shows the project's name.
    @ObservationIgnored var projectName: ((String) -> String?)?
    /// OneProvider's models, and those of AI providers connected through Fly.io. The last lists are kept on the phone, so
    /// what a model reads, costs and where it's reached is known the moment Rocket opens, also before (or without) fresh ones.
    var models: [ProviderModel] = KnownModels.saved.all
    var known = KnownModels.saved { didSet { models = known.all; known.save() } }
    var oneProviderModels: [ProviderModel] { known.own }
    var flyModels: [ProviderModel] { known.fly }
    /// Why the model list couldn't load (shown in the model picker with Try again).
    var modelsProblem: String?
    /// Why the computer can't save to rocket-data on GitHub, or nil when it can.
    var storageProblem: StorageProblem?
    struct StorageProblem: Equatable {
        var message: String
        /// GitHub doesn't let the computer in; false when GitHub just couldn't be reached.
        var denied: Bool
    }
    /// Rocket's computer on Fly.io: what it is and which version of Rocket it runs (GET /status).
    var machine: MachineInfo?

    struct MachineInfo: Equatable {
        var cpus: Int?
        var memoryGB: Int?
        var diskFreeGB: Int?
        var diskTotalGB: Int?
        var os: String?
        var commit: String?

        init(_ st: [String: Any]) {
            let info = st["info"] as? [String: Any] ?? [:]
            cpus = info["cpus"] as? Int
            memoryGB = info["memoryGB"] as? Int
            let disk = info["disk"] as? [String: Any]
            diskFreeGB = disk?["freeGB"] as? Int
            diskTotalGB = disk?["totalGB"] as? Int
            os = info["os"] as? String
            commit = st["commit"] as? String
        }
    }

    /// Reads the computer's details for the Build computer page.
    func loadMachine() async {
        guard onSprite, isReady, let st = try? await call("GET", "/status") else { return }
        machine = MachineInfo(st)
    }

    /// Whose storage the computer works in, to open it again when the computer says it isn't open.
    @ObservationIgnored private weak var owner: AppModel?
    private var sandbox: E2BSandbox?
    private var socket: URLSessionWebSocketTask?
    private var heartbeat: Task<Void, Never>?

    var sandboxId: String? {
        get { UserDefaults.standard.string(forKey: "bc.sandbox") }
        set { UserDefaults.standard.set(newValue, forKey: "bc.sandbox") }
    }

    var isReady: Bool { status == .ready }

    /// Rocket's own computer on Fly.io (a Sprite), set up ahead of time and baked into the app: nothing to set up
    /// on the phone. It keeps every project, the AI's installs and its work between chats and updates.
    static var machineURL: URL? {
        let s = (Bundle.main.object(forInfoDictionaryKey: "RocketMachineURL") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return s.hasPrefix("https://") ? URL(string: s) : nil
    }
    var onSprite: Bool { Self.machineURL != nil }
    /// The same, for screens that don't hold a BuildComputer (Keys, onboarding).
    nonisolated static var machineURLSet: Bool {
        ((Bundle.main.object(forInfoDictionaryKey: "RocketMachineURL") as? String) ?? "").hasPrefix("https://")
    }

    // MARK: Set up

    /// Rule 50: the build computer never gets a token that can administer repositories.
    func blocker(for app: AppModel) -> String? {
        if app.demo { return nil }
        guard app.token != nil else { return "Sign in to GitHub first." }
        // The Fly.io computer holds its keys in Fly's vault: the phone only proves it's the owner.
        if onSprite { return nil }
        // Either sign-in can build: the build computer only ever gets git access for the owner's repos
        // (no GitHub API key there; see BuildComputerNetwork).
        if !Keychain.has(.oneproviderKey) { return "Add your OneProvider key in Settings." }
        if !Keychain.has(.e2bKeysProjectKey) { return "Add your E2B keys-project key in Settings." }
        return nil
    }

    /// Ready to use, setting it up first when needed (or waiting for a setup already under way).
    /// Failures stay on `status`, which the chat shows with a Try again button.
    func ensureReady(_ app: AppModel) async -> Bool {
        if app.demo { return false }
        // It was busy when this version of Rocket asked it to update: now it's free, so first the update.
        if isReady, updateWaiting, runningJob.isEmpty { await setUp(app) }
        if isReady { return true }
        if case .working = status {
            while case .working = status { try? await Task.sleep(for: .milliseconds(400)) }
            return isReady
        }
        await setUp(app)
        return isReady
    }

    func setUp(_ app: AppModel) async {
        if case .working = status { return }
        if app.demo { status = .failed("Demo mode: no build computer."); return }
        if let b = blocker(for: app) { status = .failed(b); return }
        // The computer is handed this sign-in, so it must be one that lasts.
        await app.keepSignInFresh()
        if let url = Self.machineURL { await setUpSprite(app, url: url); return }
        guard let e2bKey = Keychain.get(.e2bKeysProjectKey), let ai = Keychain.get(.oneproviderKey), let gh = app.token?.accessToken else { return }
        let e2b = E2BAPI(apiKey: e2bKey)
        do {
            failureDetail = nil
            status = .working("Locking your keys away…")
            try await e2b.putSecret(SecretName.oneprovider, value: ai)
            // The API key slot is no longer used on the build computer (git only); clear an old value.
            try? await e2b.putSecret(SecretName.githubBearer, value: "unused")
            try await e2b.putSecret(SecretName.githubBasic, value: Data("x-access-token:\(gh)".utf8).base64EncodedString())
            if let sbx = Keychain.get(.e2bSandboxesProjectKey) { try await e2b.putSecret(SecretName.e2bSandboxesKey, value: sbx) }

            status = .working("Getting the AI ready…")
            await loadModels(app)

            let secret = Self.workerSecret()
            var claimed = false
            // Rocket builds its own build computer on E2B with your key: nothing to set up on GitHub.
            let current = UserDefaults.standard.string(forKey: Self.builtKey) == Self.commit
            if !current, let old = sandboxId {
                // This version of Rocket needs a newer build computer; the old one is retired (your work lives on GitHub).
                try? await e2b.kill(old)
                sandboxId = nil
            }
            try await ensureTemplate(e2b, force: !current)
            if let old = sandboxId, let existing = try? await e2b.get(old), existing.sandboxID == old {
                status = .working("Waking up…")
                sandbox = try await e2b.connect(old)
                // Older versions blocked name lookups; give a woken computer today's internet rules.
                try? await e2b.updateNetwork(old, network)
                try await waitForHealth()
                claimed = try await claim(secret)
                if !claimed { try? await e2b.kill(old); sandboxId = nil }
            }
            if !claimed {
                status = .working("Starting up…")
                let s = try await e2b.createBuildComputer(
                    templateID: Self.templateID, network: network,
                    env: [:], metadata: ["app": "rocket", "kind": "build-computer"])
                sandbox = s
                sandboxId = s.sandboxID
                status = .working("Connecting…")
                try await waitForHealth()
                guard try await claim(secret) else { throw FriendlyError("Your build computer is locked to another phone.") }
            }
            try await openStorage(app)
            connectSocket(app)
            startHeartbeat(e2b)
            status = .ready
            await catchUp(app)
            Task { await app.nameOldApps() }
            buildHelpersInBackground()
            removeOldNameLeftoversOnce()
        } catch {
            let f = error as? FriendlyError
            let msg = f?.message ?? error.localizedDescription
            failureDetail = [msg, f?.detail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            status = .failed(msg)
        }
    }

    /// Opens rocket-data on the computer, wherever it is. The computer can still work from its own copy when GitHub
    /// won't let it in, but nothing it makes is saved there, so that's said once each time it starts.
    func openStorage(_ app: AppModel) async throws {
        owner = app
        let r = try await call("POST", "/data/open", app.storageForComputer)
        let before = storageProblem
        storageProblem = (r["problem"] as? String).map { StorageProblem(message: $0, denied: r["denied"] as? Bool == true) }
        guard let p = storageProblem, p != before, app.problem == nil else { return }
        app.problem = FriendlyError("Rocket's computer can't save to GitHub right now. It carries on with its own copy.", action: "OK", detail: p.message)
    }

    /// Connects to the Fly.io computer: wakes it, pairs (the computer checks the phone's GitHub sign-in with GitHub),
    /// brings it to this app's version, then opens the data repo and the live events.
    private func setUpSprite(_ app: AppModel, url: URL) async {
        guard let gh = app.token?.accessToken else { status = .failed("Sign in to GitHub first."); return }
        do {
            failureDetail = nil
            status = .working("Connecting to your computer…")
            await loadModels(app)
            try await waitForHealth()
            let r = try await pair(Self.workerSecret(), gh)
            guard r.ok else {
                throw FriendlyError(r.status == 401 ? "Your computer belongs to another GitHub account. Sign in with \(app.user?.login ?? "the owner's account")." : "Your computer didn't let Rocket connect. Try again.",
                                    detail: "POST /claim → HTTP \(r.status) \(r.text.prefix(200))")
            }
            // The computer runs exactly the code this app was built from; it updates itself when they differ.
            updateWaiting = false
            if Self.commit.count == 40, ComputerUpdate.due(Self.commit, failed: UserDefaults.standard.string(forKey: Self.updateFailedKey)),
               let st = try? await call("GET", "/status"), (st["commit"] as? String) != Self.commit {
                await updateSprite(app)
            }
            // A restart forgets nothing on the computer, but open each project again so it's surely current.
            app.openedProjects.removeAll()
            try await openStorage(app)
            await renewKeyOnce(gh)
            connectSocket(app)
            status = .ready
            await catchUp(app)
            // Runs still going on the computer (started before the app was closed), then connectors and providers.
            await syncRunning(app)
            await loadVault()
            Task { await loadMachine(); await app.loadFly(); await CrashReports.shared.send(self); await app.nameOldApps() }
        } catch {
            let f = error as? FriendlyError
            let msg = f?.message ?? error.localizedDescription
            failureDetail = [msg, f?.detail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            status = .failed(msg)
        }
    }

    /// Gives the computer this phone's key; it checks the GitHub sign-in with GitHub first.
    private func pair(_ secret: String, _ gh: String) async throws -> HTTPResponse {
        var req = try request("POST", "/claim")
        req.setValue(secret, forHTTPHeaderField: "x-rocket-secret")
        req.setValue(gh, forHTTPHeaderField: "x-github-token")
        return try await URLSessionTransport().send(req)
    }

    private static let keyRenewedKey = "bc.keyRenewed"
    /// The computer keeps only this key's fingerprint now. The first time it says so, the phone makes a new key, once.
    private func renewKeyOnce(_ gh: String) async {
        guard !UserDefaults.standard.bool(forKey: Self.keyRenewedKey),
              let st = try? await call("GET", "/status"), st["keyHidden"] as? Bool == true else { return }
        let old = Self.workerSecret(), new = Self.newSecret()
        do {
            guard try await pair(new, gh).ok else { return }
            try Keychain.save(new, for: .workerSecret)
            UserDefaults.standard.set(true, forKey: Self.keyRenewedKey)
        } catch {
            // No answer, or the phone couldn't keep it: back to the key both of them know.
            _ = try? await pair(old, gh)
        }
    }

    static let updateFailedKey = "bc.updateFailed"
    /// The computer still runs an older version because it was working when it was asked to update. It was only asked when
    /// Rocket opened, so it could stay on the old one all evening (27 Dec); now it's asked again as soon as it's free.
    private(set) var updateWaiting = false

    /// Asks for the update again right away, for example when the AI has fixed what stopped it.
    func updateAgain(_ app: AppModel) async {
        UserDefaults.standard.removeObject(forKey: Self.updateFailedKey)
        await setUp(app)
    }

    private func updateSprite(_ app: AppModel) async {
        let line = "Updating your computer to this version of Rocket (about a minute)…"
        status = .working(line)
        // Leaving Rocket now would let the computer sleep in the middle, so iOS is asked for a little more time.
        let time = BackgroundTime("Update")
        defer { time.end() }
        let out = await ComputerUpdate.run(
            to: Self.commit,
            ask: { try await self.call("POST", "/update", ["commit": Self.commit]) },
            status: {
                // A computer that's starting again can leave a request hanging: look again soon instead of waiting a minute.
                guard var req = try? self.request("GET", "/status") else { return nil }
                req.timeoutInterval = 10
                guard let r = try? await URLSessionTransport().send(req), r.ok,
                      let obj = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] else { return nil }
                return ComputerVersion(obj)
            },
            sleep: { try? await Task.sleep(for: .seconds($0)) },
            askedAgain: { self.status = .working("Updating your computer to this version of Rocket. That didn't finish, so Rocket is trying again…") })
        // The version before this one said it was updated a moment before it started again.
        if out == .updated { try? await Task.sleep(for: .seconds(2)); try? await waitForHealth() }
        updateWaiting = out == .notNow
        guard case .stillOlder(let why) = out else { return }
        UserDefaults.standard.set(ComputerUpdate.failed(Self.commit), forKey: Self.updateFailedKey)
        guard app.problem == nil else { return }
        app.problem = FriendlyError("Rocket's computer couldn't update. Rocket works, but with the older version there. The AI can look at what's wrong and fix it.",
                                    action: ComputerUpdate.repairAction, detail: why)
    }

    // MARK: Building Rocket's E2B templates from the phone

    static let builtKey = "bc.workerTemplateCommit"
    static let helpersKey = "bc.helperTemplatesCommit"

    /// The commit this app was built from (CI bakes it in); the build computer runs exactly this code.
    static var commit: String {
        let c = (Bundle.main.object(forInfoDictionaryKey: "RocketCommit") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return c.isEmpty || c.hasPrefix("$(") ? "main" : c
    }

    private func ensureTemplate(_ e2b: E2BAPI, force: Bool) async throws {
        if !force, (try? await e2b.templateExists(name: Self.templateID)) == true { return }
        let first = "Setting up your build computer (once per Rocket update, usually under a minute)…"
        status = .working(first)
        try await e2b.buildTemplate(name: Self.templateID, cpuCount: 1, memoryMB: 1024,
                                    template: E2BTemplates.worker(ref: Self.commit)) { [weak self] line in
            let short = line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90)
            await MainActor.run { self?.status = .working("\(first)\n\(short)") }
        }
        UserDefaults.standard.set(Self.commit, forKey: Self.builtKey)
    }

    /// Preview and inspector computers are built quietly after the build computer is up,
    /// in the E2B project that runs them (the sandboxes key when you added one).
    private func buildHelpersInBackground() {
        guard UserDefaults.standard.string(forKey: Self.helpersKey) != Self.commit,
              let key = Keychain.get(.e2bSandboxesProjectKey) ?? Keychain.get(.e2bKeysProjectKey) else { return }
        let ref = Self.commit
        Task.detached {
            let e2b = E2BAPI(apiKey: key)
            do {
                try await e2b.buildTemplate(name: E2BTemplates.previewName, cpuCount: 2, memoryMB: 4096, template: E2BTemplates.preview(ref: ref)) { _ in }
                try await e2b.buildTemplate(name: E2BTemplates.inspectorName, cpuCount: 1, memoryMB: 1024, template: E2BTemplates.inspector()) { _ in }
                await MainActor.run { UserDefaults.standard.set(ref, forKey: Self.helpersKey) }
            } catch {
                // Retried on the next start; previews say so themselves if they can't start.
            }
        }
    }

    /// Once per install, quietly: remove what the app's old-name version left in E2B (see OldName),
    /// in both E2B projects. Tried again on the next start until nothing is left.
    private func removeOldNameLeftoversOnce() {
        let doneKey = "bc.oldNameLeftoversRemoved"
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        let keys = Array(Set([Keychain.get(.e2bKeysProjectKey), Keychain.get(.e2bSandboxesProjectKey)].compactMap { $0 }))
        guard !keys.isEmpty else { return }
        Task.detached {
            var clean = true
            for k in keys {
                let ok = await E2BAPI(apiKey: k).removeOldNameLeftovers()
                if !ok { clean = false }
            }
            if clean { await MainActor.run { UserDefaults.standard.set(true, forKey: doneKey) } }
        }
    }

    /// Refresh the locked GitHub token after the phone renews it (rule 42).
    func updateGitHubSecret(_ token: String) async {
        guard !onSprite, let key = Keychain.get(.e2bKeysProjectKey), sandboxId != nil else { return }
        let e2b = E2BAPI(apiKey: key)
        try? await e2b.putSecret(SecretName.githubBasic, value: Data("x-access-token:\(token)".utf8).base64EncodedString())
    }

    func pause() async {
        // The Fly.io computer sleeps by itself when nothing uses it.
        if onSprite { socket?.cancel(); status = .notSetUp; return }
        guard let key = Keychain.get(.e2bKeysProjectKey), let id = sandboxId else { return }
        heartbeat?.cancel()
        socket?.cancel()
        try? await E2BAPI(apiKey: key).pause(id)
        status = .notSetUp
    }

    func loadModels(_ app: AppModel) async {
        guard let key = Keychain.get(.oneproviderKey) else { return }
        modelsProblem = nil
        let list: [ProviderModel]
        do { list = try await ModelCatalog(baseURL: "https://api.oneprovider.dev/v1", key: key).fetch() }
        catch let f as FriendlyError { modelsProblem = f.message; return }
        catch { modelsProblem = "OneProvider didn't answer just now."; return }
        guard !list.isEmpty else { modelsProblem = "OneProvider sent back no models."; return }
        do {
            var applied = list
            for i in applied.indices where app.settings.planOnlyModels.contains(applied[i].id) {
                applied[i].supportsTools = false
            }
            known.own = KnownModels.filled(applied, from: known.own)
            let builderGone = app.settings.builderModel.map { id in applied.first { $0.id == id }?.supportsTools == false } ?? false
            // One model does everything, the one the owner picked (no hidden helper model for small jobs).
            if app.settings.builderModel == nil || builderGone {
                let b = ModelPick.builder(from: applied)?.id
                await app.updateSettings("rocket: pick models") { s in s.builderModel = b }
            }
        }
    }

    private static func workerSecret() -> String {
        if let s = Keychain.get(.workerSecret) { return s }
        let s = newSecret()
        Keychain.set(s, for: .workerSecret)
        return s
    }

    private static func newSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    // MARK: Talking to it

    private var baseURL: URL? { Self.machineURL ?? sandbox?.url(port: 8080) }

    private func request(_ method: String, _ path: String, _ body: Any? = nil) throws -> URLRequest {
        guard let base = baseURL, let url = URL(string: base.absoluteString + path) else { throw FriendlyError("Your build computer isn't connected.") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 60
        if let t = sandbox?.trafficAccessToken { req.setValue(t, forHTTPHeaderField: "e2b-traffic-access-token") }
        req.setValue(Keychain.get(.workerSecret), forHTTPHeaderField: "x-rocket-secret")
        if var body {
            // Every request says which language the owner reads, so the AI never answers in another one.
            if var dict = body as? [String: Any], dict["ownerLanguage"] == nil {
                dict["ownerLanguage"] = Self.ownerLanguage
                body = dict
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // Big attachments: a minute per 10 MB on top.
            if let n = req.httpBody?.count, n > 2_000_000 { req.timeoutInterval = 60 + Double(n / 10_000_000 + 1) * 60 }
        }
        return req
    }

    /// "Searching the web for …" or "Reading example.com" for a web request in the chat's steps.
    static func webLine(_ raw: String?) -> String {
        guard let raw, let u = URLComponents(string: raw), let host = u.host else { return "Looking it up on the web" }
        if host.hasSuffix("duckduckgo.com"), let q = u.queryItems?.first(where: { $0.name == "q" })?.value, !q.isEmpty {
            return "Searching the web for “\(q.prefix(60))”"
        }
        return "Reading \(host.replacingOccurrences(of: "www.", with: ""))"
    }

    /// The iPhone's first language, named in English ("English", "Spanish"), for the AI's replies.
    static var ownerLanguage: String {
        let code = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    /// The worker asks for one preview host to be allowed out before it can reach the preview (rule 2).
    struct NeedsNetwork: Error { var host: String }

    var previewHosts: [String] {
        get { UserDefaults.standard.stringArray(forKey: "bc.previewHosts") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "bc.previewHosts") }
    }

    /// The integrations in use (no keys in here: those are E2B Secrets), kept so a fresh build computer starts with them.
    var integrations: IntegrationsFile {
        get { UserDefaults.standard.data(forKey: "bc.integrations").flatMap { try? JSONCoding.decoder.decode(IntegrationsFile.self, from: $0) } ?? IntegrationsFile() }
        set { UserDefaults.standard.set(try? JSONCoding.encoder.encode(newValue), forKey: "bc.integrations") }
    }

    /// Extra AI connections (names and addresses only); each key rides as an E2B Secret for its own host.
    var aiConnections: [AIConnection] {
        get { UserDefaults.standard.data(forKey: "bc.aiConnections").flatMap { try? JSONCoding.decoder.decode([AIConnection].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONCoding.encoder.encode(newValue), forKey: "bc.aiConnections") }
    }

    var network: BuildComputerNetwork {
        let i = integrations
        return BuildComputerNetwork(integrationHosts: i.liveOpenHosts, integrationSecrets: i.liveSecrets + aiConnections.compactMap(\.egress),
                                    previewHosts: previewHosts)
    }

    /// Re-sends the internet rules (after an AI connection is added or removed).
    func applyNetwork() async throws {
        guard !onSprite, let key = Keychain.get(.e2bKeysProjectKey), let id = sandboxId else { return }
        try await E2BAPI(apiKey: key).updateNetwork(id, network)
    }

    /// New integration hosts take effect on the running build computer straight away.
    func applyIntegrations(_ file: IntegrationsFile) async throws {
        integrations = file
        guard !onSprite, let key = Keychain.get(.e2bKeysProjectKey), let id = sandboxId else { return }
        try await E2BAPI(apiKey: key).updateNetwork(id, network)
    }

    /// Adds exactly this host (never a wildcard) and replaces the build computer's internet rules.
    func allowPreviewHost(_ host: String) async throws {
        if onSprite { return }
        let h = host.lowercased()
        // Only a preview computer's own address (port-sandbox.e2b.app), never a wildcard or another site.
        guard h.range(of: #"^[0-9]{2,5}-[a-z0-9]{6,64}\.e2b\.(app|dev)$"#, options: .regularExpression) != nil else { throw FriendlyError("That preview address doesn't look right.") }
        guard let key = Keychain.get(.e2bKeysProjectKey), let id = sandboxId else { throw FriendlyError("Your build computer isn't connected.") }
        if !previewHosts.contains(h) { previewHosts = Array((previewHosts + [h]).suffix(20)) }
        try await E2BAPI(apiKey: key).updateNetwork(id, network)
    }

    /// Downloads a file kept on Rocket's computer (a file sent in the chat, a Canvas file) to a temporary file named `name`.
    func download(_ path: String, name: String) async throws -> URL {
        if status != .ready { throw FriendlyError("Rocket's computer isn't connected yet. Try again in a moment.") }
        var req = try request("GET", path)
        req.timeoutInterval = 600
        let (tmp, resp) = try await URLSession.shared.download(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw FriendlyError(code == 404 ? "That file isn't on Rocket's computer any more." : "The download didn't work (\(code)). Try again.") }
        let dir = FileManager.default.temporaryDirectory.appending(path: "rocket-files/\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: name.replacingOccurrences(of: "/", with: "-"))
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }

    @discardableResult
    func call(_ method: String, _ path: String, _ body: Any? = nil) async throws -> [String: Any] {
        // Opening repos is safe to repeat, so a passing network blip gets two more tries. The Fly.io computer can
        // answer "not answering" (a web page, not Rocket) for a moment while it wakes: that never reached Rocket.
        let retries = (path == "/data/open" || path == "/projects/open") ? 2 : (onSprite ? 3 : 0)
        var attempt = 0
        var reopened = false
        while true {
            let r = try await URLSessionTransport().send(try request(method, path, body))
            let obj = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any] ?? [:]
            if r.status == 409, let host = obj["needsNetwork"] as? String { throw NeedsNetwork(host: host) }
            if r.ok { return obj }
            // The computer started again without its storage: open it, then ask once more.
            if r.status == 409, obj["needsStorage"] as? Bool == true, !reopened, let owner {
                reopened = true
                try await openStorage(owner)
                continue
            }
            let wakingUp = onSprite && [502, 503].contains(r.status) && obj.isEmpty
            if attempt < retries, wakingUp || ((path == "/data/open" || path == "/projects/open") && [500, 502, 503, 504].contains(r.status)) {
                attempt += 1
                try await Task.sleep(for: .seconds(Double(attempt) * 2))
                continue
            }
            let why = (obj["detail"] as? String).map { "\($0)\n" } ?? (obj.isEmpty ? "\(r.text.prefix(300))\n" : "")
            throw FriendlyError((obj["error"] as? String) ?? "Something went wrong. Try again.",
                                detail: "\(why)\(method) \(path) → HTTP \(r.status)")
        }
    }

    /// The template's worker starts before any phone exists; the phone hands it the connection
    /// secret once. Only the phone can reach the sandbox (E2B traffic token), so the first claim is ours.
    private func claim(_ secret: String) async throws -> Bool {
        var req = try request("POST", "/claim")
        req.setValue(secret, forHTTPHeaderField: "x-rocket-secret")
        let r = try await URLSessionTransport().send(req)
        return r.ok
    }

    private func waitForHealth() async throws {
        let ok = try await ComputerWake.wait(ask: {
            guard var req = try? self.request("GET", "/health") else { return false }
            req.timeoutInterval = ComputerWake.oneAsk
            return (try? await URLSessionTransport().send(req))?.ok == true
        }, sleep: { try await Task.sleep(for: .seconds($0)) }, slow: {
            if self.onSprite, case .working = self.status { self.status = .working(ComputerWake.waking) }
        })
        guard ok else { throw FriendlyError(onSprite ? ComputerWake.silent : "Your build computer started but isn't answering.") }
    }

    /// While busy, keep the sandbox alive: URL traffic alone doesn't extend E2B's timeout (rule 2).
    private func startHeartbeat(_ e2b: E2BAPI) {
        heartbeat?.cancel()
        if onSprite { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, let id = self.sandboxId, !self.runningJob.isEmpty else { continue }
                _ = try? await e2b.connect(id, timeout: 600)
            }
        }
    }

    private func connectSocket(_ app: AppModel) {
        guard var req = try? request("GET", "/events") else { return }
        req.url = URL(string: req.url!.absoluteString.replacingOccurrences(of: "https://", with: "wss://"))
        socket?.cancel(with: .goingAway, reason: nil)
        let task = URLSession.shared.webSocketTask(with: req)
        // A long run's end carries all its steps: more than the 1 MB a socket takes by default.
        task.maximumMessageSize = 64 * 1024 * 1024
        socket = task
        task.resume()
        receive(task, app)
        startPing(task, app)
    }

    @ObservationIgnored private var pinger: Task<Void, Never>?

    /// A connection can die without a word while the app is in the background (iOS suspends it), and then nothing new
    /// arrives while the job carries on (19 Dec: the chat sat still for 30 minutes while the AI kept working). A ping
    /// every 15 seconds finds that out; a missed pong reconnects and catches up.
    private func startPing(_ task: URLSessionWebSocketTask, _ app: AppModel) {
        pinger?.cancel()
        pinger = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, self.socket === task, self.status == .ready else { return }
                // Whichever comes first, the pong or 10 seconds, answers (never both, never neither).
                let alive = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
                    let once = Once()
                    task.sendPing { err in if once.take() { c.resume(returning: err == nil) } }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { if once.take() { c.resume(returning: false) } }
                }
                if !alive, self.socket === task { await self.refreshLive(app); return }
            }
        }
    }

    /// Back in the app (or the connection dropped): a fresh connection, and every running job's steps read back, so the
    /// chat shows everything that happened while it wasn't looking.
    func refreshLive(_ app: AppModel) async {
        guard status == .ready else { return }
        connectSocket(app)
        await syncRunning(app)
        await loadVault()
    }

    /// Everything the computer has in the vault, and the boxes that wait. Changes come in by themselves ("vault" below).
    func loadVault() async {
        guard !LaunchOptions.demo, onSprite, isReady, let r = try? await call("GET", "/vault"), let v = Vault(r) else { return }
        if v != vault { vault = v }
    }

    /// Still not reached: again after 5, 10, 20, 30… seconds, for as long as Rocket is open.
    private func tryAgain(_ app: AppModel) {
        guard offline, retrying == nil else { return }
        retrying = Task { [weak self] in
            var pause = 5.0
            while let self, self.offline, self.status == .ready, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pause))
                pause = min(30, pause * 2)
                guard self.offline, !Task.isCancelled else { break }
                self.connectSocket(app)
                await self.syncRunning(app)
                await self.loadVault()
            }
            self?.retrying = nil
        }
    }
    @ObservationIgnored private var retrying: Task<Void, Never>?

    private func receive(_ task: URLSessionWebSocketTask, _ app: AppModel) {
        task.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(.string(let s)):
                    if self.offline { self.offline = false }
                    self.handle(s, app)
                    self.receive(task, app)
                case .success:
                    self.receive(task, app)
                case .failure:
                    // Reconnect after a short wait; jobs keep running on the build computer. (A connection this phone
                    // already replaced is left alone.)
                    guard self.socket === task else { return }
                    try? await Task.sleep(for: .seconds(3))
                    if self.status == .ready, self.socket === task { await self.refreshLive(app) }
                }
            }
        }
    }

    /// When each job started working, for "Working for 36s".
    var jobStarted: [String: Date] = [:] {
        didSet { UserDefaults.standard.set(jobStarted.mapValues(\.timeIntervalSince1970), forKey: "bc.jobStarted") }
    }

    /// The runs that were going when the app last closed.
    func restoreRunning() {
        let jobs = UserDefaults.standard.dictionary(forKey: "bc.runningJob") as? [String: String] ?? [:]
        let started = (UserDefaults.standard.dictionary(forKey: "bc.jobStarted") as? [String: Double] ?? [:]).mapValues { Date(timeIntervalSince1970: $0) }
        jobStarted = started.filter { jobs.values.contains($0.key) }
        // Lock Screen cards of runs that aren't going any more would stay on "Building" for hours.
        live.endLeftovers(except: Set(jobs.keys))
        runningJob = jobs
    }

    /// The app was deleted: its run no longer shows, now or after a relaunch.
    func forgetRun(_ slug: String) {
        guard let job = runningJob[slug] else { return }
        runningJob[slug] = nil; jobStarted[job] = nil; events[slug] = nil; runs[job] = nil; jobTools[job] = nil; jobTitles[job] = nil; buildJobs.remove(job)
        live.finish(job: job, RunEnd(failed: true, text: "Stopped"))
    }

    /// Signed out or wiped: nothing about past runs stays on the phone.
    func forgetRunning() {
        runningJob = [:]; jobStarted = [:]; events = [:]; runs = [:]; jobTools = [:]; jobTitles = [:]; buildJobs = []
        vault = Vault(); secretAnswers = []
        live.endLeftovers(except: [])
    }

    /// What Rocket's computer is working on right now, so a run started before the app was closed shows again.
    func syncRunning(_ app: AppModel) async {
        guard isReady else { return }
        // Not reached: asked again. Before, one miss right after opening Rocket and a run that was going didn't show at all.
        guard let r = try? await call("GET", "/jobs") else { offline = true; tryAgain(app); return }
        offline = false
        for run in LiveRun.list(r["jobs"]) where runningJob[run.slug] == nil && !endedJobs.contains(run.id) {
            if let at = run.startedAt { jobStarted[run.id] = at }
            if let thread = run.threadId { app.jobThreads[run.id] = thread }
            if let title = run.title { jobTitles[run.id] = title }
            track(run.id, for: run.slug, building: run.building)
        }
        await catchUp(app)
        tryAgain(app)
    }

    /// Marks a job as this project's running one, unless it already ended (a quick job's end can arrive before its start reply).
    func track(_ job: String, for slug: String, building: Bool = false) {
        guard !endedJobs.contains(job) else { return }
        if building { buildJobs.insert(job) }
        if jobStarted[job] == nil { jobStarted[job] = Date() }
        if runs[job] == nil { runs[job] = LiveRunState() }
        runningJob[slug] = job
    }

    /// What this job shows. Never while drawing: it may make a new one.
    private func state(_ job: String) -> LiveRunState {
        if let s = runs[job] { return s }
        let s = LiveRunState()
        runs[job] = s
        return s
    }

    /// Ends sent while the connection was down (the phone asleep, a network change) are read back from the job itself,
    /// so a finished run never leaves the chat on "Building…".
    func catchUp(_ app: AppModel) async {
        guard isReady else { return }
        for (slug, job) in runningJob {
            let r: [String: Any]
            do { r = try await call("GET", "/jobs/\(job)") }
            catch let f as FriendlyError where f.detail.contains("HTTP 404") {
                // The computer restarted (an update) and forgot the run: its reply, if any, is in the saved chat.
                let chat = app.jobThreads[job] ?? app.chatKey(slug)
                let read = await app.loadThread(slug, chat: chat)
                guard runningJob[slug] == job else { continue }
                if read, app.threads[chat]?.last(where: { $0.aside != true })?.role == .owner {
                    // It never answered: say so (with Try again) instead of going quiet.
                    let end: [String: Any] = ["slug": slug, "jobId": job, "threadId": chat, "type": "failed",
                                              "message": "Rocket's computer restarted before this was finished. Try again to carry on."]
                    if let d = try? JSONSerialization.data(withJSONObject: end) { handle(String(decoding: d, as: UTF8.self), app) }
                } else {
                    runningJob[slug] = nil
                    jobStarted[job] = nil
                    jobTitles[job] = nil
                    buildJobs.remove(job)
                    runs[job] = nil
                    app.jobThreads[job] = nil
                    events[slug]?.removeAll { $0.jobId == job }
                    let last = app.threads[chat]?.last { $0.role == .assistant && $0.aside != true }
                    live.finish(job: job, RunEnd(failed: false, text: last?.text ?? "Its reply is in the chat.", ending: last?.ending.flatMap(RunEnding.init), left: last?.left))
                }
                continue
            } catch {
                // Not reached: the chat says so, and it's tried again until it answers. Before, a miss here was silent.
                offline = true
                continue
            }
            offline = false
            let status = r["status"] as? String ?? ""
            // Still working: show every step it took while the phone wasn't listening.
            if !["done", "failed", "stopped"].contains(status) {
                guard runningJob[slug] == job else { continue }
                if let title = r["title"] as? String { jobTitles[job] = title }
                read(r, slug: slug, job: job, app)
                // A question asked while the app was closed gets its Approve card back.
                if case .waiting(let rid, let hash, let action, _) = CheckIn.read(r),
                   !(events[slug] ?? []).contains(where: { $0.type == "needs_answer" && $0.requestId == rid }) {
                    var ev = WorkerEvent(type: "needs_answer", text: "Wants to \(action)", jobId: job)
                    ev.requestId = rid
                    ev.actionHash = hash
                    events[slug, default: []].append(ev)
                    live.update(job: job, line: ev.text, needsYou: true)
                }
                // The same for a box it stands at. The box itself is in the vault's list.
                if case .needsSecret(let rid, let label) = CheckIn.read(r) { standsAtBox(rid, label, slug: slug, job: job) }
                else { events[slug]?.removeAll { $0.type == "needs_secret" && $0.jobId == job } }
                continue
            }
            guard runningJob[slug] == job else { continue }
            var obj = r
            obj["slug"] = slug
            obj["jobId"] = job
            obj["type"] = status == "done" ? "done" : "failed"
            if status == "done" { obj["status"] = r["result"] } else { obj["message"] = r["error"] as? String ?? "That didn't work." }
            if let d = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: d, encoding: .utf8) { handle(s, app) }
        }
        app.sendLeftWaiting()
    }

    /// Everything the computer has on a running job, onto what this phone already shows.
    private func read(_ r: [String: Any], slug: String, job: String, _ app: AppModel) {
        let run = state(job)
        if r["stepCount"] != nil { run.tellsNow = true }
        if let steps = ChatStep.list(r["steps"]) {
            run.steps.read(steps, total: r["stepCount"] as? Int)
            jobTools[job] = run.steps.items.compactMap { $0.step.kind == "tool" ? $0.step.name : nil }
        }
        if let p = RunProgress(r["progress"]) { run.progress = p }
        // Between two steps the AI thinks; a clock that already runs for that goes on.
        if let now = RunNow(r["now"]) { run.now = now } else if run.now.text != nil { run.now = RunNow() }
        if let n = r["contextTokens"] as? Int { app.recordContext((r["threadId"] as? String) ?? app.chatKey(slug), slug: slug, tokens: n) }
        // What the AI answered in the chat, and how far the plan is, while this phone wasn't listening.
        Task { await app.loadThread(slug, chat: app.jobThreads[job] ?? app.chatKey(slug)); await app.loadRoadmap(slug) }
    }

    /// The run waits at a box: the chat says so, and the Lock Screen card.
    private func standsAtBox(_ id: String, _ label: String, slug: String, job: String) {
        guard !(events[slug] ?? []).contains(where: { $0.type == "needs_secret" && $0.requestId == id }) else { return }
        var ev = WorkerEvent(type: "needs_secret", text: "Needs this from you: \(label)", jobId: job)
        ev.requestId = id
        events[slug, default: []].append(ev)
        live.update(job: job, line: ev.text, needsYou: true)
    }

    private func handle(_ s: String, _ app: AppModel) {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] else { return }
        // The vault belongs to no app and no run: the whole of it, each time something changed.
        if obj["type"] as? String == "vault" {
            if let v = Vault(obj), v != vault { vault = v }
            // A box was filled in just as its run ended.
            if let g = obj["goOn"] as? [String: Any], let slug = g["slug"] as? String, let label = g["label"] as? String {
                Task { await app.goOnWithVault(slug, chat: g["threadId"] as? String ?? slug, label: label) }
            }
            return
        }
        guard let slug = obj["slug"] as? String, let jobId = obj["jobId"] as? String, let type = obj["type"] as? String else { return }
        if type == "done" || type == "failed" {
            guard !endedJobs.contains(jobId) else { return }
            endedJobs.insert(jobId)
        }
        // Something of a run that's over, still on its way: its reply already has it all.
        else if endedJobs.contains(jobId) { return }
        // Jobs that belong to no project (watched-page notes): refresh their screen, no chat line.
        if slug.hasPrefix("_") {
            if type == "done" || type == "failed" { Task { await app.loadIntelligence() } }
            return
        }
        var ev = WorkerEvent(type: type, text: "", jobId: jobId)
        switch type {
        case "progress":
            let e = obj["event"] as? [String: Any] ?? [:]
            switch e["type"] as? String {
            case "tool.start":
                // A step can take half an hour (a test on a Mac): it shows from its first second, with a clock.
                let run = state(jobId), text = StepLines.doing(tool: e["name"] as? String ?? "", about: e["about"] as? String, target: e["target"] as? String)
                run.thought = ""
                run.tellsNow = true
                run.now = RunNow(text: text)
                live.update(job: jobId, line: run.progress?.line ?? text)
            case "tool":
                let tool = e["name"] as? String ?? "", ok = (e["ok"] as? Bool) ?? true
                let step = ChatStep(kind: "tool", name: tool, ok: ok, target: e["target"] as? String, about: e["about"] as? String, input: e["input"] as? String, output: e["output"] as? String)
                if jobTools[jobId]?.contains(tool) != true { jobTools[jobId, default: []].append(tool) }
                add(step, obj, jobId)
                state(jobId).now = RunNow()
                if tool == "canvas_add", ok { Task { await app.canvasGrew(slug) } }
            case "thinking.delta":
                // The AI is thinking right now: its words show as they arrive.
                state(jobId).thought += e["text"] as? String ?? ""
            case "thinking":
                // The step ended: its whole thought replaces what streamed in.
                state(jobId).thought = ""
                add(ChatStep(kind: "thought", text: e["text"] as? String ?? ""), obj, jobId)
            case "compacted": add(ChatStep(kind: "note", text: "Earlier messages summed up"), obj, jobId)
            case "text":
                // The reply itself arrives with "done"; only the lines written between steps go in the list.
                if e["final"] as? Bool != true { add(ChatStep(kind: "note", text: e["text"] as? String ?? ""), obj, jobId) }
            case "progress":
                guard let p = RunProgress(e) else { return }
                state(jobId).progress = p
                live.update(job: jobId, line: p.line)
            case "answer": app.answered(slug, job: jobId, id: e["id"] as? String, text: e["text"] as? String ?? "")
            case "plan": Task { await app.loadRoadmap(slug) }
            default: break
            }
            return
        case "needs_answer":
            let a = obj["action"] as? [String: Any] ?? [:]
            let input = a["input"] as? [String: Any] ?? [:]
            ev.text = "Wants to \((a["name"] as? String ?? "").replacingOccurrences(of: "_", with: " ")) \(input["path"] as? String ?? input["command"] as? String ?? "")"
            ev.requestId = obj["requestId"] as? String
            ev.actionHash = obj["actionHash"] as? String
            if let r = ev.requestId, let h = ev.actionHash {
                let name = (a["name"] as? String ?? "make a change").replacingOccurrences(of: "_", with: " ")
                app.askIfAway(slug: slug, requestId: r, actionHash: h, action: name, deletesData: Self.deletesData(a))
            }
        case "needs_secret":
            guard let id = obj["requestId"] as? String else { return }
            let label = obj["label"] as? String ?? "a password or key"
            standsAtBox(id, label, slug: slug, job: jobId)
            app.askForSecretIfAway(slug: slug, requestId: id, label: label)
            return
        case "secret_answered":
            events[slug]?.removeAll { $0.type == "needs_secret" && $0.requestId == obj["requestId"] as? String }
            live.update(job: jobId, line: runs[jobId]?.progress?.line ?? "Going on")
            return
        case "done":
            if runningJob[slug] == jobId { runningJob[slug] = nil }
            buildJobs.remove(jobId)
            ev.text = (obj["message"] as? String) ?? (obj["text"] as? String ?? "Done.")
            ev.commitSha = obj["commitSha"] as? String
            ev.costUsd = obj["costUsd"] as? Double
            ev.threadId = obj["threadId"] as? String
            ev.replyId = obj["replyId"] as? String
            // "split" when the end is read back from the job after the phone was asleep.
            ev.contextSplit = ((obj["contextSplit"] ?? obj["split"]) as? [String: Any])?.compactMapValues { ($0 as? Int) ?? ($0 as? Double).map { Int($0) } }
            ev.plan = obj["plan"] as? Bool ?? false
            ev.appChanged = obj["appChanged"] as? Bool ?? true
            ev.status = obj["status"] as? String
            ev.roadmapFinished = obj["roadmapFinished"] as? Bool ?? false
            worked(&ev, obj)
            app.recordRunTools(job: jobId, tools: jobTools.removeValue(forKey: jobId) ?? [])
            app.finishChat(slug: slug, event: ev)
            app.tell(slug: slug, job: jobId, ev.end)
            if updateWaiting { Task { await self.ensureReady(app) } }
        case "step":
            let n = obj["n"] as? Int
            let task = obj["task"] as? String ?? "a step"
            let left = obj["remaining"] as? Int
            // Its line among the steps comes as a note.
            live.update(job: jobId, line: "Step \(n.map(String.init) ?? ""): \(task)\(left.map { " · \($0) left" } ?? "")")
            return
        case "failed":
            if runningJob[slug] == jobId { runningJob[slug] = nil }
            buildJobs.remove(jobId)
            ev.text = obj["message"] as? String ?? "That didn't work."
            worked(&ev, obj)
            app.finishChat(slug: slug, event: ev)
            app.tell(slug: slug, job: jobId, ev.end)
            if updateWaiting { Task { await self.ensureReady(app) } }
        case "context":
            if let n = obj["tokens"] as? Int { app.recordContext((obj["threadId"] as? String) ?? app.chatKey(slug), slug: slug, tokens: n) }
            return
        case "started":
            // It was waiting behind another change; the clock starts now.
            jobStarted[jobId] = Date()
            return
        case "titled":
            guard !endedJobs.contains(jobId), let title = obj["title"] as? String, !title.isEmpty else { return }
            jobTitles[jobId] = title
            app.spent(obj["costUsd"] as? Double ?? 0)
            return
        case "phone_request":
            guard let r = PhoneRequest(obj) else { return }
            let text = r.tool == "canvas_file_get" ? "Reading a Canvas file" : r.tool == "canvas_file_put" ? "Adding a file to the Canvas"
                : r.tool == "preview_network" ? "Starting the project's computer"
                : r.tool == "github_repos" ? "Looking through your GitHub repositories"
                : r.tool == "web_fetch" ? Self.webLine(r.input["url"])
                : "Asking your iPhone (\(r.tool.replacingOccurrences(of: "phone_", with: "").replacingOccurrences(of: "_", with: " ")))"
            state(jobId).now = RunNow(text: text)
            app.phoneRequested(r)
            return
        default: return
        }
        switch type {
        case "done", "failed":
            live.finish(job: jobId, ev.end)
            // The live lines were only for the working card; a finished job's lines go, so the list never grows without end.
            events[slug]?.removeAll { $0.jobId == jobId }
            secretAnswers.removeAll { $0.slug == slug }
            runs[jobId] = nil
            jobTools[jobId] = nil
            jobStarted[jobId] = nil
            jobTitles[jobId] = nil
        default:
            live.update(job: jobId, line: ev.text, needsYou: true)
            if let r = ev.requestId, events[slug, default: []].contains(where: { $0.type == "needs_answer" && $0.requestId == r }) { return }
            events[slug, default: []].append(ev)
        }
    }

    private func add(_ step: ChatStep, _ obj: [String: Any], _ job: String) {
        let run = state(job), no = (obj["event"] as? [String: Any])?["no"] as? Int ?? obj["no"] as? Int
        if no != nil { run.tellsNow = true }
        run.steps.add(step, no: no)
    }

    /// The finished run's steps and time, for the reply's "Worked for" line (the phone's own clock when the build computer sent none).
    private func worked(_ ev: inout WorkerEvent, _ obj: [String: Any]) {
        ev.steps = ChatStep.list(obj["steps"])
        ev.files = ChatFile.list(obj["files"])
        ev.unread = obj["unread"] as? [String]
        ev.ending = obj["ending"] as? String
        ev.left = obj["left"] as? String
        ev.parts = RunPart.list(obj["parts"])
        ev.contextTokens = obj["contextTokens"] as? Int
        ev.title = (obj["title"] as? String) ?? jobTitles[ev.jobId]
        ev.workedMs = (obj["workedMs"] as? Int) ?? jobStarted[ev.jobId].map { Int(Date().timeIntervalSince($0) * 1000) }
    }

    /// The build computer's own rule for "deleting data can only be approved inside the app".
    static func deletesData(_ action: [String: Any]) -> Bool {
        let name = action["name"] as? String ?? ""
        let sql = (action["input"] as? [String: Any])?["sql"] as? String ?? ""
        return name.range(of: "delete|remove|drop", options: [.regularExpression, .caseInsensitive]) != nil
            || (name == "write_migration" && sql.range(of: "\\b(drop|truncate|delete)\\b", options: [.regularExpression, .caseInsensitive]) != nil)
    }

    func answer(_ ev: WorkerEvent, approve: Bool) async {
        guard let rid = ev.requestId else { return }
        // The card goes away as soon as it's answered.
        for slug in events.keys { events[slug]?.removeAll { $0.type == "needs_answer" && $0.requestId == rid } }
        _ = try? await call("POST", "/approvals/\(rid)", ["approve": approve, "actionHash": ev.actionHash ?? "", "fromLockScreen": false])
    }
}
