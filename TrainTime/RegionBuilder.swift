import SceneKit
import simd

/// Builds the static scenery of one region: terraced terrain, roads, the region's railway
/// junction and the links it owns (bridges, level crossings, tunnel portals, mound tunnels,
/// station), towns, woods, fields and the odd landmark.
/// Everything is a pure function of (rx, rz, World.seed), so regions can be rebuilt at will.
enum RegionBuilder {
    /// What was placed in a region (for tests and debugging).
    struct Stats {
        /// Tunnel portal fronts (x, z) and their outward directions.
        var portals: [(p: V2, out: V2)] = []
        /// Mound tunnel centres.
        var mounds: [V2] = []
        var station = false
    }

    /// Builds region (rx, rz). Pure and thread-safe: called concurrently on background queues.
    static func build(rx: Int, rz: Int) -> RegionData { buildWithStats(rx: rx, rz: rz).data }

    static func buildWithStats(rx: Int, rz: Int) -> (data: RegionData, stats: Stats) {
        let data = RegionData(rx: rx, rz: rz)
        let g = Gen(rx: rx, rz: rz)
        g.run(data)
        if !g.mb.isEmpty {
            let n = SCNNode(geometry: g.mb.geometry())
            n.name = "scenery"
            data.node.addChildNode(n)
        }
        return (data, g.stats)
    }
}

// MARK: - Palette

private enum Pal {
    /// Terrace tops by level 0...9: sand, yellow-green to deep green, ochre rock, snow.
    static let level: [V3] = ([
        0xEDDBA8, // 0 beach
        0xD2DD8E, // 1 light yellow-green
        0xB5D27C, // 2
        0x98C26C, // 3
        0x7DAE5E, // 4 deep green
        0xD3B482, // 5 warm tan
        0xC6A473, // 6 ochre
        0xB79469, // 7
        0xECEEEA, // 8 snow
        0xF9FAF7, // 9
    ] as [UInt32]).map(rgb)
    static let paving = rgb(0xF2EBDA)
    static let straw = rgb(0xEAD480)
    static let crop = rgb(0xA8CE6A)

    static let asphalt = rgb(0xB4AEA6)
    static let dash = rgb(0xF8F5EC)
    static let stone = rgb(0xCBC2B2)
    static let parapet = rgb(0xE2DACB)

    static let ballast = rgb(0xC6B59D)
    static let sleeper = rgb(0x8E6C4E)
    static let steel = rgb(0x5E636B)
    static let girder = rgb(0xB85C48)

    static let platform = rgb(0xE6DFCF)
    static let platformEdge = rgb(0xF2D36B)
    static let portal = rgb(0xB9AE9E)
    static let portalCap = rgb(0xD3C9B8)
    static let tunnelDark = rgb(0x111214)
    static let tunnelLining = rgb(0x2C2A28)
    static let crossingDeck = rgb(0x8E867C)
    static let crossingPlanks = rgb(0x9E7D5E)
    static let signalGreen = rgb(0x5FD37A)
    static let signalOff = rgb(0x5A2F2C)
    static let brick = rgb(0xB8664C)
    static let tank = rgb(0x8C6A50)

    static let trunk = rgb(0x8D6B4C)
    static let leaf: [V3] = ([0x7DB356, 0x6CA54C, 0x8EC060, 0x63994A, 0x9AC566] as [UInt32]).map(rgb)
    static let pine: [V3] = ([0x4F8A50, 0x467E4B, 0x5B9757, 0x3F7447] as [UInt32]).map(rgb)
    static let bush: [V3] = ([0x86BA5A, 0x76AE52, 0x9CCB6C] as [UInt32]).map(rgb)
    static let snow = rgb(0xF2F5F2)
    static let rock: [V3] = ([0xADA598, 0xBBAE9A, 0x9C968D] as [UInt32]).map(rgb)
    static let palmTrunk = rgb(0xA07E58)
    static let palmLeaf = rgb(0x6FB352)
    static let parasol: [V3] = ([0xE25A4B, 0xF2C94C, 0x5BA6D2, 0xF08FA8] as [UInt32]).map(rgb)
    static let white = rgb(0xF7F3EA)
    static let hay = rgb(0xDBB862)

    static let walls: [V3] = ([0xF4E7CD, 0xEBCB92, 0xF3C9A8, 0xEEC0BC, 0xC7DAE4, 0xF7F1E4, 0xE9DDB5] as [UInt32]).map(rgb)
    static let roofs: [V3] = ([0xD2663F, 0xC8573A, 0xDD7B4E, 0xC96A47] as [UInt32]).map(rgb)
    static let slates: [V3] = ([0x7F8892, 0x6E7884] as [UInt32]).map(rgb)
    static let flatRoof = rgb(0xDAD4C8)
    static let door = rgb(0x8A5E44)
    static let window = rgb(0x7C90A5)
    static let chimney = rgb(0xB0614A)
    static let red = rgb(0xD9483B)
    static let darkMetal = rgb(0x4A4F57)
    static let lamp = rgb(0xFFF0B5)
    static let sail = rgb(0xF3EDE0)
    static let millCap = rgb(0xA94B3A)
}

// MARK: - Shapes (lathe profiles, shared and immutable)

private enum Shp {
    static let trunk: [(Float, Float)] = [(0.05, 0), (0.045, 0.22)]
    static let crown: [(Float, Float)] = [(0, 0), (0.3, 0.06), (0.36, 0.24), (0.25, 0.46), (0, 0.53)]
    static let pineTrunk: [(Float, Float)] = [(0.045, 0), (0.04, 0.16)]
    static let cone1: [(Float, Float)] = [(0.3, 0), (0, 0.44)]
    static let cone2: [(Float, Float)] = [(0.23, 0), (0, 0.38)]
    static let cone3: [(Float, Float)] = [(0.16, 0), (0, 0.3)]
    static let rock: [(Float, Float)] = [(0.3, 0), (0.26, 0.12), (0.12, 0.22), (0, 0.24)]
    static let bush: [(Float, Float)] = [(0.17, 0), (0.15, 0.1), (0, 0.16)]
    static let bale: [(Float, Float)] = [(0, 0), (0.13, 0), (0.13, 0.26), (0, 0.26)]
    static let palmTrunk: [(Float, Float)] = [(0.045, 0), (0.033, 0.66)]
    static let pole: [(Float, Float)] = [(0.018, 0), (0.018, 0.48)]
    static let parasol: [(Float, Float)] = [(0.3, 0), (0, 0.12)]
    static let millTower: [(Float, Float)] = [(0.32, 0), (0.22, 0.95)]
    static let millCap: [(Float, Float)] = [(0.27, 0), (0.2, 0.12), (0, 0.32)]
    static let lightBase: [(Float, Float)] = [(0.36, 0), (0.36, 0.1), (0, 0.1)]
    static let gallery: [(Float, Float)] = [(0.27, 0), (0.27, 0.05), (0, 0.05)]
    static let lampRoom: [(Float, Float)] = [(0.13, 0), (0.13, 0.18)]
    static let lightCap: [(Float, Float)] = [(0.17, 0), (0, 0.17)]
    static let tank: [(Float, Float)] = [(0, 0), (0.34, 0), (0.34, 0.42)]
    static let tankRoof: [(Float, Float)] = [(0.38, 0), (0, 0.2)]
}

@inline(__always) private func smooth01(_ t: Float) -> Float {
    let c = min(max(t, 0), 1)
    return c * c * (3 - 2 * c)
}

private let up = V3(0, 1, 0)

// MARK: - Generator (one instance per build call; no shared mutable state)

private final class Gen {
    let rx: Int, rz: Int
    let ox: Float, oz: Float
    let R = World.R
    let G = World.R + 2
    let seed = World.seed
    let mb = MeshBuilder()

    /// (R+2)^2 grid with a one-tile border: terrace level and distance to road/rail.
    var lv: [Int8]
    var dist: [Float]
    /// Inner R*R grids.
    var town: [Bool]
    var field: [Bool]
    var forest: [Float]
    var topCol: [V3]
    var occ: [Bool]
    /// Scenery-free rectangles (minX, minZ, maxX, maxZ) — station, tunnel.
    var excl: [SIMD4<Float>] = []
    var stats = RegionBuilder.Stats()

    var rng: RNG

    init(rx: Int, rz: Int) {
        self.rx = rx; self.rz = rz
        ox = Float(rx * World.R); oz = Float(rz * World.R)
        let n = G * G, m = R * R
        lv = [Int8](repeating: 0, count: n)
        dist = [Float](repeating: 0, count: n)
        town = [Bool](repeating: false, count: m)
        field = [Bool](repeating: false, count: m)
        forest = [Float](repeating: 0, count: m)
        topCol = [V3](repeating: V3(0, 0, 0), count: m)
        occ = [Bool](repeating: false, count: m)
        rng = RNG(hash2(rx, rz, World.seed &+ 0x5CE7))
    }

    @inline(__always) func level(_ i: Int, _ j: Int) -> Int { Int(lv[(i + 1) + (j + 1) * G]) }
    @inline(__always) func dst(_ i: Int, _ j: Int) -> Float { dist[(i + 1) + (j + 1) * G] }

    /// True if the terrain tile containing world point (x, z) is water (a hole in the terrain).
    func waterAt(_ x: Float, _ z: Float) -> Bool {
        let i = Int(floor(x - ox)), j = Int(floor(z - oz))
        if i >= -1 && i <= R && j >= -1 && j <= R { return level(i, j) < 0 }
        return World.baseHeight(floor(x) + 0.5, floor(z) + 0.5) < 0
    }

    func excluded(_ x: Float, _ z: Float) -> Bool {
        for r in excl where x >= r.x && x <= r.z && z >= r.y && z <= r.w { return true }
        return false
    }

    func run(_ data: RegionData) {
        sample()
        classify()
        terrain()
        roads(data)
        railway(data)
        landmarks()
        scenery()
        boats(data)
    }

    // MARK: Grid

    func sample() {
        for j in 0..<G {
            let z = oz + Float(j - 1) + 0.5
            for i in 0..<G {
                let t = World.tile(ox + Float(i - 1) + 0.5, z)
                lv[i + j * G] = Int8(t.level)
                dist[i + j * G] = t.d
            }
        }
    }

    func classify() {
        for j in 0..<R {
            for i in 0..<R {
                let k = i + j * R
                let L = level(i, j), d = dst(i, j)
                if L < 0 { continue }
                let x = ox + Float(i) + 0.5, z = oz + Float(j) + 0.5
                var t = false
                if (L == 1 || L == 2) && d < 7 {
                    t = valueNoise(x / 26, z / 26, seed &+ 31) > 0.7
                }
                town[k] = t
                var f = false
                if L == 1 && !t && d >= 1.0 {
                    f = valueNoise(x / 17, z / 17, seed &+ 41) > 0.62
                }
                field[k] = f
                forest[k] = fbm(x / 16, z / 16, 2, seed &+ 51)

                var c = Pal.level[L]
                if t {
                    c = Pal.paving
                } else if f {
                    let gx = rx * R + i, gz = rz * R + j
                    let alongX = rand01(Int(floor(x / 17)), Int(floor(z / 17)), seed &+ 42) < 0.5
                    let p = alongX ? (gz & 1) : (gx & 1)
                    c = p == 0 ? Pal.straw : Pal.crop
                }
                topCol[k] = c
            }
        }
    }

    // MARK: Terrain

    func terrain() {
        let st = World.step
        // Tops, merged into runs of identical tiles along x.
        for j in 0..<R {
            let z0 = oz + Float(j), z1 = z0 + 1
            var i = 0
            while i < R {
                let L = level(i, j)
                if L < 0 { i += 1; continue }
                let c = topCol[i + j * R]
                var e = i + 1
                while e < R && level(e, j) == L && topCol[e + j * R] == c { e += 1 }
                let y = Float(L) * st
                let x0 = ox + Float(i), x1 = ox + Float(e)
                mb.face([V3(x0, y, z0), V3(x1, y, z0), V3(x1, y, z1), V3(x0, y, z1)], c, out: up)
                i = e
            }
        }
        // Walls down to lower neighbours (into the sea where the neighbour is water).
        for j in 0..<R {
            let z0 = oz + Float(j), z1 = z0 + 1
            for i in 0..<R {
                let L = level(i, j)
                if L < 0 { continue }
                let y = Float(L) * st
                let wc = topCol[i + j * R] * 0.82
                let x0 = ox + Float(i), x1 = x0 + 1
                var n = level(i - 1, j)
                if n < L {
                    let yb: Float = n < 0 ? -0.7 : Float(n) * st
                    mb.face([V3(x0, y, z0), V3(x0, y, z1), V3(x0, yb, z1), V3(x0, yb, z0)], wc, out: V3(-1, 0, 0))
                }
                n = level(i + 1, j)
                if n < L {
                    let yb: Float = n < 0 ? -0.7 : Float(n) * st
                    mb.face([V3(x1, y, z0), V3(x1, y, z1), V3(x1, yb, z1), V3(x1, yb, z0)], wc, out: V3(1, 0, 0))
                }
                n = level(i, j - 1)
                if n < L {
                    let yb: Float = n < 0 ? -0.7 : Float(n) * st
                    mb.face([V3(x0, y, z0), V3(x1, y, z0), V3(x1, yb, z0), V3(x0, yb, z0)], wc, out: V3(0, 0, -1))
                }
                n = level(i, j + 1)
                if n < L {
                    let yb: Float = n < 0 ? -0.7 : Float(n) * st
                    mb.face([V3(x0, y, z1), V3(x1, y, z1), V3(x1, yb, z1), V3(x0, yb, z1)], wc, out: V3(0, 0, 1))
                }
            }
        }
    }

    /// Arc-length intervals of `p` that pass over water tiles.
    func waterIntervals(_ p: Path, step: Float = 0.5) -> [(Float, Float)] {
        var out: [(Float, Float)] = []
        let n = max(1, Int(ceil(p.length / step)))
        var start: Float = -1
        for k in 0...n {
            let s = min(Float(k) * step, p.length)
            let q = p.sample(s).p
            let w = waterAt(q.x, q.y)
            if w && start < 0 { start = s }
            if !w && start >= 0 { out.append((start, s)); start = -1 }
        }
        if start >= 0 { out.append((start, p.length)) }
        return out
    }

    // MARK: Roads

    func roads(_ data: RegionData) {
        if World.hasV(rx, rz) {
            data.roadEdges.append(EdgeKey(vertical: true, k: rx, m: rz))
            road(World.roadPath(vertical: true, rx, rz), crossing: World.crossing(on: EdgeKey(vertical: true, k: rx, m: rz)))
        }
        if World.hasH(rx, rz) {
            data.roadEdges.append(EdgeKey(vertical: false, k: rx, m: rz))
            road(World.roadPath(vertical: false, rx, rz), crossing: World.crossing(on: EdgeKey(vertical: false, k: rx, m: rz)))
        }
        if World.cornerUsed(rx, rz) {
            let y = Layout.roadY
            mb.block(ox, y - 0.14, oz, 1.3, 0.142, 1.3, Pal.asphalt * 0.8, top: Pal.asphalt)
            if waterAt(ox, oz) {
                mb.block(ox, -0.7, oz, 0.5, y - 0.14 + 0.7, 0.5, Pal.stone)
            }
        }
    }

    func road(_ p: Path, crossing: Crossing?) {
        let y = Layout.roadY
        let len = p.length
        // Keep the level crossing free of paint and parapets.
        let cs: Float = crossing?.roadS ?? -100
        mb.ribbon(p, 0, len, width: Layout.roadWidth, y: y, thick: 0.14, Pal.asphalt)
        var s: Float = 1.2
        while s + 0.45 <= len - 1.2 {
            if s + 0.45 < cs - 1.0 || s > cs + 1.0 {
                mb.ribbon(p, s, s + 0.45, width: 0.07, y: y + 0.004, Pal.dash, stepLen: 0.5)
            }
            s += 0.95
        }
        // Bridge: parapets along the water stretch, stone piers below.
        for (a, b) in waterIntervals(p) {
            let a2 = max(0.8, a - 0.5), b2 = min(len - 0.8, b + 0.5)
            if b2 <= a2 { continue }
            let pieces: [(Float, Float)] = (a2 < cs + 1.6 && b2 > cs - 1.6) ? [(a2, cs - 1.6), (cs + 1.6, b2)] : [(a2, b2)]
            for (u, v) in pieces where v - u > 0.1 {
                for side: Float in [-1, 1] {
                    mb.ribbon(p, u, v, width: 0.07, offset: side * (Layout.roadWidth / 2 - 0.035),
                              y: y + 0.11, thick: 0.11, Pal.parapet)
                }
            }
        }
        let deckBottom = y - 0.14
        s = 1.5
        while s < len - 0.5 {
            let q = p.sample(s).p
            if waterAt(q.x, q.y) {
                let d = p.dir(s)
                mb.setXf(at: V3(q.x, -0.7, q.y), yaw: atan2(d.x, d.y))
                mb.block(0, 0, 0, 0.85, deckBottom + 0.7, 0.3, Pal.stone)
                mb.resetXf()
            }
            s += 3
        }
    }

    // MARK: Railway

    /// Sleepers already placed by other tracks of this junction (to avoid overlapping sleepers).
    var jSleepers: [V2] = []
    /// Sample points (every 0.25) of the tracks of this junction and the start of its arm links.
    var jTracks: [[V2]] = []

    @inline(__always) func lw(_ o: V2, _ yaw: Float, _ x: Float, _ z: Float) -> V2 {
        // Local (x, z) in a frame at `o` rotated by `yaw` (local +z -> (sin, cos)) to world (x, z).
        let c = cos(yaw), s = sin(yaw)
        return V2(o.x + x * c + z * s, o.y - x * s + z * c)
    }

    func levelAt(_ x: Float, _ z: Float) -> Int {
        let i = Int(floor(x - ox)), j = Int(floor(z - oz))
        if i >= -1 && i <= R && j >= -1 && j <= R { return level(i, j) }
        return World.tile(floor(x) + 0.5, floor(z) + 0.5).level
    }

    func samples(_ p: Path, step: Float = 0.25) -> [V2] {
        let n = max(1, Int(ceil(p.length / step)))
        var out: [V2] = []
        out.reserveCapacity(n + 1)
        for i in 0...n { out.append(p.sample(min(Float(i) * step, p.length)).p) }
        return out
    }

    /// Distance from q to the nearest point of the junction tracks, ignoring track `skip`.
    func jDist(_ q: V2, skip: Int = -1) -> Float {
        var best = Float.greatestFiniteMagnitude
        for (i, t) in jTracks.enumerated() where i != skip {
            for p in t { best = min(best, simd_distance_squared(p, q)) }
        }
        return best.squareRoot()
    }

    @inline(__always) func inAny(_ s: Float, _ iv: [(Float, Float)], shrink: Float = 0) -> Bool {
        for (a, b) in iv where s > a + shrink && s < b - shrink { return true }
        return false
    }

    /// Ballast, sleepers and rails along `p`. `gap` is a level crossing (no ballast or sleepers).
    /// Inside covered (tunnel) stretches, more than 1 unit from the portals, sleepers are left out.
    func drawTrack(_ p: Path, gap: (Float, Float)?, covered: [(Float, Float)], dedupe: Bool) {
        let len = p.length
        let by = Layout.ballastY
        if let g = gap {
            if g.0 > 0 { mb.ribbon(p, 0, g.0, width: Layout.ballastWidth, y: by, thick: 0.12, Pal.ballast, stepLen: 0.4) }
            if g.1 < len { mb.ribbon(p, g.1, len, width: Layout.ballastWidth, y: by, thick: 0.12, Pal.ballast, stepLen: 0.4) }
        } else {
            mb.ribbon(p, 0, len, width: Layout.ballastWidth, y: by, thick: 0.12, Pal.ballast, stepLen: 0.4)
        }

        let n = max(1, Int(len / 0.4))
        let sp = len / Float(n)
        var mine: [V2] = []
        for k in 0..<n {
            let s = (Float(k) + 0.5) * sp
            if let g = gap, s > g.0 - 0.1 && s < g.1 + 0.1 { continue }
            if inAny(s, covered, shrink: 1) { continue }
            let q = p.sample(s).p
            if dedupe {
                var clash = false
                for o in jSleepers where simd_distance_squared(o, q) < 0.49 { clash = true; break }
                if clash { continue }
                mine.append(q)
            }
            let d = p.dir(s)
            mb.setXf(at: V3(q.x, by, q.y), yaw: atan2(d.x, d.y))
            mb.block(0, 0, 0, 0.72, 0.04, 0.13, Pal.sleeper)
        }
        mb.resetXf()
        if dedupe { jSleepers += mine }

        for side: Float in [-1, 1] {
            let off = side * Layout.gauge
            if let g = gap {
                let a = max(0, g.0), b = min(len, g.1)
                if a > 0 { mb.ribbon(p, 0, a, width: 0.06, offset: off, y: Layout.railTopY, thick: 0.06, Pal.steel, stepLen: 0.4) }
                mb.ribbon(p, a, b, width: 0.06, offset: off, y: Layout.railTopY, thick: 0.1, Pal.steel, stepLen: 0.4)
                if b < len { mb.ribbon(p, b, len, width: 0.06, offset: off, y: Layout.railTopY, thick: 0.06, Pal.steel, stepLen: 0.4) }
            } else {
                mb.ribbon(p, 0, len, width: 0.06, offset: off, y: Layout.railTopY, thick: 0.06, Pal.steel, stepLen: 0.4)
            }
        }
    }

    /// Girder sides and piers where `p` crosses water (outside tunnels). With `junction` >= 0 the
    /// girder walls are left out wherever they would come near another track of the junction.
    func bridges(_ p: Path, covered: [(Float, Float)], gap: (Float, Float)? = nil, junction: Int = -1) {
        let len = p.length
        for (a, b) in waterIntervals(p) {
            let a2 = max(0, a - 0.4), b2 = min(len, b + 0.4)
            for side: Float in [-1, 1] {
                // Split into runs that are clear of tunnels and other tracks.
                var runStart: Float = -1
                var s = a2
                let stepL: Float = 0.2
                while true {
                    let last = s >= b2
                    let sc = min(s, b2)
                    var ok = !inAny(sc, covered)
                    if let g = gap, sc > g.0 - 0.6 && sc < g.1 + 0.6 { ok = false }
                    if ok && junction >= 0 {
                        let q = p.sample(sc).p, d = p.dir(sc)
                        let w = q + V2(-d.y, d.x) * (side * 0.5)
                        ok = jDist(w, skip: junction) > 0.62
                    }
                    if ok && runStart < 0 { runStart = sc }
                    if (!ok || last) && runStart >= 0 {
                        let e = ok ? sc : sc - stepL
                        if e - runStart > 0.1 {
                            mb.ribbon(p, runStart, e, width: 0.05, offset: side * 0.5, y: Layout.ballastY + 0.1, thick: 0.42,
                                      Pal.girder, stepLen: 0.4)
                        }
                        runStart = -1
                    }
                    if last { break }
                    s += stepL
                }
            }
        }
        let deckBottom = Layout.ballastY - 0.12
        var s: Float = 1
        while s < len {
            let q = p.sample(s).p
            if waterAt(q.x, q.y) && !inAny(s, covered) {
                let d = p.dir(s)
                mb.setXf(at: V3(q.x, -0.7, q.y), yaw: atan2(d.x, d.y))
                mb.block(0, 0, 0, 0.8, deckBottom + 0.7, 0.28, Pal.stone)
                mb.resetXf()
            }
            s += 2
        }
    }

    func railway(_ data: RegionData) {
        let links = [RailLink(vertical: false, k: rx, m: rz), RailLink(vertical: true, k: rx, m: rz)]
        for l in links where World.hasLink(l) { link(l, data) }
        junction()
    }

    // MARK: Links

    func link(_ l: RailLink, _ data: RegionData) {
        let p = World.linkPath(l)
        let len = p.length
        guard len > 0.5 else { return }

        // Where does the track run inside a hill?
        let step: Float = 0.25
        let n = max(1, Int(ceil(len / step)))
        var cov = [Bool](repeating: false, count: n + 1)
        for i in 0...n { cov[i] = World.railCoveredAt(p.sample(min(Float(i) * step, len)).p, link: l) }
        var switches: [(s: Float, into: Bool)] = []
        var covered: [(Float, Float)] = []
        var start: Float = cov[0] ? 0 : -1
        for i in 1...n where cov[i] != cov[i - 1] {
            var a = Float(i - 1) * step, b = min(Float(i) * step, len)
            for _ in 0..<7 {
                let mid = (a + b) / 2
                if World.railCoveredAt(p.sample(mid).p, link: l) == cov[i - 1] { a = mid } else { b = mid }
            }
            let s0 = (a + b) / 2
            switches.append((s0, cov[i]))
            if cov[i] { start = s0 } else if start >= 0 { covered.append((start, s0)); start = -1 }
        }
        if start >= 0 { covered.append((start, len)) }

        // Level crossing.
        let cr = World.crossing(of: l)
        var gap: (Float, Float)? = nil
        if let c = cr {
            data.crossings.append(c)
            let cs = abs(simd_dot(c.railDir, c.roadDir))
            let sn = max((1 - cs * cs).squareRoot(), 0.3)
            let h = max(0.8, (Layout.roadWidth / 2 + Layout.ballastWidth / 2 * cs) / sn + 0.05)
            gap = (c.railS - h, c.railS + h)
        }

        drawTrack(p, gap: gap, covered: covered, dedupe: false)
        bridges(p, covered: covered, gap: gap)
        for sw in switches { portal(p, sw.s, into: sw.into) }
        if let c = cr, let g = gap { levelCrossing(c, p, gap: g) }
        mound(l, p, cov: cov, step: step, crossing: cr)
    }

    /// Stone tunnel mouth at a switch between open air and a covered stretch of track.
    func portal(_ p: Path, _ s0: Float, into: Bool) {
        let q0 = p.sample(s0).p
        var f = p.dir(s0)
        if !into { f = -f }                       // f points into the hill
        let nv = V2(-f.y, f.x)
        // Find the hillside wall inside the opening: the first high tile coming from the open side.
        var tDark: Float = 0
        var t: Float = -1.2
        search: while t <= 1.2 {
            for u: Float in [-0.48, -0.24, 0, 0.24, 0.48] {
                let pt = q0 + f * t + nv * u
                if levelAt(pt.x, pt.y) >= 2 { tDark = t; break search }
            }
            t += 0.05
        }
        // The wall lies within 0.05 before tDark (search step): put the dark face just in front of it.
        let tF = tDark - 0.3                     // frame front, pushed out of the hill
        let o = q0 + f * tF
        let yaw = atan2(-f.x, -f.y)              // local +z points out of the hill
        let open: Float = 0.48              // a little over 0.92 so curved track keeps 0.45 clearance
        let top = Layout.ballastY + 1.05 - World.infraY
        let depth: Float = 0.58, zd: Float = -0.24
        mb.setXf(at: V3(o.x, World.infraY, o.y), yaw: yaw)
        let pw = 0.9 - open
        mb.block(-(open + pw / 2), -0.05, -depth / 2, pw, 1.55, depth, Pal.portal)
        mb.block(open + pw / 2, -0.05, -depth / 2, pw, 1.55, depth, Pal.portal)
        mb.block(0, top, -depth / 2, 1.8, 1.5 - top, depth, Pal.portal)
        mb.block(0, 1.5, -depth / 2 + 0.04, 1.96, 0.08, depth + 0.08, Pal.portalCap)
        // Dark mouth: back face plus dark lining of the recess.
        mb.face([V3(-open, 0, zd), V3(open, 0, zd), V3(open, top, zd), V3(-open, top, zd)], Pal.tunnelDark, out: V3(0, 0, 1))
        let li = open - 0.002
        mb.face([V3(-li, 0, zd), V3(-li, 0, 0.001), V3(-li, top, 0.001), V3(-li, top, zd)], Pal.tunnelLining, out: V3(1, 0, 0))
        mb.face([V3(li, 0, zd), V3(li, 0, 0.001), V3(li, top, 0.001), V3(li, top, zd)], Pal.tunnelLining, out: V3(-1, 0, 0))
        mb.face([V3(-open, top - 0.002, zd), V3(open, top - 0.002, zd), V3(open, top - 0.002, 0.001), V3(-open, top - 0.002, 0.001)],
                Pal.tunnelLining, out: V3(0, -1, 0))
        mb.resetXf()
        let c = lw(o, yaw, 0, -depth / 2)
        excl.append(SIMD4(c.x - 1.4, c.y - 1.4, c.x + 1.4, c.y + 1.4))
        stats.portals.append((o, -f))
    }

    /// Level crossing: plank deck, stop lines across the right-hand lane of each approach and crossbucks.
    func levelCrossing(_ c: Crossing, _ p: Path, gap: (Float, Float)) {
        let deckY = Layout.roadY + 0.005
        mb.ribbon(p, gap.0, gap.1, width: Layout.ballastWidth, y: deckY, thick: 0.045, Pal.crossingDeck, stepLen: 0.4)
        mb.ribbon(p, gap.0, gap.1, width: 0.34, y: deckY + 0.002, Pal.crossingPlanks, stepLen: 0.4)

        let rp = World.roadPath(vertical: c.road.vertical, c.road.k, c.road.m)
        let ly = Layout.roadY + 0.006
        for sgn: Float in [1, -1] {
            // Approach travelling with sign `sgn` along the road arc length.
            let sStop = c.roadS - sgn * Layout.crossingStop
            let q = rp.sample(sStop).p
            let d = rp.dir(sStop) * sgn
            let r = V2(-d.y, d.x)
            let a = q + r * 0.03 - d * 0.04, b = q + r * 0.53 - d * 0.04
            let e = q + r * 0.53 + d * 0.04, f = q + r * 0.03 + d * 0.04
            mb.face([V3(a.x, ly, a.y), V3(b.x, ly, b.y), V3(e.x, ly, e.y), V3(f.x, ly, f.y)], Pal.dash, out: up)

            let sSign = c.roadS - sgn * (Layout.crossingStop + 0.4)
            let qs = rp.sample(sSign).p
            let ds = rp.dir(sSign) * sgn
            crossbuck(qs + V2(-ds.y, ds.x) * 0.95, facing: -ds)
        }
        excl.append(SIMD4(c.p.x - 2.6, c.p.y - 2.6, c.p.x + 2.6, c.p.y + 2.6))
    }

    /// St Andrew's cross on a post at `q` (x, z), its face towards `facing`.
    func crossbuck(_ q: V2, facing fc: V2) {
        let y0 = World.infraY
        mb.block(q.x, y0, q.y, 0.05, 0.78, 0.05, Pal.white)
        let side = V3(-fc.y, 0, fc.x), fwd = V3(fc.x, 0, fc.y)
        let c = V3(q.x, y0 + 0.66, q.y)
        for (k, a) in [Float.pi / 4, -Float.pi / 4].enumerated() {
            let u = side * cos(a) + V3(0, sin(a), 0)
            let v = side * -sin(a) + V3(0, cos(a), 0)
            let z0 = fwd * (0.03 + Float(k) * 0.008)
            func quad(_ hu: Float, _ hv: Float, _ dz: V3) -> [V3] {
                [c + dz - u * hu - v * hv, c + dz + u * hu - v * hv, c + dz + u * hu + v * hv, c + dz - u * hu + v * hv]
            }
            mb.face(quad(0.22, 0.045, z0), Pal.red, out: fwd)
            mb.face(quad(0.2, 0.024, z0 + fwd * 0.003), Pal.white, out: fwd)
            mb.face(quad(0.22, 0.045, z0 - fwd * 0.002), Pal.red, out: -fwd)
        }
    }

    /// Stacked-terrace mound with a tunnel through it, on a straight-enough stretch of a link.
    func mound(_ l: RailLink, _ p: Path, cov: [Bool], step: Float, crossing: Crossing?) {
        var mr = RNG(hash2(l.k &* 2 &+ (l.vertical ? 1 : 0), l.m, seed &+ 0x7E1))
        guard mr.chance(0.45) else { return }
        let len = p.length
        let half: Float = 2.8, halfW: Float = 2.4
        let lo = 3 + half, hi = len - 3 - half
        guard hi > lo else { return }
        let count = Int((hi - lo) / 1.0) + 1
        let first = mr.int(count)
        for t in 0..<count {
            let sc = lo + Float((first + t) % count) * 1.0
            if let c = crossing, abs(sc - c.railS) < half + 5 { continue }
            // No real tunnel within 4.
            var nearTunnel = false
            let i0 = max(0, Int((sc - half - 4) / step)), i1 = min(cov.count - 1, Int(ceil((sc + half + 4) / step)))
            if i0 <= i1 { for i in i0...i1 where cov[i] { nearTunnel = true; break } }
            if nearTunnel { continue }
            // Straight enough? Fit the axis to the chord and measure the sideways spread.
            let pa = p.sample(sc - half).p, pb = p.sample(sc + half).p
            var ax = pb - pa
            let al = simd_length(ax)
            if al < 1e-3 { continue }
            ax /= al
            let nv = V2(-ax.y, ax.x)
            var mn: Float = 1e9, mx: Float = -1e9
            var s = sc - half
            while s <= sc + half + 1e-3 {
                let lat = simd_dot(p.sample(s).p - pa, nv)
                mn = min(mn, lat); mx = max(mx, lat)
                s += 0.25
            }
            let dev = (mx - mn) / 2
            if dev > 0.12 { continue }
            let centre = (pa + pb) / 2 + nv * ((mn + mx) / 2)
            let yaw = atan2(ax.x, ax.y)
            // Footprint on land and clear of roads.
            var ok = true
            var la: Float = -half
            fp: while la <= half + 1e-3 {
                var lx: Float = -halfW
                while lx <= halfW + 1e-3 {
                    let w = lw(centre, yaw, lx, la)
                    if waterAt(w.x, w.y) || World.roadDist(w.x, w.y) < 2.2 { ok = false; break fp }
                    lx += 0.6
                }
                la += 0.7
            }
            if !ok { continue }
            buildMound(centre, yaw: yaw, length: 2 * half, halfOpen: 0.47 + dev)
            var bmin = V2(1e9, 1e9), bmax = V2(-1e9, -1e9)
            for (lx, la) in [(-halfW, -half), (halfW, -half), (halfW, half), (-halfW, half)] {
                let w = lw(centre, yaw, lx, la)
                bmin = simd_min(bmin, w); bmax = simd_max(bmax, w)
            }
            excl.append(SIMD4(bmin.x - 0.3, bmin.y - 0.3, bmax.x + 0.3, bmax.y + 0.3))
            stats.mounds.append(centre)
            return
        }
    }

    func buildMound(_ c: V2, yaw: Float, length L: Float, halfOpen open: Float) {
        let st = World.step
        let topOpen = Layout.ballastY + 1.05 - World.infraY   // local height of opening top
        mb.setXf(at: V3(c.x, World.infraY, c.y), yaw: yaw)
        var lenTop: Float = L
        var len4: Float = L
        for k in 0..<5 {
            let y0 = Float(k) * st, y1 = y0 + st
            let w = 4.8 - Float(k) * 0.75
            let len = L - Float(k) * 0.6
            let top = Pal.level[min(k + 2, 4)]
            let side = top * 0.82
            if y0 >= topOpen {
                mb.block(0, y0, 0, w, st, len, side, top: top)
            } else {
                let yS = min(y1, topOpen)
                let sw = w / 2 - open
                if sw > 0.05 {
                    mb.block(-(open + sw / 2), y0, 0, sw, yS - y0, len, side, top: top)
                    mb.block(open + sw / 2, y0, 0, sw, yS - y0, len, side, top: top)
                }
                if y1 > topOpen {
                    mb.block(0, topOpen, 0, w, y1 - topOpen, len, side, top: top)
                    len4 = len
                }
            }
            lenTop = len
        }
        // Stone portals at both ends of the roofed part, with a dark lining inside.
        for e: Float in [-1, 1] {
            let z = e * (len4 / 2 + 0.05)
            mb.block(-(open + 0.11), 0, z, 0.22, topOpen, 0.1, Pal.portal)
            mb.block(open + 0.11, 0, z, 0.22, topOpen, 0.1, Pal.portal)
            mb.block(0, topOpen, z, 2 * open + 0.44, 0.2, 0.1, Pal.portal)
        }
        let li = open - 0.002, hz = len4 / 2
        mb.face([V3(-li, 0, -hz), V3(-li, 0, hz), V3(-li, topOpen, hz), V3(-li, topOpen, -hz)], Pal.tunnelLining, out: V3(1, 0, 0))
        mb.face([V3(li, 0, -hz), V3(li, 0, hz), V3(li, topOpen, hz), V3(li, topOpen, -hz)], Pal.tunnelLining, out: V3(-1, 0, 0))
        mb.resetXf()
        // A couple of trees on top.
        let topY = World.infraY + 5 * st
        for sp in [V2(-0.3, -lenTop * 0.28), V2(0.32, lenTop * 0.22)] {
            let w = lw(c, yaw, sp.x, sp.y)
            roundTree(w.x, topY, w.y, rng.range(0.8, 1.05))
        }
    }

    // MARK: Junction

    func junction() {
        let k = rx, m = rz
        let node = World.railNode(k, m)
        var cons = World.connectors(k, m)
        if cons.isEmpty { return }
        cons.sort { ($0.to == $0.from.opposite ? 0 : 1) < ($1.to == $1.from.opposite ? 0 : 1) }
        let paths = cons.map { World.connectorPath(k, m, from: $0.from, to: $0.to) }
        jTracks = paths.map { samples($0) }
        // Also keep the first stretch of every arm link, for placing props clear of all tracks.
        for a in Arm.allCases where World.armExists(k, m, a) {
            let pts = samples(World.linkPath(World.armLink(k, m, a)))
            jTracks.append(pts.filter { simd_distance($0, node) < 16 })
        }
        for (i, p) in paths.enumerated() {
            drawTrack(p, gap: nil, covered: [], dedupe: true)
            bridges(p, covered: [], junction: i)
        }

        let arms = Arm.allCases.filter { World.armExists(k, m, $0) }
        if !arms.contains(.south) && !arms.contains(.north) {
            station(node)
        } else {
            junctionExtras(node, arms: arms)
        }
    }

    func clearOfTracks(_ q: V2, _ r: Float) -> Bool { jDist(q) > r }

    /// Station beside the straight west-east through track of a junction without side arms.
    func station(_ node: V2) {
        let north = rand01(rx, rz, seed &+ 0x57A) < 0.5
        let yaw: Float = north ? .pi : 0          // local -z is the station side
        var lz: Float = -0.7
        while lz >= -3.1 {
            var lx: Float = -2.8
            while lx <= 2.8 {
                let w = lw(node, yaw, lx, lz)
                if waterAt(w.x, w.y) { return }
                lx += 0.7
            }
            lz -= 0.6
        }
        let y0 = World.infraY
        let zA = node.y + (north ? 0.4 : -0.4), zB = node.y + (north ? 3.3 : -3.3)
        excl.append(SIMD4(node.x - 3.2, min(zA, zB), node.x + 3.2, max(zA, zB)))
        stats.station = true

        mb.setXf(at: V3(node.x, 0, node.y), yaw: yaw)
        // Platform: inner edge 0.7 from the track centreline.
        let ptop = y0 + 0.12
        mb.block(0, -0.05, -1.15, 5, ptop + 0.05, 0.9, Pal.platform * 0.85, top: Pal.platform)
        mb.face([V3(-2.5, ptop + 0.002, -0.84), V3(2.5, ptop + 0.002, -0.84), V3(2.5, ptop + 0.002, -0.76), V3(-2.5, ptop + 0.002, -0.76)],
                Pal.platformEdge, out: up)
        // Canopy over the back half of the platform (stays > 0.75 from the track).
        let roof = Pal.roofs[0]
        for px: Float in [-1.5, 0, 1.5] { mb.block(px, ptop, -1.42, 0.06, 0.6, 0.06, Pal.white) }
        mb.block(0, ptop + 0.6, -1.2, 3.8, 0.05, 0.85, roof * 0.85, top: roof)
        // Building.
        let wall = Pal.walls[0]
        let wh: Float = 0.7, bz: Float = -2.25
        mb.block(0, -0.05, bz, 2.4, y0 + wh + 0.05, 0.9, wall)
        let front = bz + 0.45 + 0.003
        mb.face([V3(-0.13, y0, front), V3(0.13, y0, front), V3(0.13, y0 + 0.36, front), V3(-0.13, y0 + 0.36, front)], Pal.door, out: V3(0, 0, 1))
        for wx: Float in [-0.75, 0.75] {
            mb.face([V3(wx - 0.15, y0 + 0.28, front), V3(wx + 0.15, y0 + 0.28, front), V3(wx + 0.15, y0 + 0.5, front), V3(wx - 0.15, y0 + 0.5, front)],
                    Pal.window, out: V3(0, 0, 1))
        }
        mb.block(0.7, y0 + wh + 0.1, bz - 0.15, 0.12, 0.35, 0.12, Pal.chimney)
        gableX(0, y0 + wh, bz, 2.58, 0.42, 1.08, roof, end: wall)
        mb.resetXf()
    }

    /// Gable roof with its ridge along local x (MeshBuilder.gable runs along z).
    func gableX(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float, _ color: V3, end: V3) {
        let a = V3(x - w / 2, y, z - d / 2), b = V3(x + w / 2, y, z - d / 2)
        let c = V3(x + w / 2, y, z + d / 2), e = V3(x - w / 2, y, z + d / 2)
        let r0 = V3(x - w / 2, y + h, z), r1 = V3(x + w / 2, y + h, z)
        mb.face([a, b, r1, r0], color, out: V3(0, 1, -1))
        mb.face([e, c, r1, r0], color, out: V3(0, 1, 1))
        mb.face([a, e, r0], end, out: V3(-1, 0, 0))
        mb.face([b, c, r1], end, out: V3(1, 0, 0))
    }

    /// Signal box, water tower and signals at junctions with side arms.
    func junctionExtras(_ node: V2, arms: [Arm]) {
        let k = rx, m = rz
        // Signals before every inbound arm, on the right of the approaching train.
        for a in arms where World.armInbound(k, m, a) {
            let d = -a.dir
            let base = node + a.dir * (World.railRadius + 0.6)
            for side: Float in [1, -1] {
                let q = base + V2(-d.y, d.x) * (0.85 * side)
                if clearOfTracks(q, 0.7) && levelAt(q.x, q.y) == World.infraLevel && !excluded(q.x, q.y) {
                    signal(q, facing: -d)
                    break
                }
            }
        }
        // Signal box in one free quadrant, water tower in another (4-way junctions).
        var jr = RNG(hash2(k, m, seed &+ 0x5B0))
        let quads = [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)]
        let first = jr.int(4)
        var placed = 0
        for t in 0..<4 where placed < (arms.count >= 4 ? 2 : 1) {
            let q = node + quads[(first + t) % 4] * 4.3
            guard clearOfTracks(q, 1.9), levelAt(q.x, q.y) == World.infraLevel, !excluded(q.x, q.y) else { continue }
            if placed == 0 { signalBox(q, yaw: jr.chance(0.5) ? 0 : .pi / 2) } else { waterTower(q) }
            excl.append(SIMD4(q.x - 1.2, q.y - 1.2, q.x + 1.2, q.y + 1.2))
            placed += 1
        }
    }

    func signal(_ q: V2, facing f: V2) {
        let y0 = World.infraY
        mb.block(q.x, y0, q.y, 0.05, 0.85, 0.05, Pal.darkMetal)
        mb.setXf(at: V3(q.x, y0 + 0.85, q.y), yaw: atan2(f.x, f.y))
        mb.block(0, 0, 0, 0.12, 0.24, 0.07, Pal.darkMetal)
        mb.face([V3(-0.035, 0.14, 0.037), V3(0.035, 0.14, 0.037), V3(0.035, 0.2, 0.037), V3(-0.035, 0.2, 0.037)], Pal.signalGreen, out: V3(0, 0, 1))
        mb.face([V3(-0.035, 0.04, 0.037), V3(0.035, 0.04, 0.037), V3(0.035, 0.1, 0.037), V3(-0.035, 0.1, 0.037)], Pal.signalOff, out: V3(0, 0, 1))
        mb.resetXf()
    }

    func signalBox(_ q: V2, yaw: Float) {
        let y0 = World.infraY
        mb.setXf(at: V3(q.x, y0, q.y), yaw: yaw)
        mb.block(0, 0, 0, 0.8, 0.45, 0.6, Pal.brick)
        mb.block(0, 0.45, 0, 0.84, 0.4, 0.64, Pal.white)
        for sx: Float in [-1, 1] {
            let x = sx * 0.423
            mb.face([V3(x, 0.55, -0.24), V3(x, 0.55, 0.24), V3(x, 0.75, 0.24), V3(x, 0.75, -0.24)], Pal.window, out: V3(sx, 0, 0))
        }
        mb.face([V3(-0.34, 0.55, 0.323), V3(0.34, 0.55, 0.323), V3(0.34, 0.75, 0.323), V3(-0.34, 0.75, 0.323)], Pal.window, out: V3(0, 0, 1))
        mb.pyramid(0, 0.85, 0, 1.0, 0.32, 0.8, Pal.slates[0])
        mb.resetXf()
    }

    func waterTower(_ q: V2) {
        let y0 = World.infraY
        for (lx, lz) in [(-0.22, -0.22), (0.22, -0.22), (0.22, 0.22), (-0.22, 0.22)] as [(Float, Float)] {
            mb.block(q.x + lx, y0, q.y + lz, 0.07, 0.75, 0.07, Pal.trunk)
        }
        mb.setXf(at: V3(q.x, y0 + 0.75, q.y))
        mb.lathe(V3(0, 0, 0), Shp.tank, 8, Pal.tank)
        mb.lathe(V3(0, 0.42, 0), Shp.tankRoof, 8, Pal.slates[1])
        mb.resetXf()
    }

    // MARK: Plants and props

    func roundTree(_ x: Float, _ y: Float, _ z: Float, _ s: Float) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283, scale: s)
        mb.lathe(V3(0, 0, 0), Shp.trunk, 5, Pal.trunk)
        mb.lathe(V3(0, 0.15, 0), Shp.crown, 8, rng.pick(Pal.leaf))
        mb.resetXf()
    }

    func conifer(_ x: Float, _ y: Float, _ z: Float, _ s: Float, snow: Bool = false) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283, scale: s)
        let c = rng.pick(Pal.pine)
        mb.lathe(V3(0, 0, 0), Shp.pineTrunk, 5, Pal.trunk)
        mb.lathe(V3(0, 0.12, 0), Shp.cone1, 7, c)
        mb.lathe(V3(0, 0.34, 0), Shp.cone2, 7, snow ? Pal.snow : c)
        mb.lathe(V3(0, 0.54, 0), Shp.cone3, 7, snow ? Pal.snow : c)
        mb.resetXf()
    }

    func rock(_ x: Float, _ y: Float, _ z: Float, _ s: Float) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283, scale: s)
        mb.lathe(V3(0, 0, 0), Shp.rock, 5, rng.pick(Pal.rock))
        mb.resetXf()
    }

    func bush(_ x: Float, _ y: Float, _ z: Float) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283, scale: rng.range(0.8, 1.2))
        mb.lathe(V3(0, 0, 0), Shp.bush, 6, rng.pick(Pal.bush))
        mb.resetXf()
    }

    func palm(_ x: Float, _ y: Float, _ z: Float) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283, scale: rng.range(0.85, 1.15))
        mb.lathe(V3(0, 0, 0), Shp.palmTrunk, 5, Pal.palmTrunk)
        let top = V3(0, 0.66, 0)
        for k in 0..<5 {
            let a = Float(k) * (2 * .pi / 5)
            let d = V3(sin(a), 0, cos(a)), side = V3(cos(a), 0, -sin(a)) * 0.09
            let tip = top + d * 0.44 + V3(0, -0.16, 0)
            let mid = top + d * 0.22 + V3(0, 0.04, 0)
            mb.face([top, mid + side, tip], Pal.palmLeaf, out: up)
            mb.face([top, tip, mid - side], Pal.palmLeaf, out: up)
        }
        mb.resetXf()
    }

    func parasol(_ x: Float, _ y: Float, _ z: Float) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.283)
        mb.lathe(V3(0, 0, 0), Shp.pole, 4, Pal.white)
        mb.lathe(V3(0, 0.4, 0), Shp.parasol, 8, rng.pick(Pal.parasol))
        let tc = rng.pick(Pal.parasol)
        mb.face([V3(0.1, 0.004, -0.12), V3(0.32, 0.004, -0.12), V3(0.32, 0.004, 0.3), V3(0.1, 0.004, 0.3)], tc, out: up)
        mb.resetXf()
    }

    func hayBales(_ x: Float, _ y: Float, _ z: Float) {
        mb.setXf(at: V3(x, y + 0.13, z), yaw: rng.f() * 3.14)
        mb.lathe(V3(-0.13, 0, -0.16), Shp.bale, 8, Pal.hay, axis: 0)
        mb.lathe(V3(-0.13, 0, 0.16), Shp.bale, 8, Pal.hay, axis: 0)
        mb.resetXf()
    }

    // MARK: Buildings

    func building(_ i: Int, _ j: Int, _ x: Float, _ y: Float, _ z: Float, _ d: Float, churchOK: inout Bool) {
        let r = rng.f()
        if r < 0.03 && churchOK && d >= 2.3 && i > 0 && j > 0 && i < R - 1 && j < R - 1 {
            let alongZ = rng.chance(0.5)
            let prev = alongZ ? (i + (j - 1) * R) : (i - 1 + j * R)
            if !occ[prev] {
                church(x, y, z, yaw: alongZ ? 0 : .pi / 2)
                occ[alongZ ? (i + (j + 1) * R) : (i + 1 + j * R)] = true
                churchOK = false
                return
            }
        }
        if r < 0.11 {
            tallBlock(x, y, z)
        } else {
            house(x, y, z)
        }
    }

    func house(_ x: Float, _ y: Float, _ z: Float) {
        let w = rng.range(0.55, 0.8), dd = rng.range(0.55, 0.8), h = rng.range(0.4, 0.7)
        let yaw: Float = (rng.chance(0.5) ? 0 : .pi / 2) + rng.range(-0.06, 0.06)
        let jx = rng.range(-0.1, 0.1), jz = rng.range(-0.1, 0.1)
        let wall = rng.pick(Pal.walls)
        let roof = rng.chance(0.2) ? rng.pick(Pal.slates) : rng.pick(Pal.roofs)
        mb.setXf(at: V3(x + jx, y, z + jz), yaw: yaw)
        mb.block(0, 0, 0, w, h, dd, wall)
        let fz = dd / 2 + 0.003
        mb.face([V3(-0.07, 0, fz), V3(0.07, 0, fz), V3(0.07, 0.22, fz), V3(-0.07, 0.22, fz)], Pal.door, out: V3(0, 0, 1))
        let wy = min(h - 0.12, 0.3)
        for sx: Float in [-1, 1] {
            let wx = sx * (w / 2 + 0.003)
            mb.face([V3(wx, wy - 0.06, -0.08), V3(wx, wy - 0.06, 0.08), V3(wx, wy + 0.06, 0.08), V3(wx, wy + 0.06, -0.08)],
                    Pal.window, out: V3(sx, 0, 0))
        }
        let rh = rng.range(0.26, 0.38)
        if rng.chance(0.3) {
            mb.pyramid(0, h, 0, w + 0.12, rh, dd + 0.12, roof)
        } else {
            if rng.chance(0.35) {
                mb.block(w * 0.22, h + rh * 0.2, dd * 0.2, 0.09, rh * 0.65, 0.09, Pal.chimney)
            }
            mb.gable(0, h, 0, w + 0.13, rh, dd + 0.08, roof, end: wall)
        }
        mb.resetXf()
    }

    func tallBlock(_ x: Float, _ y: Float, _ z: Float) {
        let w = rng.range(0.62, 0.8), dd = rng.range(0.62, 0.8)
        let floors = 2 + rng.int(2)
        let fh: Float = 0.36
        let h = Float(floors) * fh + 0.08
        let wall = rng.pick(Pal.walls)
        mb.setXf(at: V3(x + rng.range(-0.06, 0.06), y, z + rng.range(-0.06, 0.06)), yaw: rng.chance(0.5) ? 0 : .pi / 2)
        mb.block(0, 0, 0, w, h, dd, wall)
        mb.block(0, h, 0, w + 0.05, 0.05, dd + 0.05, Pal.flatRoof * 0.9, top: Pal.flatRoof)
        let hx = w / 2 + 0.003, hz = dd / 2 + 0.003
        for f in 0..<floors {
            let y0 = Float(f) * fh + 0.15, y1 = y0 + 0.12
            mb.face([V3(-w / 2 + 0.08, y0, hz), V3(w / 2 - 0.08, y0, hz), V3(w / 2 - 0.08, y1, hz), V3(-w / 2 + 0.08, y1, hz)], Pal.window, out: V3(0, 0, 1))
            mb.face([V3(-w / 2 + 0.08, y0, -hz), V3(w / 2 - 0.08, y0, -hz), V3(w / 2 - 0.08, y1, -hz), V3(-w / 2 + 0.08, y1, -hz)], Pal.window, out: V3(0, 0, -1))
            mb.face([V3(hx, y0, -dd / 2 + 0.08), V3(hx, y0, dd / 2 - 0.08), V3(hx, y1, dd / 2 - 0.08), V3(hx, y1, -dd / 2 + 0.08)], Pal.window, out: V3(1, 0, 0))
            mb.face([V3(-hx, y0, -dd / 2 + 0.08), V3(-hx, y0, dd / 2 - 0.08), V3(-hx, y1, dd / 2 - 0.08), V3(-hx, y1, -dd / 2 + 0.08)], Pal.window, out: V3(-1, 0, 0))
        }
        mb.resetXf()
    }

    func church(_ x: Float, _ y: Float, _ z: Float, yaw: Float) {
        let roof = rng.chance(0.5) ? Pal.slates[0] : Pal.roofs[1]
        mb.setXf(at: V3(x, y, z), yaw: yaw)
        mb.block(0, 0, 0.12, 0.56, 0.55, 0.95, Pal.white)
        mb.gable(0, 0.55, 0.12, 0.68, 0.38, 1.0, roof, end: Pal.white)
        mb.block(0, 0, -0.52, 0.36, 1.15, 0.36, Pal.white)
        mb.pyramid(0, 1.15, -0.52, 0.42, 0.72, 0.42, Pal.slates[1])
        let fz: Float = -0.703
        mb.face([V3(-0.07, 0, fz), V3(0.07, 0, fz), V3(0.07, 0.26, fz), V3(-0.07, 0.26, fz)], Pal.door, out: V3(0, 0, -1))
        mb.face([V3(-0.06, 0.8, fz), V3(0.06, 0.8, fz), V3(0.06, 0.95, fz), V3(-0.06, 0.95, fz)], Pal.window, out: V3(0, 0, -1))
        mb.resetXf()
    }

    func windmill(_ x: Float, _ y: Float, _ z: Float) {
        let yaw = rng.f() * 6.283
        mb.setXf(at: V3(x, y, z), yaw: yaw)
        mb.lathe(V3(0, 0, 0), Shp.millTower, 8, Pal.white)
        mb.lathe(V3(0, 0.95, 0), Shp.millCap, 8, Pal.millCap)
        mb.face([V3(-0.07, 0, 0.31), V3(0.07, 0, 0.31), V3(0.07, 0.24, 0.29), V3(-0.07, 0.24, 0.29)], Pal.door, out: V3(0, 0, 1))
        // Hub in front of the cap (local +z), four sails in the local x/y plane.
        let hub = V3(0, 1.02, 0.3)
        mb.block(0, 0.98, 0.26, 0.09, 0.09, 0.1, Pal.darkMetal)
        let a0 = rng.f() * 1.57
        for k in 0..<4 {
            let a = a0 + Float(k) * .pi / 2
            let u = V3(cos(a), sin(a), 0), v = V3(-sin(a), cos(a), 0)
            let p0 = hub + u * 0.1 - v * 0.02, p1 = hub + u * 0.8 - v * 0.02
            let p2 = hub + u * 0.8 + v * 0.15, p3 = hub + u * 0.1 + v * 0.15
            mb.face([p0, p1, p2, p3], Pal.sail, out: V3(0, 0, 1))
            mb.face([p0, p1, p2, p3], Pal.sail * 0.85, out: V3(0, 0, -1))
            // Spar.
            let s0 = hub - v * 0.035, s1 = hub + u * 0.82 - v * 0.035, s2 = hub + u * 0.82 - v * 0.005, s3 = hub - v * 0.005
            mb.face([s0, s1, s2, s3], Pal.door, out: V3(0, 0, 1))
        }
        mb.resetXf()
    }

    func lighthouse(_ x: Float, _ y: Float, _ z: Float) {
        mb.setXf(at: V3(x, y, z))
        mb.lathe(V3(0, 0, 0), Shp.lightBase, 8, Pal.stone)
        var r0: Float = 0.25
        for b in 0..<5 {
            let r1 = r0 - 0.016
            mb.lathe(V3(0, 0.1 + Float(b) * 0.22, 0), [(r0, 0), (r1, 0.22)], 8, b % 2 == 0 ? Pal.red : Pal.white)
            r0 = r1
        }
        let ty: Float = 0.1 + 5 * 0.22
        mb.lathe(V3(0, ty, 0), Shp.gallery, 8, Pal.darkMetal)
        mb.lathe(V3(0, ty + 0.05, 0), Shp.lampRoom, 8, Pal.lamp)
        mb.lathe(V3(0, ty + 0.23, 0), Shp.lightCap, 8, Pal.red)
        mb.resetXf()
    }

    // MARK: Landmarks

    func free(_ i: Int, _ j: Int) -> Bool {
        let k = i + j * R
        return !occ[k] && !town[k] && !excluded(ox + Float(i) + 0.5, oz + Float(j) + 0.5)
    }

    func landmarks() {
        var lr = RNG(hash2(rx, rz, seed &+ 0x1A4D))
        let st = World.step
        // Lighthouse on a beach (or level-1 shore) next to water.
        if lr.chance(0.5) {
            var cands: [Int] = []
            for want in 0...1 where cands.isEmpty {
                for j in 1..<(R - 1) {
                    for i in 1..<(R - 1) where level(i, j) == want && dst(i, j) >= 2.5 && free(i, j) {
                        if level(i - 1, j) < 0 || level(i + 1, j) < 0 || level(i, j - 1) < 0 || level(i, j + 1) < 0 {
                            cands.append(i + j * R)
                        }
                    }
                }
            }
            if !cands.isEmpty {
                let k = cands[lr.int(cands.count)]
                let i = k % R, j = k / R
                lighthouse(ox + Float(i) + 0.5, Float(level(i, j)) * st, oz + Float(j) + 0.5)
                occ[k] = true
            }
        }
        // Windmill on open, flat grass.
        if lr.chance(0.4) {
            var cands: [Int] = []
            for j in 1..<(R - 1) {
                for i in 1..<(R - 1) {
                    let L = level(i, j)
                    guard L == 1 || L == 2, dst(i, j) >= 2.6, free(i, j) else { continue }
                    let k = i + j * R
                    guard !field[k], forest[k] < 0.45 else { continue }
                    if level(i - 1, j) == L && level(i + 1, j) == L && level(i, j - 1) == L && level(i, j + 1) == L {
                        cands.append(k)
                    }
                }
            }
            if !cands.isEmpty {
                let k = cands[lr.int(cands.count)]
                let i = k % R, j = k / R
                windmill(ox + Float(i) + 0.5, Float(level(i, j)) * st, oz + Float(j) + 0.5)
                occ[k] = true
                for (di, dj) in [(-1, 0), (1, 0), (0, -1), (0, 1)] { occ[(i + di) + (j + dj) * R] = true }
            }
        }
    }

    // MARK: Scenery

    func scenery() {
        let st = World.step
        var bales = 0
        var churchOK = true
        for j in 0..<R {
            for i in 0..<R {
                let k = i + j * R
                if occ[k] { continue }
                let L = level(i, j)
                if L < 0 { continue }
                let d = dst(i, j)
                // World's rail distance is measured along the axis, which overestimates the true
                // distance on slanted links by up to ~15%: keep a slightly wider verge.
                if d < 1.6 { continue }
                let x = ox + Float(i) + 0.5, z = oz + Float(j) + 0.5
                if excluded(x, z) { continue }
                let y = Float(L) * st

                if town[k] {
                    let r = rng.f()
                    if r < 0.47 {
                        building(i, j, x, y, z, d, churchOK: &churchOK)
                        occ[k] = true
                    } else if r < 0.6 {
                        roundTree(x + rng.range(-0.15, 0.15), y, z + rng.range(-0.15, 0.15), rng.range(0.7, 1.0))
                    }
                    continue
                }
                if field[k] {
                    if bales < 10 && rng.chance(0.015) {
                        hayBales(x, y, z)
                        bales += 1
                    }
                    continue
                }

                let fn = forest[k]
                let pForest = smooth01((fn - 0.48) / 0.14) * 0.9 + 0.035
                let dense = fn > 0.6
                switch L {
                case 0:
                    if rng.chance(0.035) {
                        if rng.chance(0.6) { palm(x + rng.range(-0.2, 0.2), y, z + rng.range(-0.2, 0.2)) }
                        else { parasol(x, y, z) }
                    }
                case 1...4:
                    if rng.chance(pForest) {
                        let pCon: Float = L == 4 ? 0.6 : (L == 3 ? 0.4 : (dense && L == 2 ? 0.2 : 0.03))
                        if dense && rng.chance(0.55) {
                            plant(x - 0.2 + rng.range(-0.06, 0.06), y, z - 0.17 + rng.range(-0.06, 0.06), rng.range(0.75, 1.05), pCon)
                            plant(x + 0.2 + rng.range(-0.06, 0.06), y, z + 0.19 + rng.range(-0.06, 0.06), rng.range(0.75, 1.05), pCon)
                        } else {
                            plant(x + rng.range(-0.22, 0.22), y, z + rng.range(-0.22, 0.22), rng.range(0.8, 1.3), pCon)
                        }
                    } else if L <= 2 && rng.chance(0.04) {
                        bush(x + rng.range(-0.25, 0.25), y, z + rng.range(-0.25, 0.25))
                    }
                case 5:
                    if rng.chance(pForest * 0.7) {
                        conifer(x + rng.range(-0.22, 0.22), y, z + rng.range(-0.22, 0.22), rng.range(0.8, 1.2))
                    } else if rng.chance(0.12) {
                        rock(x + rng.range(-0.2, 0.2), y, z + rng.range(-0.2, 0.2), rng.range(0.7, 1.3))
                    }
                case 6, 7:
                    if rng.chance(0.14) {
                        rock(x + rng.range(-0.2, 0.2), y, z + rng.range(-0.2, 0.2), rng.range(0.7, 1.4))
                        if rng.chance(0.4) { rock(x + rng.range(-0.3, 0.3), y, z + rng.range(-0.3, 0.3), rng.range(0.4, 0.7)) }
                    } else if L == 6 && rng.chance(pForest * 0.2) {
                        conifer(x + rng.range(-0.2, 0.2), y, z + rng.range(-0.2, 0.2), rng.range(0.7, 1.0))
                    }
                case 8:
                    if rng.chance(0.07) {
                        conifer(x + rng.range(-0.2, 0.2), y, z + rng.range(-0.2, 0.2), rng.range(0.7, 1.0), snow: true)
                    }
                default:
                    break
                }
            }
        }
    }

    @inline(__always) func plant(_ x: Float, _ y: Float, _ z: Float, _ s: Float, _ pConifer: Float) {
        if rng.chance(pConifer) { conifer(x, y, z, s) } else { roundTree(x, y, z, s) }
    }

    // MARK: Boats

    func boats(_ data: RegionData) {
        var water: [Int] = []
        for j in 0..<R {
            for i in 0..<R where level(i, j) < 0 { water.append(i + j * R) }
        }
        if water.isEmpty { return }
        var br = RNG(hash2(rx, rz, seed &+ 0xB0A7))
        var tries = 0
        while data.boatSpawns.count < 3 && tries < 40 {
            tries += 1
            let k = water[br.int(water.count)]
            let p = V2(ox + Float(k % R) + 0.5, oz + Float(k / R) + 0.5)
            guard World.isSailable(p.x, p.y),
                  World.isSailable(p.x + 3, p.y), World.isSailable(p.x - 3, p.y),
                  World.isSailable(p.x, p.y + 3), World.isSailable(p.x, p.y - 3) else { continue }
            if data.boatSpawns.contains(where: { simd_distance($0, p) < 6 }) { continue }
            data.boatSpawns.append(p)
        }
    }
}
