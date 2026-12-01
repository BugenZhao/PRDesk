import CoreGraphics

/// How the desk is laid out: a pure function of the window (its width and size class) and the
/// viewer's choices, so a window that changes at any time (rotation, multitasking, a resized
/// window) always lands on the layout it calls for, whatever came before.
///
/// The desk is always a split view, laid out as the system lays one out: the list is the
/// detail's sidebar, beside it in a wide window and floating over it in a narrower one, and in a
/// compact window (a phone) a page of its own that the detail is pushed over.
///
/// On an iPad the list can also be asked for the whole window wide: the same one column a phone
/// has, with room for every column. How many lines a row takes is a choice of its own. The split view is
/// told its width is compact for that, so it is the system's own collapsed form, and the choice
/// is kept for wide and for narrower windows apart.
struct DeskLayout: Equatable {
    /// The window's width; zero until it is measured.
    var width: CGFloat
    /// The list's width as laid out, which is the split view's to decide; zero until it is
    /// measured.
    var listWidth: CGFloat
    /// The window's horizontal size class is compact: the split view shows one column whatever
    /// is asked for.
    var isCompact: Bool
    /// The viewer's choice for this width: the list as a table the whole window wide.
    var prefersTable: Bool
    /// The viewer's choice of rows: two lines each, or one as on the Mac.
    var prefersTwoLines: Bool

    /// From here up the list stands beside the detail (an iPad mini on its side); narrower, the
    /// system floats it over the detail (an iPad mini upright).
    static let wideMinWidth: CGFloat = 900
    /// Keeps whether the sidebar beside the detail is shown.
    static let showsListKey = "showsList"
    /// Keep the choice of `prefersTable`, for wide windows and for narrower ones.
    static let tableWideKey = "table.wide"
    static let tableNarrowKey = "table.narrow"

    var isMeasured: Bool { width > 0 }
    var isWide: Bool { width >= Self.wideMinWidth }
    /// The list is a table the whole window wide (there is a choice only where the window isn't
    /// compact already).
    var isTable: Bool { !isCompact && prefersTable }
    /// The list is a page of its own, and the detail is pushed over it.
    var isListPage: Bool { isCompact || isTable }
    /// The list is a sidebar that floats over the detail rather than standing beside it.
    var listFloats: Bool { !isListPage && !isWide }

    /// The widest a held row's preview can be shown at its own size (`ItemPreview`): measured
    /// (iOS 27.2), the system's limit is 343 pt in a window that isn't compact, whatever the
    /// list's width (beside the detail, over it, or the whole window wide), and the window's
    /// width less 16.5 pt a side in a compact one (369 pt on a 402 pt phone).
    var previewMaxWidth: CGFloat { Self.previewMaxWidth(isCompact: isCompact, width: width) }

    static func previewMaxWidth(isCompact: Bool, width: CGFloat) -> CGFloat {
        isCompact ? width - 34 : 342
    }

    var density: RowDensity {
        RowDensity(listWidth: listWidth > 0 ? listWidth : (isListPage ? width : 460), prefersTwoLines: prefersTwoLines)
    }
}

/// Which of the Mac's columns a list this wide has room for, the title keeping the most of it:
/// the columns looked at least give way first, as the Mac's do when its window narrows.
struct RowDensity: Equatable {
    var listWidth: CGFloat
    var prefersTwoLines: Bool

    /// The widths the columns go by.
    private static let steps: [CGFloat] = [450, 640, 720, 800, 960]

    /// The width as far as the rows go by it: the widest step it reaches. A list being resized
    /// is made anew only as it passes one, not at every width on the way.
    static func step(_ width: CGFloat) -> CGFloat {
        width > 0 ? steps.last { $0 <= width } ?? 1 : 0
    }

    /// The title on its own line, the rest beneath it: by choice, and on a phone always, where
    /// one line has no room for both.
    var usesTwoLines: Bool { prefersTwoLines || !canUseOneLine }
    /// One line is there to choose.
    var canUseOneLine: Bool { listWidth >= 450 }
    var showsNumber: Bool { listWidth >= 640 }
    /// A column for the board's Area (one-line rows). Where there is none, its tag is before the
    /// title, in the place of the title's tags it stands for.
    var showsArea: Bool { listWidth >= 640 }
    var showsSize: Bool { listWidth >= 720 }
    /// A column for when the item was opened, beside the one for when it was last updated.
    /// Narrower, and in two-line rows, one column is whichever the list is sorted by.
    var showsAge: Bool { listWidth >= 800 }
    /// The author's login and marks beside the picture.
    var showsAuthorName: Bool { listWidth >= 960 }
    /// The board's Comment and the latest event in the title's column, where they fit.
    var showsNotes: Bool { listWidth >= 640 }
    /// Tags in full ("[Rust Frontend]" rather than "[RF]"): only where the author's name fits
    /// too (an iPad on its side, as a table). Narrower, the title needs the room more, an iPad
    /// mini's upright table included.
    var showsFullTags: Bool { showsAuthorName }
}
