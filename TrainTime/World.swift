import Foundation
import simd

/// A polyline with arc-length lookup. Closed paths wrap, open paths clamp.
struct Path {
    let pts: [V2]
    let cum: [Float]
    let closed: Bool
    let length: Float

    init(_ points: [V2], closed: Bool) {
        var p = points
        if closed, let f = p.first { p.append(f) }
        var c: [Float] = [0]
        if p.count > 1 { for i in 1..<p.count { c.append(c[i - 1] + simd_distance(p[i], p[i - 1])) } }
        pts = p; cum = c; self.closed = closed; length = c.last ?? 0
    }

    /// Position and segment direction at arc length `s`.
    func sample(_ sIn: Float) -> (p: V2, d: V2) {
        if pts.count < 2 { return (pts.first ?? V2(0, 0), V2(1, 0)) }
        var s = sIn
        if closed {
            s = s.truncatingRemainder(dividingBy: length)
            if s < 0 { s += length }
        } else {
            s = min(max(s, 0), length)
        }
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cum[mid] <= s { lo = mid } else { hi = mid }
        }
        let a = pts[lo], b = pts[hi]
        let seg = cum[hi] - cum[lo]
        if seg < 1e-6 { return (a, V2(1, 0)) }
        return (a + (b - a) * ((s - cum[lo]) / seg), (b - a) / seg)
    }

    /// Smoothed direction at `s` (averages over a short chord, so corners don't snap).
    func dir(_ s: Float) -> V2 {
        let v = sample(s + 0.2).p - sample(s - 0.2).p
        let l = simd_length(v)
        return l > 1e-5 ? v / l : sample(s).d
    }

    /// Arc length of the point on the path closest to `p`.
    func nearest(_ p: V2) -> Float {
        var best = Float.greatestFiniteMagnitude, bestS: Float = 0
        if pts.count < 2 { return 0 }
        for i in 0..<(pts.count - 1) {
            let a = pts[i], ab = pts[i + 1] - a
            let l2 = simd_length_squared(ab)
            let t = l2 > 1e-9 ? min(max(simd_dot(p - a, ab) / l2, 0), 1) : 0
            let d = simd_distance_squared(p, a + ab * t)
            if d < best { best = d; bestS = cum[i] + (cum[i + 1] - cum[i]) * t }
        }
        return bestS
    }
}

/// The four sides of a railway junction. South is towards -z, north towards +z.
enum Arm: Int, CaseIterable {
    case west = 0, east, south, north

    var dir: V2 {
        switch self {
        case .west: return V2(-1, 0)
        case .east: return V2(1, 0)
        case .south: return V2(0, -1)
        case .north: return V2(0, 1)
        }
    }

    var opposite: Arm {
        switch self {
        case .west: return .east
        case .east: return .west
        case .south: return .north
        case .north: return .south
        }
    }
}

/// One stretch of track between two neighbouring junctions.
/// vertical == false: between node (k, m) and node (k+1, m).
/// vertical == true:  between node (k, m) and node (k, m+1).
struct RailLink: Hashable {
    let vertical: Bool
    let k: Int
    let m: Int
}

/// Where a railway link crosses a road at grade.
struct Crossing {
    let link: RailLink
    let road: EdgeKey
    /// Crossing point (x, z).
    let p: V2
    /// Arc length of the crossing along `World.linkPath(link)`.
    let railS: Float
    /// Arc length of the crossing along `World.roadPath` of `road`.
    let roadS: Float
    /// Unit directions of the rail (in travel direction) and of the road (towards increasing arc length) at the crossing.
    let railDir: V2
    let roadDir: V2
}

/// The endless world as pure functions of position and seed. Nothing is stored:
/// any region can be regenerated at any time and always comes out the same.
///
/// Layout: the plane is split into square regions of `R` tiles.
///  - Roads run along region borders (with a gentle bulge) and meet at region corners.
///  - Every region has one railway junction ("node") near its middle. Nodes are joined
///    to their neighbours by links, forming one connected network that crosses the
///    roads at level crossings in the middle of road edges.
///  - Rails are one-way, like a tram system, so trains can never meet head-on:
///    east-west lines alternate direction row by row, north-south links column by column.
///  - Terrain is global noise, flattened near roads and rails. Over water they become
///    bridges; under high ground the railway goes through a tunnel instead of a cutting.
enum World {
    static let R = 48
    static let Rf: Float = 48
    /// Height of one terrace step.
    static let step: Float = 0.3
    static let waterY: Float = -0.14
    /// Terrace level that all roads and rails sit on.
    static let infraLevel = 1
    static var infraY: Float { Float(infraLevel) * step }
    /// Change this for a completely different world.
    static var seed: UInt64 = 0x7261696E

    // MARK: Railway network

    /// Distance from a node's centre to where its arms hand over to the links.
    static let railRadius: Float = 6
    /// Ground at least this many levels high swallows the track: tunnel instead of cutting.
    static let tunnelLevel: Float = 4.0
    /// Terrace level the ground is raised to (at least) directly above a tunnel.
    static let tunnelRoofLevel = 5

    /// Centre of the junction of region (k, m).
    static func railNode(_ k: Int, _ m: Int) -> V2 {
        let jx = Float(Int(rand01(k, m, seed &+ 31) * 11) - 5)     // -5...5
        let jz = Float(Int(rand01(k, m, seed &+ 32) * 11) - 5)
        return V2(Float(k) * Rf + 24.5 + jx, Float(m) * Rf + 24.5 + jz)
    }

    /// East-west links always exist (endless main lines); north-south links about half the time.
    static func hasLink(_ l: RailLink) -> Bool {
        l.vertical ? rand01(l.k, l.m, seed &+ 33) < 0.5 : true
    }

    /// True if trains run in the +x (horizontal link) or +z (vertical link) direction.
    static func linkForward(_ l: RailLink) -> Bool {
        l.vertical ? (l.k & 1 == 0) : (l.m & 1 == 0)
    }

    @inline(__always) private static func smooth(_ u: Float) -> Float { u * u * (3 - 2 * u) }

    /// A link as a function: `across = f(along)`, where along is x (horizontal) or z (vertical).
    private static func linkSpan(_ l: RailLink) -> (a0: Float, a1: Float, b0: Float, b1: Float) {
        let a = railNode(l.k, l.m)
        if l.vertical {
            let b = railNode(l.k, l.m + 1)
            return (a.y + railRadius, b.y - railRadius, a.x, b.x)
        }
        let b = railNode(l.k + 1, l.m)
        return (a.x + railRadius, b.x - railRadius, a.y, b.y)
    }

    @inline(__always) private static func linkAcross(_ sp: (a0: Float, a1: Float, b0: Float, b1: Float), _ along: Float) -> Float {
        let u = min(max((along - sp.a0) / (sp.a1 - sp.a0), 0), 1)
        return sp.b0 + (sp.b1 - sp.b0) * smooth(u)
    }

    /// Centreline of a link, oriented in the direction trains travel along it.
    /// It leaves and enters the junctions exactly along their arms.
    static func linkPath(_ l: RailLink) -> Path {
        let sp = linkSpan(l)
        var pts: [V2] = []
        pts.reserveCapacity(49)
        for i in 0...48 {
            let along = sp.a0 + (sp.a1 - sp.a0) * Float(i) / 48
            let across = linkAcross(sp, along)
            pts.append(l.vertical ? V2(across, along) : V2(along, across))
        }
        if !linkForward(l) { pts.reverse() }
        return Path(pts, closed: false)
    }

    /// Junction and arm where trains enter the link.
    static func linkTail(_ l: RailLink) -> (k: Int, m: Int, arm: Arm) {
        let f = linkForward(l)
        if l.vertical { return f ? (l.k, l.m, .north) : (l.k, l.m + 1, .south) }
        return f ? (l.k, l.m, .east) : (l.k + 1, l.m, .west)
    }

    /// Junction and arm where trains leave the link.
    static func linkHead(_ l: RailLink) -> (k: Int, m: Int, arm: Arm) {
        let f = linkForward(l)
        if l.vertical { return f ? (l.k, l.m + 1, .south) : (l.k, l.m, .north) }
        return f ? (l.k + 1, l.m, .west) : (l.k, l.m, .east)
    }

    /// The link attached to an arm of junction (k, m). It may not exist: see `armExists`.
    static func armLink(_ k: Int, _ m: Int, _ a: Arm) -> RailLink {
        switch a {
        case .west: return RailLink(vertical: false, k: k - 1, m: m)
        case .east: return RailLink(vertical: false, k: k, m: m)
        case .south: return RailLink(vertical: true, k: k, m: m - 1)
        case .north: return RailLink(vertical: true, k: k, m: m)
        }
    }

    static func armExists(_ k: Int, _ m: Int, _ a: Arm) -> Bool { hasLink(armLink(k, m, a)) }

    /// True if trains arrive at junction (k, m) through this arm (otherwise they leave through it).
    static func armInbound(_ k: Int, _ m: Int, _ a: Arm) -> Bool {
        let f = linkForward(armLink(k, m, a))
        return (a == .west || a == .south) ? f : !f
    }

    /// Arms a train may leave by after arriving through `a`. Never empty: the main line always continues.
    static func exits(_ k: Int, _ m: Int, from a: Arm) -> [Arm] {
        Arm.allCases.filter { $0 != a && armExists(k, m, $0) && !armInbound(k, m, $0) }
    }

    /// Every track through junction (k, m): each inbound arm to each of its exits.
    static func connectors(_ k: Int, _ m: Int) -> [(from: Arm, to: Arm)] {
        var out: [(from: Arm, to: Arm)] = []
        for a in Arm.allCases where armExists(k, m, a) && armInbound(k, m, a) {
            for b in exits(k, m, from: a) { out.append((a, b)) }
        }
        return out
    }

    /// Track through junction (k, m) from arm `a` to arm `b`, in travel direction:
    /// a straight if the arms are opposite, otherwise a quarter circle of radius `railRadius`.
    static func connectorPath(_ k: Int, _ m: Int, from a: Arm, to b: Arm) -> Path {
        let c = railNode(k, m), r = railRadius
        if b == a.opposite { return Path([c + a.dir * r, c, c + b.dir * r], closed: false) }
        let ctr = c + (a.dir + b.dir) * r
        var pts: [V2] = []
        for i in 0...16 {
            let t = Float(i) / 16 * .pi / 2
            pts.append(ctr - b.dir * (r * cos(t)) - a.dir * (r * sin(t)))
        }
        return Path(pts, closed: false)
    }

    private static func nearestOnConnector(_ c: V2, _ a: Arm, _ b: Arm, _ p: V2) -> V2 {
        let r = railRadius
        let e0 = c + a.dir * r, e1 = c + b.dir * r
        if b == a.opposite {
            let t = min(max(simd_dot(p - e0, e1 - e0) / (4 * r * r), 0), 1)
            return e0 + (e1 - e0) * t
        }
        let ctr = c + (a.dir + b.dir) * r
        let v = p - ctr
        if simd_dot(v, a.dir) <= 0 && simd_dot(v, b.dir) <= 0 {
            let l = simd_length(v)
            return l > 1e-5 ? ctr + v / l * r : e0
        }
        return simd_distance_squared(p, e0) < simd_distance_squared(p, e1) ? e0 : e1
    }

    /// Nearest track to (x, z): distance, the closest point on its centreline, and the
    /// link it belongs to (nil when the nearest track is inside a junction).
    static func railNearest(_ x: Float, _ z: Float) -> (d: Float, q: V2, link: RailLink?) {
        let k = Int(floor(x / Rf)), m = Int(floor(z / Rf))
        let p = V2(x, z)
        var best: Float = 1e9, bq = V2(0, 0)
        var bl: RailLink? = nil

        for i in 0..<4 {
            let l: RailLink
            switch i {
            case 0: l = RailLink(vertical: false, k: k - 1, m: m)
            case 1: l = RailLink(vertical: false, k: k, m: m)
            case 2: l = RailLink(vertical: true, k: k, m: m - 1)
            default: l = RailLink(vertical: true, k: k, m: m)
            }
            if !hasLink(l) { continue }
            let sp = linkSpan(l)
            let q: V2
            if l.vertical {
                let zc = min(max(z, sp.a0), sp.a1)
                q = V2(linkAcross(sp, zc), zc)
            } else {
                let xc = min(max(x, sp.a0), sp.a1)
                q = V2(xc, linkAcross(sp, xc))
            }
            let d = simd_distance(p, q)
            if d < best { best = d; bq = q; bl = l }
        }

        let c = railNode(k, m)
        if abs(x - c.x) < railRadius + 9 && abs(z - c.y) < railRadius + 9 {
            for (a, b) in connectors(k, m) {
                let q = nearestOnConnector(c, a, b, p)
                let d = simd_distance(p, q)
                if d < best { best = d; bq = q; bl = nil }
            }
        }
        return (best, bq, bl)
    }

    static func railDist(_ x: Float, _ z: Float) -> Float { railNearest(x, z).d }

    /// True if the track at centreline point `q` of `link` runs in a tunnel.
    /// A tunnel needs a real stretch of hill (about 4 tiles or more), and junctions and
    /// the approaches to level crossings always stay in the open.
    static func railCoveredAt(_ q: V2, link: RailLink?) -> Bool {
        guard let l = link else { return false }
        let sp = linkSpan(l)
        let along = l.vertical ? q.y : q.x
        func hill(_ a: Float) -> Bool {
            if a < sp.a0 + 1 || a > sp.a1 - 1 { return false }
            let c = linkAcross(sp, a)
            let x = l.vertical ? c : a, z = l.vertical ? a : c
            return baseHeight(x, z) >= tunnelLevel && roadDist(x, z) >= 6
        }
        if !hill(along) { return false }
        // Measure how far the hill continues each way along the track (up to 4), finding its
        // edges precisely so every point of the same hill agrees on whether it is long enough.
        func extent(_ sign: Float) -> Float {
            var good: Float = 0
            while good < 4, hill(along + sign * (good + 0.5)) { good += 0.5 }
            if good >= 4 { return 4 }
            var lo = good, hi = good + 0.5
            for _ in 0..<6 {
                let mid = (lo + hi) / 2
                if hill(along + sign * mid) { lo = mid } else { hi = mid }
            }
            return lo
        }
        let back = extent(-1)
        if back >= 4 { return true }
        return back + extent(1) >= 4
    }

    /// True if (x, z) is on (within 1.5 of) a stretch of track that is inside a tunnel.
    static func railCovered(_ x: Float, _ z: Float) -> Bool {
        let n = railNearest(x, z)
        return n.d < 1.5 && railCoveredAt(n.q, link: n.link)
    }

    /// The level crossing of a link, or nil if the road it would cross does not exist.
    /// Builds two paths: cache the result if you need it often.
    static func crossing(of l: RailLink) -> Crossing? {
        guard hasLink(l) else { return nil }
        let sp = linkSpan(l)
        let road: EdgeKey
        var p: V2
        if l.vertical {
            guard hasH(l.k, l.m + 1) else { return nil }
            road = EdgeKey(vertical: false, k: l.k, m: l.m + 1)
            var zc = Float(l.m + 1) * Rf
            for _ in 0..<6 { zc = hZ(l.k, l.m + 1, linkAcross(sp, zc)) }
            p = V2(linkAcross(sp, zc), zc)
        } else {
            guard hasV(l.k + 1, l.m) else { return nil }
            road = EdgeKey(vertical: true, k: l.k + 1, m: l.m)
            var xc = Float(l.k + 1) * Rf
            for _ in 0..<6 { xc = vX(l.k + 1, l.m, linkAcross(sp, xc)) }
            p = V2(xc, linkAcross(sp, xc))
        }
        let rp = linkPath(l), dp = roadPath(vertical: road.vertical, road.k, road.m)
        let rs = rp.nearest(p), ds = dp.nearest(p)
        p = rp.sample(rs).p
        return Crossing(link: l, road: road, p: p, railS: rs, roadS: ds, railDir: rp.dir(rs), roadDir: dp.dir(ds))
    }

    /// The level crossing on a road edge, if a railway link crosses it.
    static func crossing(on e: EdgeKey) -> Crossing? {
        e.vertical ? crossing(of: RailLink(vertical: false, k: e.k - 1, m: e.m))
                   : crossing(of: RailLink(vertical: true, k: e.k, m: e.m - 1))
    }

    // MARK: Roads (lattice edges)
    // Vertical edge V(k,m): from corner (k,m) to corner (k,m+1), i.e. x≈k·R, z from m·R to (m+1)·R.
    // Horizontal edge H(k,m): from corner (k,m) to corner (k+1,m).

    static func hasV(_ k: Int, _ m: Int) -> Bool { rand01(k, m, seed &+ 21) < 0.8 }
    static func hasH(_ k: Int, _ m: Int) -> Bool { rand01(k, m, seed &+ 22) < 0.8 }

    @inline(__always) private static func bulge(_ t: Float) -> Float { let s = sin(.pi * t); return s * s }

    static func vX(_ k: Int, _ m: Int, _ z: Float) -> Float {
        let amp = (rand01(k, m, seed &+ 23) - 0.5) * 9
        return Float(k) * Rf + amp * bulge((z - Float(m) * Rf) / Rf)
    }

    static func hZ(_ k: Int, _ m: Int, _ x: Float) -> Float {
        let amp = (rand01(k, m, seed &+ 24) - 0.5) * 9
        return Float(m) * Rf + amp * bulge((x - Float(k) * Rf) / Rf)
    }

    /// True if any road touches lattice corner (i, j).
    static func cornerUsed(_ i: Int, _ j: Int) -> Bool {
        hasV(i, j) || hasV(i, j - 1) || hasH(i, j) || hasH(i - 1, j)
    }

    /// Road centreline from its start corner (arc length 0) to its end corner.
    static func roadPath(vertical: Bool, _ k: Int, _ m: Int) -> Path {
        var pts: [V2] = []
        for i in 0...32 {
            let t = Float(i) / 32
            if vertical {
                let z = (Float(m) + t) * Rf
                pts.append(V2(vX(k, m, z), z))
            } else {
                let x = (Float(k) + t) * Rf
                pts.append(V2(x, hZ(k, m, x)))
            }
        }
        return Path(pts, closed: false)
    }

    static func roadDist(_ x: Float, _ z: Float) -> Float {
        let rx = Int(floor(x / Rf)), rz = Int(floor(z / Rf))
        var d: Float = 1e9
        if hasV(rx, rz) { d = min(d, abs(x - vX(rx, rz, z))) }
        if hasV(rx + 1, rz) { d = min(d, abs(x - vX(rx + 1, rz, z))) }
        if hasH(rx, rz) { d = min(d, abs(z - hZ(rx, rz, x))) }
        if hasH(rx, rz + 1) { d = min(d, abs(z - hZ(rx, rz + 1, x))) }
        for i in 0...1 {
            for j in 0...1 where cornerUsed(rx + i, rz + j) {
                d = min(d, simd_distance(V2(x, z), V2(Float(rx + i) * Rf, Float(rz + j) * Rf)))
            }
        }
        return d
    }

    // MARK: Terrain

    /// Continuous height in terrace levels; below 0 is water.
    static func baseHeight(_ x: Float, _ z: Float) -> Float {
        let e = fbm(x / 110, z / 110, 4, seed &+ 1)
        var h = (e - 0.44) * 16
        if h > 0.5 {
            let m = fbm(x / 45, z / 45, 3, seed &+ 2)
            h += max(0, m - 0.5) * 22 * min(1, (h - 0.5) / 2)
        }
        // Winding rivers: a thin band where a second noise field crosses its midpoint.
        let rv = abs(fbm(x / 80, z / 80, 2, seed &+ 3) - 0.5)
        h = min(h, (rv - 0.014) * 110)
        return h
    }

    /// Terrace level of the tile containing (x, z) — pass tile centres — and its distance
    /// to the nearest road or open-air rail centreline (track inside a tunnel does not count,
    /// so scenery may stand on top of tunnels). Level -1 means water.
    /// Levels: 0 beach, 1-4 grass, 5-7 rock, 8-9 snow.
    static func tile(_ x: Float, _ z: Float) -> (level: Int, d: Float) {
        let h = baseHeight(x, z)
        let dRoad = roadDist(x, z)
        let rail = railNearest(x, z)
        let covered = rail.d < 12 && railCoveredAt(rail.q, link: rail.link)
        let d = covered ? dRoad : min(dRoad, rail.d)
        if h < 0 { return (-1, d) }
        var lv = min(Int(h), 9)
        if dRoad < 1.5 { lv = infraLevel } else { lv = min(lv, infraLevel + Int((dRoad - 1.5) * 0.9)) }
        if covered {
            if rail.d < 1.2 { lv = max(lv, tunnelRoofLevel) }       // solid roof over the train
        } else if rail.d < 1.5 {
            lv = infraLevel
        } else {
            lv = min(lv, infraLevel + Int((rail.d - 1.5) * 0.9))
        }
        return (lv, d)
    }

    static func isWater(_ x: Float, _ z: Float) -> Bool { baseHeight(x, z) < 0 }

    /// Open water that boats may sail on: water, and clear of bridges.
    static func isSailable(_ x: Float, _ z: Float) -> Bool {
        baseHeight(x, z) < -0.3 && min(roadDist(x, z), railDist(x, z)) > 1.6
    }
}
