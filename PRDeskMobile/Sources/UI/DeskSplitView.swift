import UIKit

/// The desk's split view as UIKit has it: what SwiftUI doesn't say of it.
@MainActor
extension UISplitViewController {
    static var desk: UISplitViewController? {
        UIApplication.shared.connectedScenes.lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .compactMap(first(in:)).first
    }

    private static func first(in controller: UIViewController) -> UISplitViewController? {
        controller as? UISplitViewController ?? controller.children.lazy.compactMap(first(in:)).first
    }

    /// The list's navigation: in one column the only one, with the detail pushed on it.
    var listNavigation: UINavigationController? {
        isCollapsed
            ? children.lazy.compactMap { $0 as? UINavigationController }.first
            : navigation(of: .primary)
    }

    var detailNavigation: UINavigationController? { navigation(of: .secondary) }

    private func navigation(of column: Column) -> UINavigationController? {
        viewController(for: column).flatMap { ($0 as? UINavigationController) ?? $0.navigationController }
    }

    /// The column with the list in it, if it is on screen and nothing is over the list.
    var listColumn: UIView? {
        guard let list = listNavigation, list.viewControllers.count == 1,
              let view = list.viewIfLoaded, view.window != nil else { return nil }
        return view.superview
    }

    /// One column, and the list is what it shows.
    var showsListAlone: Bool { isCollapsed && listColumn != nil }
}
