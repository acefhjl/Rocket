import Foundation
import RocketCore

/// What happened to a box while a run goes on: it stays in the chat as one line until the run is over.
struct SecretAnswer: Identifiable, Equatable {
    var id: String
    var slug: String
    var label: String
    var words: String
    var saved: Bool
}

/// The vault: Rocket's AI asks for a password or key, a box pops up in the chat, and what's put in it goes straight to
/// Rocket's computer. This phone never keeps a value.
extension AppModel {
    /// Boxes of this app that wait for the owner. They show in whichever of its chats is open, so none is ever out of sight.
    func secretAsks(_ slug: String) -> [SecretAsk] { buildComputer.vault.asks.filter { $0.slug == slug } }

    /// The run stands still at a box. (After ten minutes it goes on with the rest, and the box stays.)
    func waitsForSecret(_ slug: String) -> Bool {
        guard let job = buildComputer.runningJob[slug] else { return false }
        return (buildComputer.events[slug] ?? []).contains { $0.jobId == job && $0.type == "needs_secret" }
    }

    /// The owner filled in a box. Gives what went wrong, in words for the box, or nil.
    func give(_ ask: SecretAsk, value: String, user: String = "") async -> String? {
        let value = Vault.clean(value), user = Vault.clean(user)
        if demo {
            if !ask.once {
                buildComputer.vault.items.removeAll { $0.name == ask.name }
                buildComputer.vault.items.append(VaultItem(name: ask.name, label: ask.label, kind: ask.kind, savedAt: Date(), site: ask.site, user: user.isEmpty ? nil : user))
            }
            boxClosed(ask, saved: true, running: true)
            return nil
        }
        do {
            let r = try await vaultCall("POST", "/vault/asks/\(ask.id)", ["value": value, "user": user])
            let running = r["running"] as? Bool ?? false
            boxClosed(ask, saved: true, running: running)
            // Nothing is running that would hear of it, so the owner's chat goes on by itself.
            if !running { await goOnWithVault(ask.slug, chat: ask.threadId, label: ask.label) }
            return nil
        } catch { return await whyNot(error) }
    }

    /// The chat that asked goes on with what was waiting; when it's gone, the open one does.
    func goOnWithVault(_ slug: String, chat asked: String, label: String) async {
        let key = chats(slug).contains { $0.id == asked } ? asked : chatKey(slug)
        await sendChat(SecretAsk.goOn(label), slug: slug, milestoneId: chat(slug, key)?.milestoneId, chat: key)
    }

    /// "Not now": the box goes, and the AI does what works without it.
    func turnDown(_ ask: SecretAsk) async -> String? {
        if demo { boxClosed(ask, saved: false, running: true); return nil }
        do {
            let r = try await vaultCall("POST", "/vault/asks/\(ask.id)", ["skip": true])
            boxClosed(ask, saved: false, running: r["running"] as? Bool ?? false)
            return nil
        } catch { return await whyNot(error) }
    }

    private func boxClosed(_ ask: SecretAsk, saved: Bool, running: Bool) {
        let bc = buildComputer
        bc.vault.asks.removeAll { $0.id == ask.id }
        bc.events[ask.slug]?.removeAll { $0.type == "needs_secret" && $0.requestId == ask.id }
        guard saved || running else { return }
        bc.secretAnswers.append(SecretAnswer(id: ask.id, slug: ask.slug, label: ask.label, words: saved ? ask.saved : "Not now", saved: saved))
    }

    // MARK: The Vault page

    func addToVault(label: String, value: String, login: Bool, user: String, site: String) async -> String? {
        let label = Vault.clean(label), user = Vault.clean(user), site = Vault.clean(site)
        if demo {
            buildComputer.vault.items.append(VaultItem(name: label.uppercased().replacingOccurrences(of: " ", with: "_"), label: label, kind: login ? .login : .secret, savedAt: Date(),
                                                       site: login && !site.isEmpty ? site : nil, user: login ? user : nil))
            return nil
        }
        return await change("POST", "/vault/items", ["label": label, "value": Vault.clean(value), "login": login, "user": user, "site": site])
    }

    func replaceInVault(_ item: VaultItem, value: String, user: String) async -> String? {
        if demo { return nil }
        return await change("PUT", "/vault/items/\(item.name)", ["value": Vault.clean(value), "user": Vault.clean(user)])
    }

    func deleteFromVault(_ item: VaultItem) async -> String? {
        if demo { buildComputer.vault.items.removeAll { $0.name == item.name }; return nil }
        return await change("DELETE", "/vault/items/\(item.name)", nil)
    }

    private func change(_ method: String, _ path: String, _ body: [String: Any]?) async -> String? {
        do {
            _ = try await vaultCall(method, path, body)
            await buildComputer.loadVault()
            return nil
        } catch { return await whyNot(error) }
    }

    private func vaultCall(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> [String: Any] {
        guard await buildComputer.ensureReady(self) else { throw FriendlyError(Self.unreached) }
        return try await buildComputer.call(method, path, body)
    }
    private static let unreached = "Rocket’s computer can’t be reached right now. Try again in a moment."

    /// The reason in words for the owner. What the computer has may be newer than what's on screen, so that's read again.
    private func whyNot(_ e: Error) async -> String {
        await buildComputer.loadVault()
        return (e as? FriendlyError)?.message ?? Self.unreached
    }
}
