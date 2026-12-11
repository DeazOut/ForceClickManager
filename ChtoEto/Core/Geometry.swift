import CoreGraphics

/// Перевод координат Accessibility (начало — левый верхний угол основного экрана, ось Y вниз)
/// в координаты AppKit (левый нижний угол основного экрана, ось Y вверх). Работает для всех мониторов.
enum CoordinateConverter {
    static func cocoaPoint(fromAX p: CGPoint, primaryScreenHeight h: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: h - p.y)
    }

    static func axPoint(fromCocoa p: CGPoint, primaryScreenHeight h: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: h - p.y)
    }

    static func cocoaRect(fromAX r: CGRect, primaryScreenHeight h: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}

/// Где поставить карточку относительно слова, чтобы она целиком поместилась на экране.
enum CardPlacement {
    static let margin: CGFloat = 8

    /// Все прямоугольники — в координатах AppKit.
    static func frame(size: CGSize, anchor: CGRect, visible: CGRect, gap: CGFloat = 6) -> CGRect {
        var x = anchor.minX
        // Под словом
        var y = anchor.minY - gap - size.height
        if y < visible.minY + margin {
            // Над словом
            y = anchor.maxY + gap
            if y + size.height > visible.maxY - margin {
                // Не помещается ни сверху, ни снизу — прижимаем к краю экрана.
                y = visible.maxY - margin - size.height
            }
        }
        x = min(x, visible.maxX - margin - size.width)
        x = max(x, visible.minX + margin)
        y = max(y, visible.minY + margin)
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }
}

/// Одно физическое сильное нажатие = ровно один вызов.
struct ForceClickDetector {
    private(set) var fired = false
    private var lastFire: Double = -1_000
    let minInterval: Double

    init(minInterval: Double = 0.35) { self.minInterval = minInterval }

    /// stage: 0 — нет нажатия, 1 — обычный клик, 2 — сильное нажатие.
    mutating func pressure(stage: Int, time: Double) -> Bool {
        if stage >= 2 {
            guard !fired else { return false }
            fired = true
            guard time - lastFire >= minInterval else { return false }
            lastFire = time
            return true
        }
        if stage <= 0 { fired = false }
        return false
    }

    mutating func mouseUp() { fired = false }
}
