import SwiftUI

// Лампочка Vaulto с молнией — та же геометрия, что в иконке приложения и в Vaulto Note.
// В острове она появляется тихо: знаком в шапке и «загорается», когда выполнена цель дня.

/// Контур колбы в квадрате 18×18 (y вниз).
private struct BulbGlass: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 18
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + (18 - y) * k) }
        let cx: CGFloat = 9, cy: CGFloat = 11.2, r: CGFloat = 5.3
        let shoulder = 38 * CGFloat.pi / 180
        var path = Path()
        // Дуга по часовой (в y-вверх) от 218° до −38° — то есть через верх колбы.
        let start = p(cx + r * cos(218 * .pi / 180), cy + r * sin(218 * .pi / 180))
        path.move(to: start)
        path.addArc(center: p(cx, cy), radius: r * k, startAngle: .degrees(-218), endAngle: .degrees(38), clockwise: false)
        path.addCurve(to: p(cx + 2.2, 4.9), control1: p(cx + 2.9, 7.6), control2: p(cx + 2.2, 6.2))
        path.addLine(to: p(cx - 2.2, 4.9))
        path.addCurve(to: p(cx - r * cos(shoulder), cy - r * sin(shoulder)), control1: p(cx - 2.2, 6.2), control2: p(cx - 2.9, 7.6))
        return path
    }
}

private struct BulbBase: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 18
        return Path(roundedRect: CGRect(x: rect.minX + 6.75 * k, y: rect.minY + (18 - 5.0) * k, width: 4.5 * k, height: 3.4 * k),
                    cornerRadius: 1.8 * k)
    }
}

private struct BulbBolt: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 18
        let points: [(CGFloat, CGFloat)] = [(9.9, 15.0), (11.3, 14.6), (10.2, 12.4), (11.7, 12.3), (8.2, 7.6), (9.3, 10.9), (7.7, 11.0)]
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + point.0 * k, y: rect.minY + (18 - point.1) * k)
            index == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        path.closeSubpath()
        return path
    }
}

/// Лампочка бренда. `lit` — горит тёплым светом (цель дня выполнена).
struct BrandBulb: View {
    var size: CGFloat = 14
    var color: Color = Island.tertiary
    var lit = false

    private static let warm = Color(red: 1.0, green: 0.80, blue: 0.32)

    var body: some View {
        let tint = lit ? Self.warm : color
        ZStack {
            if lit {
                BulbGlass().fill(Self.warm.opacity(0.22))
            }
            BulbGlass().stroke(tint, style: StrokeStyle(lineWidth: max(1, size / 12), lineCap: .round, lineJoin: .round))
            BulbBase().fill(tint)
            BulbBolt().fill(tint)
        }
        .frame(width: size, height: size)
        .shadow(color: lit ? Self.warm.opacity(0.75) : .clear, radius: lit ? size / 5 : 0)
        .accessibilityLabel("Vaulto")
    }
}
