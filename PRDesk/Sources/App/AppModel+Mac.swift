import AppKit

/// The Mac's own parts of the model: the mouse's back and forward buttons, and Yab.
extension AppModel {
    /// A mouse's back and forward buttons move through the history like ⌘[ and ⌘].
    func installMouseMonitor() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] event in
            let button = event.buttonNumber
            guard button == 3 || button == 4 else { return event }
            MainActor.assumeIsolated {
                if button == 3 { self?.goBack() } else { self?.goForward() }
            }
            return nil
        }
    }

    /// Opens a GitHub link another app handed over, as a pasted one. Any other isn't passed on to the
    /// default browser, which may be the link router that sent it here.
    func openExternal(_ url: URL) {
        showWindow?()
        guard let link = ItemLink(url.absoluteString) else {
            linkError = "Not an issue or PR of \(ItemLink.repos.joined(separator: " or ")):\n\(url.absoluteString)"
            return
        }
        open(link)
    }

    /// Shows the issue or PR on the tab in front in Yab, bringing the window up.
    func showBrowserTab() {
        Task {
            do {
                guard let tab = try await YabFrontTab.read() else {
                    linkError = "Yab has no tab in front."
                    return
                }
                guard let link = ItemLink(tab.url) ?? ItemLink(pageTitle: tab.title) else {
                    linkError = "The tab in front in Yab isn't an issue or PR of \(SyncEngine.repo):\n\(tab.url)"
                    return
                }
                showWindow?()
                open(link)
            } catch {
                logger.error("Reading Yab's tab failed: \(error.localizedDescription, privacy: .public)")
                linkError = "Couldn't read Yab's tab in front: \(error.localizedDescription)"
            }
        }
    }

    /// Whether the code of these can be shown in Zed: of one PR, with a worktree for it set.
    func canOpenInZed(_ items: [Item]) -> Bool {
        !ReadingWorktree.setting.isEmpty && items.count == 1 && items[0].kind == .pullRequest && items[0].headCommit != nil
    }

    /// Shows a PR's code in Zed: at a place of the diff asked for, else where the diff on screen is
    /// being read, else the PR's head.
    func openInZed(_ item: Item, at place: CodePlace? = nil) {
        guard canOpenInZed([item]), !isOpeningInZed else { return NSSound.beep() }
        isOpeningInZed = true
        Task {
            defer { isOpeningInZed = false }
            do {
                let worktree = try ReadingWorktree(ReadingWorktree.setting)
                var target = place
                if target == nil { target = await placeInDiff?(item) }
                if target == nil { target = item.headCommit.map { CodePlace(commit: $0) } }
                guard let target else { return }
                try await withActivity("#\(item.number) → Zed") { step in
                    try await worktree.show(target, repo: item.repo, step: step)
                }
            } catch {
                logger.error("Opening in Zed failed: \(error.localizedDescription, privacy: .public)")
                zedError = error.localizedDescription
            }
        }
    }
}
