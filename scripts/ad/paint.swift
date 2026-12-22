import AppKit

/// Paints the app's mark the way SurfView layers it.
@MainActor func paint(_ c: CGContext, _ shape: SurfRibbon.Shape, _ cloud: CGImage, scale: CGFloat) {
    func side(_ s: SurfRibbon.Side, _: Bool) {
        c.setLineJoin(.round); c.setLineCap(.butt); c.setStrokeColor(.white); c.setLineWidth(4); c.addPath(s.edge); c.strokePath()
        c.setFillColor(.white); c.addPath(s.body); c.fillPath(); c.setLineCap(.round)
        for i in (0..<SurfRibbon.shades).reversed() { c.setStrokeColor(SurfColor.line(glow: shape.glow)); c.setLineWidth(1); c.addPath(s.lines[i]); c.strokePath() }
        c.setStrokeColor(.white); c.setFillColor(SurfColor.spark(0.5 + 0.5 * shape.glow)); c.setLineWidth(0.5); c.addPath(s.sparks); c.drawPath(using: .fillStroke)
    }
    if shape.glow > 0.01 {
        let r = SurfRibbon.halo, light = CGGradient(colorsSpace: nil, colors: SurfColor.halo as CFArray, locations: [0, 0.55, 1])!
        c.saveGState(); c.setAlpha(shape.glow); c.translateBy(x: r.midX, y: r.midY); c.scaleBy(x: r.width / 2, y: r.height / 2)
        c.drawRadialGradient(light, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: []); c.restoreGState()
    }
    side(shape.back, false)
    c.saveGState(); c.translateBy(x: shape.cloud.x, y: shape.cloud.y); c.rotate(by: shape.cloudTilt); c.scaleBy(x: shape.cloudScale, y: -shape.cloudScale)
    let w = CGFloat(cloud.width)/scale, h = CGFloat(cloud.height)/scale
    c.draw(cloud, in: CGRect(x: -w/2, y: -h/2, width: w, height: h)); c.restoreGState()
    side(shape.front, true)
}
