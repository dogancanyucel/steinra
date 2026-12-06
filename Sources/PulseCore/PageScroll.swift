/// How far a page may be scrolled (T51 Windows main window): never above its top, never so far that its end rises
/// above the window's bottom. A page that grew shorter while scrolled (Settings' language list closing after a pick
/// near its end) is brought back by the same rule, or it showed only empty glass.
public enum PageScroll {
    public static func clamped(_ y: Double, content: Double, view: Double) -> Double {
        min(max(y, 0), max(0, content - view))
    }
}
