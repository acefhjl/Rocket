import SwiftUI
import RocketCore

/// The context meter, Compact, and taking messages back (Edit, Regenerate, Try again).
extension AppModel {
    /// What's on screen in a project's chat (and what goes with the next message).
    func visibleThread(_ slug: String) -> [ChatMessage] {
        let key = chatKey(slug)
        return ChatContext.visible(threads[key] ?? [], chat: chats(slug).first { $0.id == key })
    }

    func recordContext(_ key: String, slug: String, tokens: Int) {
        let count = ChatContext.visible(threads[key] ?? [], chat: chats(slug).first { $0.id == key }).count
        contextMeasured[key] = [tokens, count]
        UserDefaults.standard.set(contextMeasured, forKey: "contextMeasured")
    }

    /// The whole context window of the chat's model (its provider's list, else the catalog). Nil when nobody has said it.
    func contextWindow(_ slug: String) -> Int? { ChatContext.window(model: modelId(slug), listed: buildComputer.models) }

    /// Tokens the next message carries and whether that's the API's count (true) or an estimate.
    func contextUsed(_ slug: String) -> (tokens: Int, measured: Bool) {
        if demo, ["workspace-context", "workspace-context-detail", "workspace-chat-tools", "workspace-scrolled"].contains(LaunchOptions.screen ?? "") { return (Int(Double(contextWindow(slug) ?? 200_000) * 0.87), true) }
        let m = contextMeasured[chatKey(slug)]
        let fixed = contextParts[slug].map { $0.reduce(0) { $0 + $1.tokens } } ?? 6_000
        return ChatContext.used(measured: m?.first, measuredCount: m?.last ?? 0, visible: visibleThread(slug), fixedParts: fixed)
    }

    /// What the context is made of: the last reply's real count split the way the build computer measured it.
    /// The parts are estimates, scaled so they add up to it.
    func contextBreakdown(_ slug: String) -> [ContextPart]? {
        guard let split = contextSplits[chatKey(slug)], let measured = contextMeasured[chatKey(slug)]?.first, measured > 0 else { return nil }
        let used = contextUsed(slug).tokens
        let since = max(0, used - measured)
        let p = ChatContext.parts(split, measured: measured, since: since)
        guard !p.isEmpty else { return nil }
        return [ContextPart(id: "instructions", tokens: p["instructions"] ?? 0), ContextPart(id: "rules", tokens: p["rules"] ?? 0),
                ContextPart(id: "messages", tokens: p["chat"] ?? 0), ContextPart(id: "work", tokens: p["work"] ?? 0), ContextPart(id: "tools", tokens: p["tools"] ?? 0)]
    }

    func contextFraction(_ slug: String) -> Double? {
        ChatContext.fraction(used: contextUsed(slug).tokens, window: contextWindow(slug))
    }

    /// The one percentage every context meter shows; nil when nobody has said how much the model reads.
    func contextPercent(_ slug: String) -> Int? {
        contextFraction(slug).map { Int(($0 * 100).rounded()) }
    }

    func canCompact(_ slug: String) -> Bool { ChatContext.compactable(visibleThread(slug)) != nil }

    /// Sums up everything but the latest messages in place; the chat goes on with the summary instead.
    func compactChat(_ slug: String) async {
        let key = chatKey(slug)
        guard let part = ChatContext.compactable(visibleThread(slug)) else { return }
        if demo {
            setChat(slug, key) { $0.compactSummary = "Goals: a five-a-side score app. Decided: green buttons, a scoreboard first."; $0.compactedThrough = part.throughId }
            return
        }
        guard await buildComputer.ensureReady(self) else { return }
        busy = true; defer { busy = false }
        do {
            await settleModel(slug, key)
            try await knowModel(slug, chat: key)
            try await ensureOpen(slug)
            let history: [[String: String]] = part.older.map { m in
                m.role == .owner ? ["role": "user", "content": m.text] : ["role": "assistant", "content": m.text]
            }
            var body: [String: Any] = ["slug": slug, "threadId": key, "throughId": part.throughId, "history": history,
                                       "spentUsd": spentThisMonth, "timeZone": settings.timeZone]
            addBuilder(slug, chat: key, to: &body)
            let r = try await buildComputer.call("POST", "/chats/compact", body)
            guard let summary = r["summary"] as? String else { return }
            setChat(slug, key) { $0.compactSummary = summary; $0.compactedThrough = part.throughId }
            if let c = r["costUsd"] as? Double { spent(c) }
            // Compacting sums up the chat and its work: the next reply measures again. Until then, what the computer still
            // carries of them, with the parts that go along every time.
            if let kept = r["tokens"] as? Int, let split = contextSplits[key], let was = contextMeasured[key]?.first {
                let p = ChatContext.parts(split, measured: was)
                recordContext(key, slug: slug, tokens: kept + (p["instructions"] ?? 0) + (p["rules"] ?? 0) + (p["tools"] ?? 0))
            } else {
                contextMeasured[key] = nil
                UserDefaults.standard.set(contextMeasured, forKey: "contextMeasured")
            }
            contextSplits[key] = nil
            UserDefaults.standard.set(contextSplits, forKey: "contextSplits")
        } catch { show(error) }
    }

    /// Takes messages out of the chat (kept in rocket-data's log, listed as hidden for this chat).
    func hideMessages(_ slug: String, _ ids: [String], chat: String? = nil) async {
        let key = chat ?? chatKey(slug)
        setChat(slug, key) { $0.hidden = Array(Set(($0.hidden ?? []) + ids)) }
        contextMeasured[key] = nil
        guard !demo, buildComputer.isReady else { return }
        let real = ids.filter { !$0.hasPrefix("compact-") && !$0.hasPrefix("demo") }
        guard !real.isEmpty else { return }
        _ = try? await buildComputer.call("POST", "/chats/hide", ["slug": slug, "threadId": key, "ids": real])
    }

    /// Regenerate / Try again: the reply (and what it answered) go, and the same is asked again, photos and files included.
    func regenerate(_ slug: String, reply: ChatMessage) async {
        guard let q = OwnerWords.question(before: reply.id, in: visibleThread(slug)) else { return }
        var photos: [Data] = [], files: [PickedFile] = [], earlier: [String] = []
        for m in q.from {
            let sent = await SentPhotos.again(m)
            photos += sent.photos; files += sent.files; earlier += sent.missing
        }
        let ask = q.text.isEmpty && photos.isEmpty && files.isEmpty && earlier.isEmpty ? reply.text : q.text
        await hideMessages(slug, q.ids)
        failedReplies.remove(reply.id)
        await sendChat(ask, slug: slug, milestoneId: currentChat(slug)?.milestoneId, images: Array(photos.prefix(6)), files: Array(files.prefix(10)), earlier: earlier)
    }

    /// Edit: this message and everything after it go; the edited one is sent in its place. While the AI works on it (or on
    /// anything else in this chat), that's stopped first.
    func editAndResend(_ slug: String, message: ChatMessage, text: String, images: [Data] = [], files: [PickedFile] = [], earlier: [String] = []) async {
        let key = chatKey(slug)
        let gone = OwnerWords.after(message.id, in: visibleThread(slug))
        guard !gone.isEmpty else { return }
        let next = QueuedChat(text: OwnerWords.rewritten(message.text, as: text), images: images, files: files, earlier: earlier, chat: key, replaces: message.id, hides: gone)
        guard !demo, let job = buildComputer.runningJob[slug] else {
            if demo { buildComputer.runningJob[slug] = nil }
            await hideMessages(slug, gone, chat: key)
            await sendWaiting(next, slug)
            return
        }
        // First in line: it goes the moment the run has stopped.
        queuedChats[slug, default: []].insert(next, at: 0)
        // Only on this phone until it goes, so it can still come back ("Don't send this").
        setChat(slug, key) { $0.hidden = Array(Set(($0.hidden ?? []) + gone)) }
        if (jobThreads[job] ?? key) == key { await stopChat(slug: slug) }
    }

    func setPlanMode(_ on: Bool, for slug: String) {
        planMode[slug] = on
        UserDefaults.standard.set(planMode, forKey: "planMode")
    }

    /// A reply with Plan first on that really holds a plan to build (not an answer, a question or a "can't do that").
    func isPlan(_ m: ChatMessage) -> Bool { planReplies.contains(m.id) && PlanReply.hasPlan(m.text, steps: m.steps ?? []) }

    /// Build this plan: build the plan in the latest reply (this one turn changes files even with Plan Mode on).
    func implementPlan(_ slug: String) async {
        await sendChat("Implement the plan above.", slug: slug, milestoneId: currentChat(slug)?.milestoneId, planOnly: false)
    }

    /// Steering: the message goes into the running job at its next step, without stopping it, with its photos and files.
    func steer(_ slug: String, text: String, images: [Data] = [], files: [PickedFile] = []) async {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        let clean = typed.isEmpty ? OwnerWords.standIn(photos: images.count, files: files.map(\.name)) : typed
        let key = chatKey(slug)
        let id = UUID().uuidString.lowercased()
        await SentPhotos.keep(images, files, for: id)
        let mine = addLocalMessage(OwnerWords.along + OwnerWords.shown(clean, photos: images.count, files: files.map(\.name)), to: slug, thread: key, id: id)
        guard !demo else { return }
        // No run any more (it ended just then): an ordinary message instead.
        let ordinary = {
            await self.hideMessages(slug, [mine.id], chat: key)
            await self.sendChat(typed, slug: slug, milestoneId: self.chat(slug, key)?.milestoneId, images: images, files: files, chat: key)
        }
        guard let job = buildComputer.runningJob[slug] else { await ordinary(); return }
        var body: [String: Any] = ["text": clean, "threadId": key, "messageId": mine.id]
        body.attach(images, files)
        // Out of reach for a moment (a tunnel, a lift): again, for a minute or so. The computer takes a message once, however
        // often it's sent. Before, one lost try made it a new request that waited for the whole run to end.
        for pause in [0.0, 2, 5, 10, 20, 30] {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard buildComputer.runningJob[slug] == job else { break }
            do {
                _ = try await buildComputer.call("POST", "/jobs/\(job)/steer", body)
                return
            } catch {
                // It answered: that run is over, or doesn't take messages.
                if let f = error as? FriendlyError, f.detail.contains("HTTP 4") { break }
                buildComputer.offline = true
                Task { await buildComputer.refreshLive(self) }
            }
        }
        await ordinary()
    }

    /// Queue: runs as a new message once the current job finishes.
    func queueChat(_ slug: String, text: String, images: [Data] = [], files: [PickedFile] = []) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        queuedChats[slug, default: []].append(QueuedChat(text: clean, images: images, files: files, chat: chatKey(slug)))
    }

    /// Stop & send: stops the job; the message goes first once it has stopped.
    func stopAndSend(_ slug: String, text: String, images: [Data] = [], files: [PickedFile] = []) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || !images.isEmpty || !files.isEmpty else { return }
        queuedChats[slug, default: []].insert(QueuedChat(text: clean, images: images, files: files, chat: chatKey(slug)), at: 0)
        await stopChat(slug: slug)
    }

    /// The next message that waited goes now.
    func sendNextWaiting(_ slug: String) {
        guard !sendingWaiting.contains(slug), var q = queuedChats[slug], !q.isEmpty else { return }
        let next = q.removeFirst()
        queuedChats[slug] = q.isEmpty ? nil : q
        sendingWaiting.insert(slug)
        Task {
            await self.sendWaiting(next, slug)
            self.sendingWaiting.remove(slug)
        }
    }

    /// Connected again: messages that couldn't be sent, and those that waited for a run that ended while Rocket was closed.
    func sendLeftWaiting() {
        guard !demo else { return }
        let unsent = pendingSends
        pendingSends = [:]
        for (slug, send) in unsent { Task { await self.deliver(send, slug: slug) } }
        for slug in queuedChats.keys where buildComputer.runningJob[slug] == nil && unsent[slug] == nil { sendNextWaiting(slug) }
    }

    private func sendWaiting(_ q: QueuedChat, _ slug: String) async {
        let key = q.chat ?? chatKey(slug)
        // An edited message: what the stopped run still said goes too.
        let gone = q.hides + (q.replaces.map { OwnerWords.after($0, in: threads[key] ?? []) } ?? [])
        if !gone.isEmpty { await hideMessages(slug, Array(Set(gone)), chat: key) }
        await sendChat(q.text, slug: slug, milestoneId: chat(slug, key)?.milestoneId, images: q.images, files: q.files, earlier: q.earlier, chat: key)
    }

    func chat(_ slug: String, _ key: String) -> ChatThread? { chats(slug).first { $0.id == key } }

    /// "Don't send this" on a waiting message. One that was edited comes back as it was.
    func unqueue(_ slug: String, _ id: UUID) {
        guard let q = queuedChats[slug]?.first(where: { $0.id == id }) else { return }
        queuedChats[slug]?.removeAll { $0.id == id }
        guard !q.hides.isEmpty, let key = q.chat else { return }
        setChat(slug, key) { $0.hidden = ($0.hidden ?? []).filter { !q.hides.contains($0) } }
    }

    /// Sent while the AI worked, but its reply was already being saved (or that kind of run doesn't listen): they go now, as
    /// one message of their own, instead of staying in the chat unanswered.
    func sendUnread(_ slug: String, chat run: String, _ ids: [String]) async {
        // It's in the chat it was written in, which needn't be the run's own (a run from the Plan tab has one of its own).
        func home() -> String? { threads.first { $0.value.contains { ids.contains($0.id) } }?.key }
        if home() == nil { for key in Set([run, chatKey(slug)]) { _ = await loadThread(slug, chat: key) } }
        if let key = home() {
            let late = (threads[key] ?? []).filter { ids.contains($0.id) }
            var next = QueuedChat(text: late.map { OwnerWords.asked($0.text) }.filter { !$0.isEmpty }.joined(separator: "\n\n"), chat: key, hides: late.map(\.id))
            for m in late {
                let sent = await SentPhotos.again(m)
                next.images += sent.photos; next.files += sent.files; next.earlier += sent.missing
            }
            next.images = Array(next.images.prefix(6)); next.files = Array(next.files.prefix(10))
            queuedChats[slug, default: []].insert(next, at: 0)
        }
        if buildComputer.runningJob[slug] == nil { sendNextWaiting(slug) }
    }

    func setChat(_ slug: String, _ key: String, _ change: (inout ChatThread) -> Void) {
        // Never re-create a deleted chat from a stale context update.
        guard !deletedChatIds.contains(key) else { return }
        var list = chats(slug)
        if let i = list.firstIndex(where: { $0.id == key }) { change(&list[i]) }
        else { var c = ChatThread(id: key, projectSlug: slug, title: key == slug ? "First chat" : "Chat"); change(&c); list.append(c) }
        chatLists[slug] = list
    }
}

/// A message waiting for the running job (Queue, Stop & send, an edited message).
struct QueuedChat: Identifiable, Equatable, Codable {
    var id = UUID()
    var text: String
    var images: [Data] = []
    var files: [PickedFile] = []
    /// Went along before and isn't on this phone any more; the project still has it.
    var earlier: [String] = []
    /// The chat it was written in: another one may be on screen by the time it goes.
    var chat: String? = nil
    /// The message it was edited from; that one and everything after it go.
    var replaces: String? = nil
    /// What leaves the chat when it goes: the same words sent before, that never got an answer or were edited.
    var hides: [String] = []
}

/// Messages that haven't gone yet, kept on this phone: closing Rocket (or iOS closing it) lost them.
struct WaitingChats: Codable {
    /// Waiting for a run to finish.
    var queued: [String: [QueuedChat]] = [:]
    /// In the chat already, but Rocket's computer couldn't be reached.
    var unsent: [String: AppModel.PendingSend] = [:]

    private static var file: URL { URL.applicationSupportDirectory.appending(path: "waiting-messages.json") }

    static func load() -> WaitingChats {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WaitingChats.self, from: $0) } ?? WaitingChats()
    }

    func save() {
        guard !unsent.isEmpty || queued.contains(where: { !$0.value.isEmpty }) else { try? FileManager.default.removeItem(at: Self.file); return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

extension [String: Any] {
    /// Photos and files the way Rocket's computer takes them.
    mutating func attach(_ images: [Data], _ files: [PickedFile]) {
        if !images.isEmpty { self["images"] = images.map { ["mime": "image/jpeg", "b64": $0.base64EncodedString()] } }
        if !files.isEmpty { self["files"] = files.map { ["name": $0.name, "b64": $0.data.base64EncodedString()] } }
    }
}
