import Foundation
import RocketCore

/// Which AI model a chat works with. Every chat has its own: picking one in a chat changes that chat and nothing else,
/// and the one in Settings is only what new chats start with. A chat keeps what it started with from its first message on.
extension AppModel {
    /// The chat's own model and thinking level; nil while it still goes with the one for new chats.
    func modelPick(_ slug: String, chat: String? = nil) -> ChatPick? {
        let key = chat ?? chatKey(slug)
        return chatPicks[key] ?? chats(slug).first { $0.id == key }?.pick
    }

    /// The model that does the work. `slug` nil: the app about to be made. `chat`: another chat than the one on screen.
    func modelId(_ slug: String?, chat: String? = nil) -> String? {
        guard let slug else { return newAppPick?.model ?? settings.builderModel }
        return modelPick(slug, chat: chat)?.model ?? settings.builderModel
    }

    /// The thinking level as it was picked. An app's first chat has the app's own id, so its older picks still count.
    private func thinkingLabel(_ slug: String?, chat: String? = nil) -> String? {
        guard let slug else { return newAppPick?.thinking ?? thinkingPicks["default"] }
        if let p = modelPick(slug, chat: chat) { return p.thinking ?? thinkingPicks[slug] }
        return thinkingPicks[slug] ?? thinkingPicks["default"]
    }

    /// The thinking level in use, or nil when the model has no switch.
    func thinking(_ slug: String?, chat: String? = nil) -> ThinkingChoice? { level(modelId(slug, chat: chat), thinkingLabel(slug, chat: chat)) }
    /// The one new chats start with (Settings).
    var usualThinking: ThinkingChoice? { level(settings.builderModel, thinkingPicks["default"]) }

    private func level(_ id: String?, _ remembered: String?) -> ThinkingChoice? {
        guard let id else { return nil }
        return Thinking.resolve(model: id, catalog: buildComputer.models.map(\.id), remembered: remembered, listed: buildComputer.models.effortTable)
    }

    // MARK: Picking

    func pickModel(_ id: String, for slug: String?) { pick(ChatPick(model: id, thinking: thinkingLabel(slug)), for: slug) }

    func setThinking(_ label: String, for slug: String?) {
        guard let id = modelId(slug) else { return }
        pick(ChatPick(model: id, thinking: label), for: slug)
    }

    func setUsualThinking(_ label: String) {
        thinkingPicks["default"] = label
        UserDefaults.standard.set(thinkingPicks, forKey: "thinkingPicks")
    }

    private func pick(_ p: ChatPick, for slug: String?) {
        guard let slug else { newAppPick = p; return }
        let key = chatKey(slug)
        chatPicks[key] = p
        // An empty chat isn't in the list yet: its first message writes it down.
        if threads[key]?.isEmpty == false { saveModel(slug, key) }
    }

    /// The model picked on the New app screen goes to the app that was made there.
    func giveNewAppModel(to slug: String) {
        guard let p = newAppPick else { return }
        chatPicks[slug] = p
        newAppPick = nil
    }

    /// A chat that carries on another one, or was forked from it, works with the same model.
    func passModel(_ slug: String, from: String, to: String) {
        guard let p = modelPick(slug, chat: from) else { return }
        chatPicks[to] = p
        saveModel(slug, to)
    }

    // MARK: Keeping it

    /// With its first message a chat has its model: another one for new chats later doesn't change it any more.
    func holdModel(_ slug: String, _ key: String) {
        if modelPick(slug, chat: key) == nil, let id = settings.builderModel { chatPicks[key] = ChatPick(model: id, thinking: thinkingLabel(slug, chat: key)) }
        saveModel(slug, key)
    }

    /// Written in rocket-data's list of chats, so it's the same after installing Rocket again.
    private func saveModel(_ slug: String, _ key: String) {
        guard !demo, let repo = dataRepo, !deletedChatIds.contains(key), let p = chatPicks[key], chats(slug).first(where: { $0.id == key })?.pick != p else { return }
        setChat(slug, key) { $0.pick = p }
        guard let mine = chats(slug).first(where: { $0.id == key }) else { return }
        Task {
            do {
                try await repo.updateChats(slug, "rocket: model of chat \(key)") { f in
                    if let j = f.chats.firstIndex(where: { $0.id == key }) { f.chats[j].pick = p }
                    else { f.chats.insert(mine, at: key == slug ? 0 : f.chats.endIndex) }
                }
            } catch { show(error) }
        }
    }

    /// A chat from before chats had their own model gets the one that wrote its latest reply back, not the one
    /// that was picked somewhere else since.
    func settleModel(_ slug: String, _ key: String) async {
        guard !demo, modelPick(slug, chat: key) == nil, !settledModels.contains(key), let repo = dataRepo,
              let reply = ChatModels.lastReply(threads[key] ?? []) else { return }
        guard !buildComputer.models.isEmpty, let uses = try? await repo.uses(reply.createdAt, timeZone: settings.timeZone) else { return }
        guard modelPick(slug, chat: key) == nil, let wrote = ChatModels.wrote(reply, uses: uses) else { settledModels.insert(key); return }
        let known = { ChatModels.find(wrote, in: [self.settings.builderModel].compactMap { $0 } + self.buildComputer.models.map(\.id)) }
        var found = known()
        if found == nil {
            // The list on this phone can be from before that service was connected, or miss one that didn't answer: asked again.
            await loadFly(quietly: true)
            await buildComputer.loadModels(self)
            found = known()
        }
        // Not listed though every service answered: it isn't offered any more. Otherwise the next time tells.
        if found != nil || (flyProblem == nil && flyModelProblems.isEmpty && buildComputer.modelsProblem == nil) { settledModels.insert(key) }
        guard modelPick(slug, chat: key) == nil, let id = found else { return }
        // The thinking level picked for the other model goes with that model.
        let same = Thinking.base(id) == settings.builderModel.map(Thinking.base)
        chatPicks[key] = ChatPick(model: Thinking.base(id), thinking: same ? thinkingLabel(slug, chat: key) : thinkingPicks[slug])
        saveModel(slug, key)
    }
}
