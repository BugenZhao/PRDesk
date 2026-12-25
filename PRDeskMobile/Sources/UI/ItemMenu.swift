import SwiftUI

/// What can be done with an item, as a menu: held on a row, and behind the detail's ••• button.
/// The same actions as the Mac's keys and row menu, through `AppModel.perform`.
///
/// In this order: where else the item is (a row of buttons at the menu's head: GitHub, its agent
/// session, its link to copy), what I make of it (read, and the board's pin, Status, Priority and
/// Area), the PR on GitHub (draft or ready, who's asked to review, its title), what it is tied to
/// (its linked PR, its author), then the bots,
/// again as a row of buttons. What doesn't apply to the item isn't there: a menu under a finger
/// has no room for what can't be chosen (the Mac's shows it dimmed, where its key is learned).
struct ItemMenu: View {
    let item: Item
    let model: AppModel
    /// Fetches the item again, where it is shown (the detail's).
    var refresh: (() -> Void)?
    /// Asks for a new title, where the menu can (the detail's).
    var rename: (() -> Void)?

    /// An emoji as a picture, in its own colors: a menu takes an image for a button's icon, and
    /// tints a template.
    static func picture(of emoji: String) -> UIImage {
        let text = emoji as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 19)]
        let size = text.size(withAttributes: attributes)
        return UIGraphicsImageRenderer(size: size).image { _ in text.draw(at: .zero, withAttributes: attributes) }
            .withRenderingMode(.alwaysOriginal)
    }

    var body: some View {
        let board = model.board(for: item)
        let isUnread = model.isUnread(item)

        ControlGroup {
            Button("GitHub", systemImage: "arrow.up.right") { model.perform(.openInBrowser, on: item.id) }
            if !model.sessionLinks(for: item).isEmpty {
                Button("Session", systemImage: "terminal") { model.perform(.openSession, on: item.id) }
            }
            Button("Copy Link", systemImage: "link") { model.perform(.copyLink, on: item.id) }
        }

        if let refresh {
            Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
        }

        Section {
            Button(isUnread ? "Mark as Read" : "Mark as Unread", systemImage: isUnread ? "envelope.open" : "envelope.badge") {
                model.perform(.toggleRead, on: item.id)
            }
            if model.isOnBoard(item) {
                let isPinned = board?.isPinned == true
                Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
                    model.perform(.togglePin, on: item.id)
                }
                let triage = model.triage(for: item)
                Menu("Status", systemImage: "square.stack") {
                    Toggle("Triage", isOn: Binding(
                        get: { model.listedTriage(for: item) == nil },
                        set: { _ in if let triage { model.perform(.triage(triage), on: item.id) } }
                    ))
                    ForEach(TriageStatus.settable, id: \.self) { status in
                        Toggle(isOn: Binding(
                            get: { model.listedTriage(for: item) == status },
                            set: { _ in if status != triage { model.perform(.triage(status), on: item.id) } }
                        )) {
                            Label(status.rawValue, systemImage: status.symbol)
                        }
                    }
                }
                Menu("Priority", systemImage: "exclamationmark") {
                    ForEach(Priority.allCases, id: \.self) { priority in
                        Toggle(isOn: Binding(
                            get: { board?.priorityValue == priority },
                            set: { _ in if board?.priorityValue != priority { model.perform(.priority(priority), on: item.id) } }
                        )) {
                            Label(priority.optionName, systemImage: priority.symbol)
                        }
                    }
                    Toggle("No Priority", isOn: Binding(
                        get: { board?.priorityValue == nil },
                        set: { _ in if board?.priorityValue != nil { model.perform(.priority(nil), on: item.id) } }
                    ))
                }
                Menu("Area", systemImage: "square.grid.2x2") {
                    ForEach(Area.allCases, id: \.self) { area in
                        Toggle(area.name, isOn: Binding(
                            get: { board?.areaValue == area },
                            set: { _ in if board?.areaValue != area { model.perform(.area(area), on: item.id) } }
                        ))
                    }
                    Toggle("No Area", isOn: Binding(
                        get: { board?.areaValue == nil },
                        set: { _ in if board?.areaValue != nil { model.perform(.area(nil), on: item.id) } }
                    ))
                }
                if model.canAddToDesk(item) {
                    Button("Add to Desk", systemImage: "plus") { model.perform(.addToDesk, on: item.id) }
                }
            }
        }

        // The PR on GitHub: draft or ready, who's asked to review, its title.
        Section {
            if let toggle = item.draftToggle {
                Button {
                    Task { await model.toggleDraft(item) }
                } label: {
                    Label { Text(toggle.title) } icon: { toggle.icon.image }
                }
            }
            if item.kind == .pullRequest, item.isOpen {
                Menu("Request Review", systemImage: "person.badge.plus") {
                    let _ = AvatarCache.shared.version
                    ForEach(model.reviewers.filter { model.canRequestReview(of: $0, on: item) }, id: \.self) { login in
                        Toggle(isOn: Binding(
                            get: { model.isReviewRequested(of: login, on: item) },
                            set: { _ in model.perform(.requestReview(login), on: item.id) }
                        )) {
                            Label {
                                Text(login)
                            } icon: {
                                if let avatar = AvatarCache.shared.menuAvatar(for: login) {
                                    Image(uiImage: avatar).renderingMode(.original)
                                } else {
                                    Image(systemName: "person.crop.circle")
                                }
                            }
                        }
                    }
                    Section {
                        Button("Other…") { model.perform(.askReviewer, on: item.id) }
                    }
                }
            }
            if let rename {
                Button("Rename…", systemImage: "pencil", action: rename)
            }
        }

        // What it is tied to.
        Section {
            if model.linkedPR(of: item) != nil {
                Button("Go to Linked PR", systemImage: "arrow.left.arrow.right") { model.perform(.openLinked, on: item.id) }
            }
            if item.author != nil {
                Button("Author's Profile", systemImage: "person.crop.circle") { model.perform(.openAuthorProfile, on: item.id) }
            }
        }

        Section("Grok Bot") {
            ControlGroup {
                ForEach(BotRequest.allCases.filter { model.canSend($0, for: item) }, id: \.self) { request in
                    Button {
                        model.perform(.sendToBot(request, withNote: true), on: item.id)
                    } label: {
                        Label { Text(request.title) } icon: { Image(uiImage: Self.picture(of: request.emoji)) }
                    }
                }
            }
        }
    }
}
