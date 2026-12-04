import Observation
import UIKit

/// GitHub avatars as images, kept in memory; the data comes from `AvatarStore`. The same API as
/// the Mac's, so shared views (`AvatarView`, `BadgeIcons`) show them alike.
@MainActor
@Observable
final class AvatarCache {
    static let shared = AvatarCache()

    /// Bumped whenever an image finishes loading, so views showing avatars can redraw.
    private(set) var version = 0

    @ObservationIgnored private var images: [String: UIImage] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var isBumpScheduled = false

    /// Returns the avatar if loaded; otherwise starts loading it and returns nil.
    func image(for login: String) -> UIImage? {
        let key = login.lowercased()
        if let image = images[key] { return image }
        guard !loading.contains(key) else { return nil }
        loading.insert(key)
        Task {
            if let data = await AvatarStore.data(for: key), let image = UIImage(data: data) {
                images[key] = image
                scheduleVersionBump()
            }
            loading.remove(key)
        }
        return nil
    }

    @ObservationIgnored private var menuAvatars: [String: UIImage] = [:]

    /// The avatar as a menu item's image: a circle at the size of a menu's symbols, drawn in its
    /// own colors (a menu draws other images as templates). Nil until loaded, as `image(for:)`.
    func menuAvatar(for login: String) -> UIImage? {
        let key = login.lowercased()
        if let image = menuAvatars[key] { return image }
        guard let source = image(for: key) else { return nil }
        let side: CGFloat = 22
        let rect = CGRect(x: 0, y: 0, width: side, height: side)
        let image = UIGraphicsImageRenderer(size: rect.size).image { _ in
            UIBezierPath(ovalIn: rect).addClip()
            source.draw(in: rect)
        }.withRenderingMode(.alwaysOriginal)
        menuAvatars[key] = image
        return image
    }

    /// A list's worth of avatars arrives at once; redraw once per batch.
    private func scheduleVersionBump() {
        guard !isBumpScheduled else { return }
        isBumpScheduled = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            isBumpScheduled = false
            version += 1
        }
    }
}

