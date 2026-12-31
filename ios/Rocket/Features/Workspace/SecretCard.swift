import SwiftUI
import UIKit
import RocketCore

/// What Rocket needs from you: a box for each password, key or sign-in its AI asked for, and what you already gave it.
struct SecretBoxes: View {
    let slug: String
    /// Which box is being typed in, so the chat can keep all of it above the keyboard.
    var typing: (String) -> Void = { _ in }
    @Environment(AppModel.self) private var model

    static func mark(_ ask: String) -> String { "secret-\(ask)" }

    var body: some View {
        let given = model.buildComputer.secretAnswers.filter { $0.slug == slug }, asks = model.secretAsks(slug)
        if !given.isEmpty || !asks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(given) { GivenLine(answer: $0) }
                ForEach(asks) { a in SecretCard(ask: a) { typing(a.id) }.id(Self.mark(a.id)).transition(.opacity.combined(with: .scale(scale: 0.97))) }
            }
            .padding(.top, 8)
        }
    }
}

/// One box. What's typed here goes straight to the vault on Rocket's computer, never into the chat.
struct SecretCard: View {
    let ask: SecretAsk
    var typing: () -> Void = {}
    @Environment(AppModel.self) private var model
    @State private var user = ""
    @State private var value = ""
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var naming: Bool

    private var ready: Bool { !Vault.clean(value).isEmpty && (ask.kind == .secret || !Vault.clean(user).isEmpty) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(ic: "lock").font(.system(size: 16)).foregroundStyle(Color.need)
                Text(ask.label).tkFont(17, weight: .semibold).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("secretLabel")
            }
            if ask.again { Text("The one in your vault was refused.").tkFont(15).foregroundStyle(Color.need).padding(.top, 4) }
            if !ask.why.isEmpty {
                Text(ask.why).tkFont(15).foregroundStyle(Color.soft).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            }
            if let page = ask.page, let host = page.host() {
                Link(destination: page) {
                    HStack(spacing: 5) { Text("Get it at \(host)").lineLimit(1).truncationMode(.middle); Image(ic: "out").font(.system(size: 13)) }
                        .tkFont(15, weight: .medium).foregroundStyle(Color.ink).frame(minHeight: 40).contentShape(Rectangle())
                }
                .accessibilityIdentifier("secretPage")
            }
            VStack(spacing: 8) {
                if ask.kind == .login {
                    TextField("User name or email", text: $user).tkFont(17)
                        .textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($naming).fieldWell(focused: naming).accessibilityIdentifier("secretUser")
                }
                SecretField(prompt: ask.once ? "The code" : ask.kind == .login ? "Password" : "Paste or type it here", text: $value, kind: ask.once ? .code : ask.kind == .login ? .password : .key, submit: { if ready { save() } }, typing: typing)
            }
            .padding(.top, 12)
            .onChange(of: naming) { if naming { typing() } }
            if let problem { QuietNote(text: problem).padding(.top, 10).accessibilityIdentifier("secretProblem") }
            Button(action: save) { if saving { ProgressView().tint(Color.onInk) } else { Text(ask.once ? "Use this code" : "Save securely") } }
                .buttonStyle(AccentButtonStyle(enabled: ready)).disabled(!ready || saving).padding(.top, 12)
                .accessibilityIdentifier("saveSecret")
            Button("Not now") { run { await model.turnDown(ask) } }
                .buttonStyle(TextButtonStyle()).disabled(saving).accessibilityIdentifier("notNowSecret")
            Text(ask.once ? "It’s used once and not kept." : "It goes into your vault, not into the chat.")
                .tkFont(14).foregroundStyle(Color.faint).frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color.card))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("secretCard")
    }

    private func save() { run { await model.give(ask, value: value, user: user) } }

    private func run(_ action: @escaping () async -> String?) {
        guard !saving else { return }
        saving = true; problem = nil
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            let why = await action()
            saving = false
            if let why { withAnimation(.smooth) { problem = why } } else { value = "" }
        }
    }
}

/// "Telegram bot token · Saved for next time": what became of a box, while the run goes on.
private struct GivenLine: View {
    let answer: SecretAnswer
    var body: some View {
        HStack(spacing: 12) {
            Image(ic: answer.saved ? "done" : "skip").icon(22).foregroundStyle(answer.saved ? Color.good : .soft)
            VStack(alignment: .leading, spacing: 2) {
                Text(answer.label).foregroundStyle(Color.ink)
                Text(answer.words).foregroundStyle(Color.soft)
            }
            .tkFont(15)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.line, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("secretGiven")
    }
}

/// Where a password or key goes in: dots instead of what's typed, and Paste.
struct SecretField: View {
    enum Kind { case key, password, code }
    var prompt: String
    @Binding var text: String
    var kind = Kind.key
    var submit: () -> Void = {}
    var typing: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        // A key of several lines (a certificate) would lose its line breaks in a one-line field, so it only says it's there.
        let lines = Vault.lines(text)
        HStack(spacing: 8) {
            if lines > 1 {
                Text("Pasted, \(lines) lines").tkFont(17).foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Group {
                    // A code from a text message is no secret for long, and iOS offers it over the keyboard.
                    if kind == .code { TextField(prompt, text: $text).textContentType(.oneTimeCode) }
                    else if kind == .password { SecureField(prompt, text: $text).textContentType(.password) }
                    else { SecureField(prompt, text: $text) }
                }
                .tkFont(17).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(submit)
                .focused($focused)
                .accessibilityIdentifier("secretValue")
            }
            if text.isEmpty {
                Button("Paste") { text = Vault.clean(UIPasteboard.general.string ?? "") }.buttonStyle(PillButtonStyle())
            } else {
                Button { text = "" } label: { Image(ic: "close").icon(16).foregroundStyle(Color.faint).frame(width: 36, height: 44).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Clear")
            }
        }
        .fieldWell(focused: focused)
        .onChange(of: focused) { if focused { typing() } }
    }
}
