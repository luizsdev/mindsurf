import CoreGraphics
import Foundation

/// One pen line: press, follow the whole path, release.
enum Stroke {
    static let maxPoints = 80

    /// Nil unless every point is a finite pair and the line goes somewhere.
    static func points(_ raw: [[Double]]?) -> [CGPoint]? {
        guard let raw, (2...maxPoints).contains(raw.count) else { return nil }
        var out: [CGPoint] = []
        for pair in raw {
            guard pair.count == 2, pair[0].isFinite, pair[1].isFinite else { return nil }
            let p = CGPoint(x: pair[0], y: pair[1])
            if out.last != p { out.append(p) }
        }
        return out.count >= 2 ? out : nil
    }

    /// Curves through every point. A sharp turn, such as the tip of an ear, stays sharp.
    static func smooth(_ p: [CGPoint], spacing: CGFloat = 5) -> [CGPoint] {
        guard p.count > 2 else { return p.count == 2 ? [p[0]] + line(p[0], p[1], spacing) : p }
        let closed = hypot(p[0].x - p[p.count - 1].x, p[0].y - p[p.count - 1].y) < 1
        func neighbour(_ i: Int, _ step: Int) -> CGPoint {
            let j = i + step
            if p.indices.contains(j) { return p[j] }
            return closed ? (step < 0 ? p[p.count - 2] : p[1]) : p[i]
        }
        func tangent(_ i: Int) -> CGPoint {
            let a = neighbour(i, -1), b = p[i], c = neighbour(i, 1)
            let u = CGPoint(x: b.x - a.x, y: b.y - a.y), v = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let size = hypot(u.x, u.y) * hypot(v.x, v.y)
            guard size > 0, (u.x * v.x + u.y * v.y) / size > 0.3 else { return .zero }
            return CGPoint(x: (c.x - a.x) / 2, y: (c.y - a.y) / 2)
        }
        var out = [p[0]]
        for i in 0..<(p.count - 1) {
            let a = p[i], b = p[i + 1], m = tangent(i), n = tangent(i + 1)
            if m == .zero && n == .zero { out += line(a, b, spacing); continue }
            let steps = max(1, min(400, Int((hypot(b.x - a.x, b.y - a.y) / spacing).rounded(.up))))
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps), t2 = t * t, t3 = t2 * t
                let h0 = 2 * t3 - 3 * t2 + 1, h1 = t3 - 2 * t2 + t, h2 = 3 * t2 - 2 * t3, h3 = t3 - t2
                out.append(CGPoint(x: h0 * a.x + h1 * m.x + h2 * b.x + h3 * n.x,
                                   y: h0 * a.y + h1 * m.y + h2 * b.y + h3 * n.y))
            }
        }
        return out
    }

    private static func line(_ a: CGPoint, _ b: CGPoint, _ spacing: CGFloat) -> [CGPoint] {
        let steps = max(1, min(400, Int((hypot(b.x - a.x, b.y - a.y) / spacing).rounded(.up))))
        return (1...steps).map { s in
            let t = CGFloat(s) / CGFloat(steps)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }
    }
}

/// Drawing surfaces. Their clicks land on one big unlabeled area, so nothing can confirm them.
enum DrawingSurface {
    static let names = ["excalidraw", "tldraw", "figma", "freeform", "photoshop", "illustrator", "sketchbook", "canva",
                        "miro", "jspaint", "krita", "procreate", "affinity"]

    static func matches(app: String, title: String, document: String?) -> Bool {
        let place = [app, title, document.flatMap { URL(string: $0)?.host } ?? ""].map { $0.lowercased() }
        return names.contains { name in place.contains { text in
            text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains { $0 == name }
        } }
    }

    /// A line planned over one app must not land in another that came to the front since, unless that one is for drawing.
    static func mayDraw(in owner: pid_t, planned: pid_t?, isDrawingApp: Bool) -> Bool {
        guard let planned, planned > 0 else { return true }
        return owner == planned || isDrawingApp
    }

    /// The freehand tool's own shortcut, where it is known.
    static func penKey(title: String, document: String?) -> String? {
        if matches(app: "", title: title, document: document) {
            let text = (title + " " + (document.flatMap { URL(string: $0)?.host } ?? "")).lowercased()
            if text.contains("excalidraw") { return "p" }
            if text.contains("tldraw") { return "d" }
        }
        return nil
    }
}

/// When marks on the screen stay and when they go.
enum MarkPolicy {
    /// A refused press, or one still waiting for a yes, changed nothing: what the marks point at is still there.
    static func goesAfterPress(failed: Bool, waiting: Bool) -> Bool { !failed && !waiting }

    /// Marks planned over one app are not drawn over another that came to the front since.
    static func mayDraw(planned: pid_t?, front: pid_t?, own: pid_t) -> Bool {
        guard let planned, planned > 0, let front, front > 0, front != own else { return true }
        return planned == front
    }

    static let stoppedWithMarks = "The marks are on the screen. I stopped there because my next step didn't work."
}

/// Mindsurf's own marks on the screen, never the contents of an app.
enum ScreenMarks {
    static func clearRequested(_ text: String) -> Bool {
        guard !LiveSpeech.hasNegation(text), !text.contains(where: \.isNewline) else { return false }
        let words = LiveSpeech.words(text)
        guard words.count <= 14 else { return false }
        let set = Set(words)
        let verbs: Set<String> = ["clean", "clear", "remove", "erase", "delete", "hide", "wipe", "rid", "undraw",
                                  "limpa", "limpe", "limpar", "apaga", "apague", "apagar", "tira", "tire", "tirar", "remove", "remova", "some"]
        let marks: Set<String> = ["mess", "drawing", "drawings", "circle", "circles", "mark", "marks", "annotation", "annotations", "box", "boxes",
                                  "arrow", "arrows", "highlight", "highlights", "screen", "scribbles",
                                  "bagunça", "desenho", "desenhos", "círculo", "círculos", "circulo", "circulos", "marcas", "marcações",
                                  "setas", "rabisco", "rabiscos", "tela"]
        let elsewhere: Set<String> = ["canvas", "excalidraw", "whiteboard", "board", "file", "files", "tab", "tabs", "window", "windows",
                                      "search", "text", "message", "email", "history", "then", "and", "arquivo", "aba", "abas", "janela", "quadro", "e"]
        return !set.isDisjoint(with: verbs) && !set.isDisjoint(with: marks) && set.isDisjoint(with: elsewhere)
    }

    /// Marks fade by themselves unless the person asked to keep them.
    static func keepRequested(_ text: String) -> Bool {
        let line = " " + LiveSpeech.words(text).joined(separator: " ") + " "
        return [" keep ", " leave it ", " leave them ", " don't remove ", " don't erase ", " until i ", " permanently ",
                " deixa ", " mantém ", " mantenha ", " não apaga ", " até eu "].contains(where: line.contains)
    }
}
