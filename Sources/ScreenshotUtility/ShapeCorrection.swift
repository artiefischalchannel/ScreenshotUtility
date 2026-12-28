import Foundation
import CoreGraphics

/// Corrections are a rendering choice. Keep the original pointer samples in the
/// screenshot so the user can always turn a corrected stroke back to freehand.
enum ShapeCorrection: Int, Codable, CaseIterable, Sendable {
    case freehand, light, smooth, balanced, strong, maximum

    var label: String { ["Freehand", "Light", "Smooth", "Balanced", "Strong", "Maximum"][rawValue] }

    func path(_ points: [CGPoint], allowLoop: Bool = true) -> CGPath {
        if self == .freehand {
            let path = CGMutablePath()
            if let first = points.first {
                path.move(to: first)
                for point in points.dropFirst() { path.addLine(to: point) }
                if points.count == 1 { path.addLine(to: first) }
            }
            return path
        }
        return Markup.inkPath(adjusted(points, allowLoop: allowLoop))
    }

    func adjusted(_ points: [CGPoint], allowLoop: Bool = true) -> [CGPoint] {
        guard self != .freehand, points.count > 2, let start = points.first, let end = points.last else { return points }
        // Sample by distance so a slow curve and a quick one get the same filtering.
        let samples = Self.resample(points)
        guard samples.count > 4 else { return points }
        let radius = [0, 2, 3, 5, 8, 12][rawValue]
        let amount: CGFloat = [0, 0.05, 0.20, 0.48, 0.78, 0.96][rawValue]
        let filtered = samples.indices.map { i -> CGPoint in
            let reach = min(radius, i, samples.count - i - 1)
            if reach == 0 { return samples[i] }
            let a = samples[i-reach], b = samples[i], c = samples[i+reach]
            let ax = b.x - a.x, ay = b.y - a.y, bx = c.x - b.x, by = c.y - b.y
            // Preserve distinct direction changes such as the tip of an arrow.
            if reach >= 4, ax * bx + ay * by < 0.35 * hypot(ax, ay) * hypot(bx, by) { return b }
            var x: CGFloat = 0, y: CGFloat = 0
            for j in -reach...reach {
                let w = CGFloat(reach + 1 - abs(j))
                x += samples[i+j].x * w
                y += samples[i+j].y * w
            }
            let total = CGFloat((reach + 1) * (reach + 1))
            return CGPoint(x: x / total, y: y / total)
        }

        let chord = hypot(end.x - start.x, end.y - start.y)
        if allowLoop && rawValue >= Self.smooth.rawValue,
           let loop = Self.ellipse(filtered, gap: chord, amount: amount) { return loop }

        // Gently straighten a nearly straight stroke, without moving either end.
        if chord > 22 {
            let ux = (end.x - start.x) / chord, uy = (end.y - start.y) / chord
            let limit = max(3, min(10, chord * 0.034))
            if filtered.allSatisfy({ abs(($0.x - start.x) * uy - ($0.y - start.y) * ux) < limit }) {
                return filtered.enumerated().map { i, p in
                    if i == 0 || i == filtered.count - 1 { return p }
                    let drift = ((p.x - start.x) * uy - (p.y - start.y) * ux) * amount
                    return CGPoint(x: p.x - drift * uy, y: p.y + drift * ux)
                }
            }
        }
        return filtered
    }

    private static func resample(_ points: [CGPoint]) -> [CGPoint] {
        var result = [points[0]]
        // Bound the work for very long scrolling captures and imported metadata.
        let total = zip(points, points.dropFirst()).reduce(CGFloat.zero) { sum, pair in
            sum + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
        }
        guard total.isFinite else { return [] }
        let step = max(2, total / 12_000)
        var distance: CGFloat = step
        for i in 1..<points.count {
            let a = points[i-1], b = points[i]
            let length = hypot(b.x - a.x, b.y - a.y)
            guard length > 0 else { continue }
            while distance < length {
                let t = distance / length
                result.append(CGPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)))
                distance += step
            }
            distance -= length
        }
        if let last = points.last { result.append(last) }
        return result
    }

    /// Fit a rotated oval only if the stroke is nearly closed, follows one
    /// revolution and stays near the ellipse. Retain some of the user's contour.
    private static func ellipse(_ points: [CGPoint], gap: CGFloat, amount: CGFloat) -> [CGPoint]? {
        guard points.count >= 16, gap < CGFloat(points.count) * 0.26 else { return nil }
        let n = CGFloat(points.count)
        let center = CGPoint(x: points.reduce(0) { $0 + $1.x } / n, y: points.reduce(0) { $0 + $1.y } / n)
        var xx: CGFloat = 0, yy: CGFloat = 0, xy: CGFloat = 0
        for p in points {
            let x = p.x - center.x, y = p.y - center.y
            xx += x * x; yy += y * y; xy += x * y
        }
        let angle = 0.5 * atan2(2 * xy, xx - yy)
        let c = cos(angle), s = sin(angle)
        let rotated = points.map { p -> CGPoint in
            let x = p.x - center.x, y = p.y - center.y
            return CGPoint(x: x * c + y * s, y: y * c - x * s)
        }
        var box = CGRect(origin: rotated[0], size: .zero)
        for p in rotated { box = box.union(CGRect(origin: p, size: .zero)) }
        let rx = box.width / 2, ry = box.height / 2
        guard min(rx, ry) >= 5, max(rx, ry) <= 6 * min(rx, ry),
              gap <= max(rx, ry) * (0.25 + amount * 0.5) else { return nil }
        var error: CGFloat = 0, rotation: CGFloat = 0, turns: CGFloat = 0
        var angles: [CGFloat] = []
        for p in rotated {
            let x = (p.x - box.midX) / rx, y = (p.y - box.midY) / ry
            let offset = hypot(x, y) - 1
            guard abs(offset) < 0.34 else { return nil }
            error += offset * offset
            let a = atan2(y, x)
            if let previous = angles.last {
                let delta = atan2(sin(a - previous), cos(a - previous))
                rotation += delta
                turns += abs(delta)
            }
            angles.append(a)
        }
        guard abs(rotation) > 5.35, abs(rotation) < 7.2, turns < 8.3,
              sqrt(error / n) < 0.13 else { return nil }

        // Spread the small closing gap around the loop instead of adding a straight chord.
        let close = (rotation > 0 ? 2 : -2) * CGFloat.pi - rotation
        let closeWeight = min(1, amount * 2.2)
        let average = (rx + ry) / 2
        let roundness = abs(rx - ry) < average * 0.16 ? amount * 0.55 : 0
        let a = rx + (average - rx) * roundness, b = ry + (average - ry) * roundness
        var result = points.indices.map { i -> CGPoint in
            let t = CGFloat(i) / (n - 1)
            let theta = angles[i] + close * (t - 0.5) * closeWeight
            let x = a * cos(theta) + box.midX, y = b * sin(theta) + box.midY
            let dx = center.x + c * x - s * y - points[i].x
            let dy = center.y + s * x + c * y - points[i].y
            return CGPoint(x: points[i].x + amount * dx, y: points[i].y + amount * dy)
        }
        if amount >= 0.45 {
            let first = result[0], last = result[result.count - 1]
            let joint = CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2)
            result[0] = joint
            result[result.count - 1] = joint
        }
        return result
    }
}
