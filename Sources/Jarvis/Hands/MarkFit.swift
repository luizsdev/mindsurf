import CoreGraphics

/// How large a mark around a piece of text may be.
enum MarkFit {
    /// Text recognition sometimes gives the box of a whole line for a few words of it. No text is wider than about
    /// one line height per letter, so a wider box is cut down around `point`.
    static func bounded(_ rect: CGRect, text: String, at point: CGPoint) -> CGRect {
        let widest = max(40, CGFloat(text.count) * rect.height * 0.9)
        guard rect.width > widest else { return rect }
        let x = min(max(point.x - widest / 2, rect.minX), rect.maxX - widest)
        return CGRect(x: x, y: rect.minY, width: widest, height: rect.height)
    }

    /// The line or lines under `point` that read almost like `text`. Fast recognition gets names slightly wrong:
    /// "r/swift" comes back as "rlswift", and an exact search then finds nothing.
    static func line(like text: String, at point: CGPoint, in lines: [(text: String, frame: CGRect)]) -> CGRect? {
        let wanted = letters(text)
        guard wanted.count >= 4 else { return nil }
        let near = lines.filter { $0.frame.insetBy(dx: -24, dy: -10).contains(point) }
            .min { abs($0.frame.midY - point.y) < abs($1.frame.midY - point.y) }
        guard let near else { return nil }
        let read = letters(near.text)
        guard !read.isEmpty else { return nil }
        let start = String(read.prefix(wanted.count))
        if WakeAndSTTManager.damerauLevenshtein(start, wanted) * 4 <= wanted.count {
            let share = CGFloat(start.count) / CGFloat(read.count)
            return CGRect(x: near.frame.minX, y: near.frame.minY, width: near.frame.width * share, height: near.frame.height)
        }
        // A long title runs over several lines.
        let parts = lines.filter {
            let part = letters($0.text)
            return part.count >= 4 && wanted.contains(part) && abs($0.frame.midY - point.y) <= near.frame.height * 4
                && $0.frame.minX < near.frame.maxX && $0.frame.maxX > near.frame.minX
        }
        guard parts.contains(where: { $0.frame == near.frame }),
              parts.reduce(0, { $0 + letters($1.text).count }) * 10 >= wanted.count * 6 else { return nil }
        return parts.dropFirst().reduce(parts[0].frame) { $0.union($1.frame) }
    }

    private static func letters(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// A mark whose text was not found keeps the planner's size, but not one far beyond the marks beside it.
    static func limited(_ size: CGSize, beside others: [CGSize]) -> CGSize {
        guard others.count >= 2, let w = others.map(\.width).max(), let h = others.map(\.height).max() else { return size }
        return CGSize(width: min(size.width, w * 1.3), height: min(size.height, h * 1.3))
    }
}

/// Side columns of a window, such as a site's navigation or a list of channels.
enum SideColumn {
    /// The column at a window's left or right edge that holds `point`. `holders` are the frames of the elements
    /// around the point, from the inside out.
    static func around(_ point: CGPoint, holders: [CGRect], window: CGRect) -> CGRect? {
        let found = holders.first {
            $0.contains(point) && $0.height >= window.height * 0.45 && $0.width <= window.width * 0.4
                && ($0.minX - window.minX <= 80 || window.maxX - $0.maxX <= 80)
        }
        if let found { return found }
        // Pages often do not say where their columns are.
        guard window.width >= 900, window.contains(point) else { return nil }
        let strip = window.width * 0.2
        if point.x < window.minX + strip { return CGRect(x: window.minX, y: window.minY, width: strip, height: window.height) }
        if point.x > window.maxX - strip { return CGRect(x: window.maxX - strip, y: window.minY, width: strip, height: window.height) }
        return nil
    }
}
