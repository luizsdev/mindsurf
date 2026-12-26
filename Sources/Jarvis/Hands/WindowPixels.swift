import CoreGraphics

/// Brightness of every pixel of one window. A calculator's display or a counter is too small for the whole-screen
/// check and too far from the button for the check around the click.
struct WindowPixels: Sendable {
    /// Global top-left rectangle the pixels cover.
    let frame: CGRect
    let width: Int
    let height: Int
    let luma: [UInt8]

    /// True when something as large as a letter changed. Off the clicked row, anything >= 6×5 pt counts.
    /// On the clicked row, a tight box around `click` and `oldCursor` is skipped; only a localized badge/counter
    /// (width 6...85 pt, height >= 5 pt) counts so a full-row hover bar never masquerades as progress.
    func changed(to now: WindowPixels, click: CGPoint, oldCursor: CGPoint?) -> Bool {
        guard width > 0, height > 0, frame == now.frame, width == now.width, height == now.height,
              luma.count == width * height, now.luma.count == luma.count else { return false }
        let sx = frame.width / CGFloat(width), sy = frame.height / CGFloat(height)
        var count = 0, minX = Int.max, maxX = -1, minY = Int.max, maxY = -1
        var rowCount = 0, rowMinX = Int.max, rowMaxX = -1, rowMinY = Int.max, rowMaxY = -1
        for y in 0..<height {
            let py = frame.minY + (CGFloat(y) + 0.5) * sy
            let onClickRow = abs(py - click.y) <= 28
            let nearCursorRow = oldCursor.map { abs(py - $0.y) <= 32 } ?? false
            for x in 0..<width {
                let i = y * width + x
                guard abs(Int(luma[i]) - Int(now.luma[i])) >= 40 else { continue }
                let px = frame.minX + (CGFloat(x) + 0.5) * sx
                if nearCursorRow, let oldCursor, abs(px - oldCursor.x) <= 32 { continue }
                if onClickRow {
                    if abs(px - click.x) <= 36 { continue }
                    rowCount += 1
                    rowMinX = min(rowMinX, x); rowMaxX = max(rowMaxX, x)
                    rowMinY = min(rowMinY, y); rowMaxY = max(rowMaxY, y)
                } else {
                    count += 1
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        let offRowChanged = count >= 10 && CGFloat(maxX - minX + 1) * sx >= 6 && CGFloat(maxY - minY + 1) * sy >= 5
        let rowSpanW = rowCount > 0 ? CGFloat(rowMaxX - rowMinX + 1) * sx : 0
        let rowSpanH = rowCount > 0 ? CGFloat(rowMaxY - rowMinY + 1) * sy : 0
        let inlineChanged = rowCount >= 10 && rowSpanW >= 6 && rowSpanW <= 85 && rowSpanH >= 5
        return offRowChanged || inlineChanged
    }
}
