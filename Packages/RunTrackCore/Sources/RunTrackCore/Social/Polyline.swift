import Foundation

/// Compact text form of a track (Google's encoded polyline format, 5 decimals, about 1 m),
/// so a run's map fits in a small shared record.
public enum Polyline {
    public static func encode(_ points: [GeoPoint]) -> String {
        var result = ""
        var lastLat = 0, lastLon = 0
        for point in points {
            let lat = Int((point.latitude * 1e5).rounded()), lon = Int((point.longitude * 1e5).rounded())
            append(lat - lastLat, to: &result)
            append(lon - lastLon, to: &result)
            lastLat = lat
            lastLon = lon
        }
        return result
    }

    public static func decode(_ text: String) -> [GeoPoint] {
        let bytes = Array(text.utf8)
        var index = 0
        var lat = 0, lon = 0
        var points: [GeoPoint] = []
        func next() -> Int? {
            var result = 0, shift = 0
            while index < bytes.count {
                let value = Int(bytes[index]) - 63
                index += 1
                guard value >= 0 else { return nil }
                result |= (value & 0x1F) << shift
                shift += 5
                if value < 0x20 { return (result & 1) != 0 ? ~(result >> 1) : result >> 1 }
                if shift > 60 { return nil }
            }
            return nil
        }
        while index < bytes.count {
            guard let dLat = next(), let dLon = next() else { break }
            lat += dLat
            lon += dLon
            points.append(GeoPoint(latitude: Double(lat) / 1e5, longitude: Double(lon) / 1e5))
        }
        return points
    }

    private static func append(_ value: Int, to result: inout String) {
        var v = value < 0 ? ~(value << 1) : value << 1
        while v >= 0x20 {
            result.unicodeScalars.append(Unicode.Scalar(UInt8((0x20 | (v & 0x1F)) + 63)))
            v >>= 5
        }
        result.unicodeScalars.append(Unicode.Scalar(UInt8(v + 63)))
    }

    /// Fewer points along the same shape (Douglas-Peucker): drops points closer than
    /// `tolerance` meters to the line through their neighbours, then loosens the tolerance
    /// until at most `maxPoints` are left.
    public static func simplify(_ points: [GeoPoint], tolerance: Double = 5, maxPoints: Int = 300) -> [GeoPoint] {
        guard points.count > 2 else { return points }
        var tolerance = max(tolerance, 0.5)
        var result = douglasPeucker(points, tolerance: tolerance)
        while result.count > maxPoints {
            tolerance *= 1.5
            result = douglasPeucker(points, tolerance: tolerance)
        }
        return result
    }

    /// The track without its first and last `meters`, so a shared map does not show
    /// exactly where someone lives.
    public static func trimEnds(_ points: [GeoPoint], meters: Double) -> [GeoPoint] {
        guard meters > 0, points.count > 2 else { return points }
        var total = 0.0
        for i in 1..<points.count { total += points[i - 1].distance(to: points[i]) }
        guard total > meters * 3 else { return [] }
        var start = 0, walked = 0.0
        while start < points.count - 1, walked < meters {
            walked += points[start].distance(to: points[start + 1])
            start += 1
        }
        var end = points.count - 1
        walked = 0
        while end > start, walked < meters {
            walked += points[end].distance(to: points[end - 1])
            end -= 1
        }
        return end > start ? Array(points[start...end]) : []
    }

    private static func douglasPeucker(_ points: [GeoPoint], tolerance: Double) -> [GeoPoint] {
        guard let first = points.first else { return [] }
        // Work on a flat local grid in meters, which is accurate enough over one run.
        let originLat = first.latitude * .pi / 180
        let xy = points.map { p in
            (x: (p.longitude - first.longitude) * 111_195 * cos(originLat), y: (p.latitude - first.latitude) * 111_195)
        }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack = [(0, points.count - 1)]
        while let (from, to) = stack.popLast() {
            guard to > from + 1 else { continue }
            let a = xy[from], b = xy[to]
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx * dx + dy * dy
            var farthest = from, farthestDistance = -1.0
            for i in (from + 1)..<to {
                let p = xy[i]
                let distance: Double
                if lengthSquared == 0 {
                    distance = hypot(p.x - a.x, p.y - a.y)
                } else {
                    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
                    distance = hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
                }
                if distance > farthestDistance {
                    farthestDistance = distance
                    farthest = i
                }
            }
            if farthestDistance > tolerance {
                keep[farthest] = true
                stack.append((from, farthest))
                stack.append((farthest, to))
            }
        }
        return points.indices.filter { keep[$0] }.map { points[$0] }
    }
}
