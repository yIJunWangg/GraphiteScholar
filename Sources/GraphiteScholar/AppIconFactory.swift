import AppKit

enum AppIconFactory {
    static func makeIcon(size: CGFloat = 512) -> NSImage {
        let image = NSImage(size: CGSize(width: size, height: size))
        image.lockFocus()
        defer { image.unlockFocus() }

        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let radius = size * 0.18
        let background = NSBezierPath(roundedRect: rect.insetBy(dx: size * 0.04, dy: size * 0.04), xRadius: radius, yRadius: radius)
        NSColor(calibratedRed: 0.07, green: 0.085, blue: 0.10, alpha: 1).setFill()
        background.fill()

        NSColor(calibratedWhite: 1, alpha: 0.10).setStroke()
        background.lineWidth = size * 0.012
        background.stroke()

        let gridColor = NSColor(calibratedWhite: 1, alpha: 0.12)
        gridColor.setStroke()
        for index in 0..<5 {
            let y = size * (0.30 + CGFloat(index) * 0.10)
            let line = NSBezierPath()
            line.move(to: CGPoint(x: size * 0.18, y: y))
            line.line(to: CGPoint(x: size * 0.82, y: y))
            line.lineWidth = 1.5
            line.stroke()
        }

        let path = NSBezierPath()
        path.move(to: CGPoint(x: size * 0.22, y: size * 0.33))
        path.line(to: CGPoint(x: size * 0.38, y: size * 0.54))
        path.line(to: CGPoint(x: size * 0.54, y: size * 0.45))
        path.line(to: CGPoint(x: size * 0.76, y: size * 0.70))
        NSColor(calibratedRed: 0.0, green: 0.82, blue: 0.92, alpha: 1).setStroke()
        path.lineWidth = size * 0.055
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()

        let nodes = [
            CGPoint(x: size * 0.22, y: size * 0.33),
            CGPoint(x: size * 0.38, y: size * 0.54),
            CGPoint(x: size * 0.54, y: size * 0.45),
            CGPoint(x: size * 0.76, y: size * 0.70)
        ]
        for (index, point) in nodes.enumerated() {
            let nodeRect = CGRect(
                x: point.x - size * 0.055,
                y: point.y - size * 0.055,
                width: size * 0.11,
                height: size * 0.11
            )
            (index == 3
             ? NSColor(calibratedRed: 0.68, green: 0.95, blue: 0.39, alpha: 1)
             : NSColor(calibratedRed: 0.0, green: 0.82, blue: 0.92, alpha: 1)).setFill()
            NSBezierPath(ovalIn: nodeRect).fill()
        }

        return image
    }
}
