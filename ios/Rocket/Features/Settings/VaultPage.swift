import SwiftUI
import RocketCore

/// The vault: every password, key and sign-in Rocket has, by name. It fills itself from the boxes in the chat. A value is
/// never shown again: it can only be replaced or deleted.
struct VaultPage: View {
    @Environment(AppModel.self) private var model
    @State private var group = Vault.Group.all
    @State private var query = ""
    @State private var opened: VaultItem?
    @State private var adding = false

    var body: some View {
        let vault = model.buildComputer.vault
        RKForm {
            if vault.items.isEmpty {
                EmptyStateCard(icon: "lock", title: "Nothing in here yet",
                               text: "When Rocket needs a password or key, a box pops up in the chat. What you put in it is kept here for next time.")
            } else {
                RKSearch(prompt: "Search the vault", text: $query)
                groups(vault)
                list(vault.list(group, matching: query))
                RKFootnote("This fills itself: Rocket asks in the chat when it needs something. Nothing in here is shown again, and it’s kept out of your chats and GitHub.")
            }
        }
        .buttonStyle(.plain)
        .refreshable { await model.buildComputer.loadVault() }
        .pageHeader("Vault", leading: .back, action: .init(title: "Add") { adding = true })
        .task { await model.buildComputer.loadVault() }
        .onAppear { if LaunchOptions.first("settings-vault-item") { opened = vault.items.first } }
        .shortSheet(item: $opened) { VaultItemSheet(item: $0) }
        .shortSheet(isPresented: $adding) { AddToVaultSheet() }
    }

    private func groups(_ vault: Vault) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Vault.Group.allCases, id: \.self) { g in
                    Button { withAnimation(.snappy) { group = g } } label: { Text("\(g.rawValue) \(vault.count(g))").fixedSize() }
                        .buttonStyle(PillButtonStyle(prominent: g == group))
                        .accessibilityAddTraits(g == group ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -16)
    }

    @ViewBuilder private func list(_ items: [VaultItem]) -> some View {
        if items.isEmpty {
            PageNote(text: query.isEmpty ? "None of these yet." : "Nothing matches “\(query)”.").frame(height: 140)
        } else {
            RKGroup {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { RKDivider(inset: 70) }
                    Button { opened = item } label: { VaultRow(item: item) }.accessibilityIdentifier("vaultItem")
                }
            }
        }
    }
}

/// A sign-in goes by its website, with who signs in; a key by what it is, with the name Rocket uses.
private struct VaultRow: View {
    let item: VaultItem
    var body: some View {
        HStack(spacing: 14) {
            Group {
                if item.kind == .login { Text(item.letter).font(.system(size: 18, weight: .semibold)) } else { Image(ic: "lock").icon(22) }
            }
            .foregroundStyle(Color.ink).frame(width: 40, height: 40)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.ink.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).tkFont(17).foregroundStyle(Color.ink).lineLimit(1)
                Text(item.subtitle).tkFont(item.kind == .login ? 14.5 : 12.5, design: item.kind == .login ? .default : .monospaced)
                    .foregroundStyle(Color.soft).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Image(ic: "go").icon(16).foregroundStyle(Color.faint)
        }
        .padding(.horizontal, 16).padding(.vertical, 9).frame(minHeight: 60).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One entry: what Rocket calls it, a new value, or delete it.
private struct VaultItemSheet: View {
    let item: VaultItem
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var user = ""
    @State private var value = ""
    @State private var busy = false
    @State private var problem: String?
    @State private var confirming = false
    @FocusState private var naming: Bool

    var body: some View {
        let login = item.kind == .login
        RKForm {
            RKFacts([("Rocket uses it as", login ? "\(item.name)_…" : item.name), ("Website", login ? item.site : nil), ("Signs in as", login ? item.user : nil),
                     ("Saved", item.savedAt?.formatted(date: .abbreviated, time: .shortened))])
            TKCaps(login ? "New password" : "New value")
            VStack(spacing: 8) {
                if login {
                    TextField("User name or email", text: $user).tkFont(17).textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($naming).fieldWell(focused: naming)
                }
                SecretField(prompt: "Paste or type the new one", text: $value, kind: login ? .password : .key)
            }
            if let problem { QuietNote(text: problem) }
            VStack(spacing: 2) {
                Button { run { await model.replaceInVault(item, value: value, user: user) } } label: { if busy { ProgressView() } else { Text("Replace it") } }
                    .buttonStyle(AccentButtonStyle()).disabled(Vault.clean(value).isEmpty || busy).accessibilityIdentifier("replaceSecret")
                Button("Delete") { confirming = true }.buttonStyle(TextButtonStyle(tint: .bad)).disabled(busy).accessibilityIdentifier("deleteSecret")
            }
        }
        .pageHeader(item.label)
        .fitSheet()
        .onAppear { user = item.user ?? "" }
        .alert("Delete “\(item.label)”?", isPresented: $confirming) {
            Button("Delete", role: .destructive) { run { await model.deleteFromVault(item) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Rocket asks for it again when it needs it. An app that already has it inside keeps working.")
        }
    }

    private func run(_ action: @escaping () async -> String?) {
        busy = true; problem = nil
        Task {
            problem = await action()
            busy = false
            if problem == nil { dismiss() }
        }
    }
}

/// Adding one yourself. Never needed: Rocket asks when it needs something.
private struct AddToVaultSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var login = false
    @State private var label = ""
    @State private var site = ""
    @State private var user = ""
    @State private var value = ""
    @State private var busy = false
    @State private var problem: String?

    private var ready: Bool { !Vault.clean(value).isEmpty && !Vault.clean(login ? site : label).isEmpty && (!login || !Vault.clean(user).isEmpty) }

    var body: some View {
        RKForm {
            RKSegments(options: [(false, "Key or password"), (true, "Website sign-in")], selection: $login)
            VStack(spacing: 8) {
                if login {
                    TextField("Website", text: $site, prompt: Text(verbatim: "example.com")).tkFont(17).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().fieldWell()
                    TextField("User name or email", text: $user).tkFont(17).textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().fieldWell()
                } else {
                    TextField("What it is, like Weather key", text: $label).tkFont(17).fieldWell().accessibilityIdentifier("vaultLabel")
                }
                SecretField(prompt: login ? "Password" : "Paste or type it here", text: $value, kind: login ? .password : .key)
            }
            if let problem { QuietNote(text: problem) }
            Button(action: save) { if busy { ProgressView() } else { Text("Save securely") } }
                .buttonStyle(AccentButtonStyle()).disabled(!ready || busy).accessibilityIdentifier("addSecret")
        }
        .pageHeader("Add to the vault")
        .fitSheet()
    }

    private func save() {
        busy = true; problem = nil
        Task {
            problem = await model.addToVault(label: login ? site : label, value: value, login: login, user: user, site: site)
            busy = false
            if problem == nil { dismiss() }
        }
    }
}
