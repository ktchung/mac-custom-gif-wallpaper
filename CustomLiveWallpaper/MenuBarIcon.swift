import AppKit

enum MenuBarIcon {
    static func make() -> NSImage {
        let image = NSImage(
            size: NSSize(width: 18, height: 18),
            flipped: false
        ) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }

            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.2)
            context.setLineCap(.round)
            context.setLineJoin(.round)

            // Staggered wallpaper frames echo the full-color application icon.
            strokeRoundedFrame(
                CGRect(x: 6.1, y: 5.1, width: 9.2, height: 9.4),
                radius: 1.9,
                alpha: 0.55,
                in: context
            )
            strokeRoundedFrame(
                CGRect(x: 3.9, y: 3.7, width: 9.8, height: 10.2),
                radius: 2,
                alpha: 0.72,
                in: context
            )
            strokeRoundedFrame(
                CGRect(x: 1.7, y: 2.2, width: 10.4, height: 10.8),
                radius: 2.1,
                alpha: 1,
                in: context
            )

            // A flowing aurora line distinguishes the icon from a generic stack.
            context.setAlpha(1)
            context.setLineWidth(1.25)
            context.beginPath()
            context.move(to: CGPoint(x: 3.2, y: 9.7))
            context.addCurve(
                to: CGPoint(x: 10.5, y: 6.1),
                control1: CGPoint(x: 5.2, y: 11.4),
                control2: CGPoint(x: 7.4, y: 4.2)
            )
            context.strokePath()

            return true
        }

        image.isTemplate = true
        return image
    }

    private static func strokeRoundedFrame(
        _ rect: CGRect,
        radius: CGFloat,
        alpha: CGFloat,
        in context: CGContext
    ) {
        context.setAlpha(alpha)
        context.addPath(
            CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
        )
        context.strokePath()
    }
}
