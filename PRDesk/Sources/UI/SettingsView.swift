import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") {
                TokenSettingsView()
            }
            Tab("Affiliations", systemImage: "person.2") {
                AffiliationSettingsView()
            }
            Tab("Grok Bot", systemImage: "paperplane") {
                GrokBotSettingsView()
            }
        }
        .frame(width: 520)
    }
}

private extension View {
    func settingsPage() -> some View { modifier(SettingsPage()) }
}

/// A grouped form as tall as its content, so the window grows and shrinks with each tab as in
/// classic Settings windows, up to a cap past which the form scrolls.
private struct SettingsPage: ViewModifier {
    private static let maxHeight: CGFloat = 640
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // The top inset is the toolbar's, which the window adds on its own.
                geometry.contentSize.height + geometry.contentInsets.bottom
            } action: { _, height in
                self.height = height
            }
            .frame(height: height.map { min($0, Self.maxHeight) })
    }
}

private struct TokenSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var token = ""
    /// The same setting as `PRDeskApp`'s, which inserts the menu bar extra.
    @AppStorage("showsMenuBarExtra") private var showsMenuBarExtra = true
    @AppStorage(ReadingWorktree.settingKey) private var readingWorktree = ""
    /// Loaded in `.task`: a keychain read is too slow to repeat on every view rebuild.
    @State private var hasSavedToken = false

    var body: some View {
        Form {
            Section {
                VersionRow()
            }

            Section {
                @Bindable var model = model
                Picker("Sync every", selection: $model.syncInterval) {
                    ForEach(AppModel.syncIntervals, id: \.self) { seconds in
                        Text(seconds < 60 ? "\(seconds) seconds" : seconds == 60 ? "1 minute" : "\(seconds / 60) minutes").tag(seconds)
                    }
                }
                OtherDevicesRow()
            } header: {
                Text("Sync")
            } footer: {
                Text("Each round costs a few of GitHub's 5,000 hourly API points; the triage board is read at most every 3 minutes. ⌘R syncs everything at once. What you change here and on your iPad or iPhone, the others fetch within seconds, told through iCloud.")
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("Worktree", text: $readingWorktree, prompt: Text(verbatim: "ssh://host/path/to/vllm-read"))
                    .autocorrectionDisabled()
            } header: {
                Text("Open in Zed")
            } footer: {
                Text("A git worktree for reading alone, here or on a host Zed opens over ssh: z puts it on the PR's commit and shows the line being read. Make it once, in a clone of vLLM there: git worktree add --detach --lock ../vllm-read origin/main")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                Button("Reset Columns") {
                    NotificationCenter.default.post(name: .resetItemTableColumns, object: nil)
                }
            } header: {
                Text("List")
            } footer: {
                Text("Puts the list's columns back in their first order and widths.")
                    .foregroundStyle(.secondary)
            }

            ReviewersSection()

            Section {
                Toggle("Show in menu bar", isOn: $showsMenuBarExtra)
            } header: {
                Text("Menu bar")
            } footer: {
                Text("The unread inbox count, with a menu of the items you are working on.")
                    .foregroundStyle(.secondary)
            }

            Section {
                SecureField("Personal access token", text: $token)
                HStack {
                    Button("Save") {
                        hasSavedToken = Keychain.saveToken(token.trimmingCharacters(in: .whitespacesAndNewlines))
                        token = ""
                    }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Remove") {
                        Keychain.deleteToken()
                        hasSavedToken = false
                    }
                    .disabled(!hasSavedToken)
                }
            } header: {
                Text("GitHub token")
            } footer: {
                Text(hasSavedToken
                    ? "Using the saved token. Changes take effect after relaunching."
                    : "No saved token; using `gh auth token`.")
                    .foregroundStyle(.secondary)
            }
        }
        .settingsPage()
        .task { hasSavedToken = Keychain.readToken() != nil }
    }
}

private struct GrokBotSettingsView: View {
    var body: some View {
        Form {
            BotHookSection(fallback: "e, f, d and r in the list send the selected items (merging asks first); a bot needs its webhook for them.")
        }
        .settingsPage()
    }
}

private struct AffiliationSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var login = ""
    @State private var org = Org.inferact
    @State private var include = true
    @State private var selection: OrgOverride.ID?
    @State private var isRefreshing = false
    @AppStorage(BadgeShare.repositoryKey) private var badgesRepository = ""

    var body: some View {
        let affiliations = model.affiliations
        Form {
            Section {
                Table(affiliations.overrides, selection: $selection) {
                    TableColumn("User", value: \.login)
                    TableColumn("Organization") { Text($0.org.displayName) }
                    TableColumn("Badge") { Text($0.include ? "Shown" : "Hidden") }
                }
                .frame(height: 160)
                HStack {
                    TextField("GitHub login", text: $login, prompt: Text("GitHub login"))
                        .labelsHidden()
                        .frame(width: 140)
                    Picker("Organization", selection: $org) {
                        ForEach(Org.allCases) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    Picker("Badge", selection: $include) {
                        Text("Show").tag(true)
                        Text("Hide").tag(false)
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button("Add") {
                        model.setOverride(OrgOverride(login: login.trimmingCharacters(in: .whitespaces).lowercased(), org: org, include: include))
                        login = ""
                    }
                    .disabled(login.trimmingCharacters(in: .whitespaces).isEmpty)
                    Spacer()
                    Button("Remove", systemImage: "minus") {
                        if let override = affiliations.overrides.first(where: { $0.id == selection }) {
                            model.removeOverride(override)
                        }
                    }
                    .labelStyle(.iconOnly)
                    .disabled(selection == nil)
                }
            } header: {
                Text("Manual affiliations")
            } footer: {
                Text("Manual entries win over everything inferred below.")
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("vLLM committers", value: "\(affiliations.committers.count) from committers.md, \(affiliations.codeOwners.count) code owners")
                LabeledContent("vLLM members", value: "\(affiliations.members[.vllm]?.count ?? 0) in vllm-project, \(affiliations.collaborators.count) collaborators")
                ForEach([Org.inferact, .redhat, .nvidia]) { org in
                    LabeledContent(org.displayName, value: "\(affiliations.members[org]?.count ?? 0) members")
                }
                LabeledContent("llm-d", value: "\(affiliations.llmdMaintainers.count) maintainers, \(affiliations.members[.llmd]?.count ?? 0) members")
                LabeledContent("User profiles", value: "\(affiliations.users.count) fetched")
                HStack {
                    Spacer()
                    if isRefreshing { ProgressView().controlSize(.small) }
                    Button("Refresh Now") {
                        isRefreshing = true
                        Task {
                            await model.refreshAffiliations(force: true)
                            isRefreshing = false
                        }
                    }
                    .disabled(isRefreshing)
                }
            } header: {
                Text("Inferred from public data")
            } footer: {
                Text("Also matched: profile company, the first org mentioned in the bio (@mistralai), the public profile email, commit email domains, and username suffixes or prefixes such as -redhat or amd-. Code owners in CODEOWNERS get the full vLLM badge like committers; vLLM members and collaborators (triage access or more) who are neither get a gray one; filter with org:committer, org:member, or org:vllm for both. llm-d's badge comes from its MAINTAINERS.md, OWNERS and CODEOWNERS files and its org members; filter with org:llm-d.")
                    .foregroundStyle(.secondary)
            }

            Section {
                TextField("Repository", text: $badgesRepository, prompt: Text("owner/name"))
                    .autocorrectionDisabled()
                    .onSubmit { Task { await model.shareBadges(soon: true) } }
                LabeledContent("Status") {
                    HStack {
                        BadgeShareStatus(state: model.badgeShareState, verb: "Published")
                        Button("Publish Now") { Task { await model.shareBadges(soon: true) } }
                            .disabled(BadgeShare.place == nil)
                    }
                }
            } header: {
                Text("On the iPad and iPhone")
            } footer: {
                Text("A private repository of yours. Everything on this page is written to \(BadgeShare.directory)/\(BadgeShare.fileName) there when it changes (at most every three hours; at once for a badge set by hand or Publish Now), and PR Desk on an iPad or iPhone set to the same repository shows these badges instead of working out its own. The file names members of private organizations, so a public repository is refused.")
                    .foregroundStyle(.secondary)
            }

            Section {
                @Bindable var model = model
                Stepper(value: $model.mergedThreshold, in: 1 ... 500) {
                    LabeledContent("Regular contributor", value: "\(model.mergedThreshold)+ merged PRs")
                }
            } header: {
                Text("Contributors")
            } footer: {
                Text("Regular contributors without an affiliation badge get a seal; authors with nothing merged yet and no affiliation have their name in italics. Counts refresh weekly, or daily for first-timers. Filter with merged:>=N, is:regular or is:first.")
                    .foregroundStyle(.secondary)
            }
        }
        .settingsPage()
    }
}

