import AppKit
import SwiftUI

/// What tells a test copy (any debug build, or any build with another bundle id) from the
/// installed app: it shows the same items in the same window, and what is done in it may not
/// reach GitHub. Nothing here takes up room, so a test copy is laid out as the app is.
enum TestCopy {
    static let isOne: Bool = {
        #if DEBUG
            true
        #else
            Bundle.main.bundleIdentifier != "com.bugenzhao.PRDesk"
        #endif
    }()

    static let color = Color(red: 1, green: 0.58, blue: 0)

    /// The window's title.
    static var title: String { isOne ? "TEST COPY" : "PR Desk" }

    /// What the copy does otherwise than the app, as launched.
    static let facts: String = {
        var facts: [String] = []
        facts.append(isDryRun ? "nothing is sent to GitHub" : "WRITES TO GITHUB FOR REAL")
        #if DEBUG
            if UserDefaults.standard.bool(forKey: "PRDeskNoSync") { facts.append("no sync") }
            if UserDefaults.standard.bool(forKey: "PRDeskCompanion") { facts.append("companion") }
        #endif
        facts.append(hasOwnDatabase ? "its own database" : "the app's database")
        return facts.joined(separator: " · ")
    }()

    static let isDryRun: Bool = {
        #if DEBUG
            UserDefaults.standard.bool(forKey: "PRDeskDryRunWrites")
        #else
            false
        #endif
    }()

    /// Launched with a home of its own (`CFFIXED_USER_HOME`), where its database is.
    private static let hasOwnDatabase = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil

    /// The icon in the Dock and the app switcher, with a band across it.
    @MainActor
    static func markIcon() {
        guard isOne, let icon = NSApp.applicationIconImage else { return }
        NSApp.applicationIconImage = NSImage(size: NSSize(width: 256, height: 256), flipped: false) { rect in
            icon.draw(in: rect)
            let band = NSRect(x: 0, y: 48, width: rect.width, height: 80)
            NSColor(color).setFill()
            NSBezierPath(roundedRect: band, xRadius: 16, yRadius: 16).fill()
            let text = NSAttributedString(string: "TEST", attributes: [
                .font: NSFont.systemFont(ofSize: 64, weight: .heavy), .foregroundColor: NSColor.black, .kern: 6,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: band.midX - size.width / 2, y: band.midY - size.height / 2))
            return true
        }
    }
}

/// A frame around a test copy's window, over everything in it and in nothing's way.
struct TestCopyFrame: View {
    var body: some View {
        if TestCopy.isOne {
            Rectangle()
                .strokeBorder(TestCopy.color, lineWidth: 5)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// At the start of a test copy's status bar.
struct TestCopyLabel: View {
    var body: some View {
        if TestCopy.isOne {
            Text("\(Text("TEST COPY").fontWeight(.heavy))  \(TestCopy.facts)")
                .fontWeight(.semibold)
                .foregroundStyle(.black)
                .layoutPriority(1)
        }
    }
}
