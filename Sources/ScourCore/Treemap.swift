import CoreGraphics

/// Squarified treemap layout (Bruls, Huizing, van Wijk). Input weights must be sorted descending.
public enum Treemap {
    public static func layout(_ weights: [Double], in rect: CGRect) -> [CGRect] {
        var out = [CGRect](repeating: .zero, count: weights.count)
        let total = weights.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return out }
        let scale = Double(rect.width * rect.height) / total
        let areas = weights.map { $0 * scale }
        var remaining = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            var row: [Int] = [i]
            var best = worst(row.map { areas[$0] }, side)
            var j = i + 1
            while j < areas.count {
                let w = worst((row + [j]).map { areas[$0] }, side)
                if w > best { break }
                row.append(j); best = w; j += 1
            }
            let rowArea = row.reduce(0) { $0 + areas[$1] }
            if remaining.width >= remaining.height {
                let colW = CGFloat(rowArea / Double(remaining.height))
                var y = remaining.minY
                for k in row {
                    let h = CGFloat(areas[k]) / colW
                    out[k] = CGRect(x: remaining.minX, y: y, width: colW, height: h)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + colW, y: remaining.minY,
                                   width: max(0, remaining.width - colW), height: remaining.height)
            } else {
                let rowH = CGFloat(rowArea / Double(remaining.width))
                var x = remaining.minX
                for k in row {
                    let w = CGFloat(areas[k]) / rowH
                    out[k] = CGRect(x: x, y: remaining.minY, width: w, height: rowH)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + rowH,
                                   width: remaining.width, height: max(0, remaining.height - rowH))
            }
            i = j
        }
        return out
    }

    static func worst(_ row: [Double], _ side: Double) -> Double {
        let s = row.reduce(0, +)
        guard s > 0, side > 0, let mx = row.max(), let mn = row.min(), mn > 0 else { return .infinity }
        let s2 = s * s, w2 = side * side
        return max(w2 * mx / s2, s2 / (w2 * mn))
    }
}
