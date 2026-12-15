import SceneKit
import simd

/// Procedural toy vehicles: trains, road vehicles and boats.
///
/// Conventions: forward is local +Z, up is +Y, every model is centred on its length at the origin.
/// Rail vehicles have y = 0 at the top of the rails, road vehicles at the road surface,
/// boats at the waterline. Each call returns a holder node with exactly one child named
/// `Layout.vehicleNodeName` carrying the (shared, cached) geometry.
enum Vehicles {
    static let freightKinds = 6   // 0 boxcar, 1 tanker, 2 coal hopper, 3 flat car with logs, 4 container car, 5 open gondola
    static let roadKinds = 5      // 0 small car, 1 hatchback/taxi, 2 bus, 3 truck with cargo box, 4 pickup or van
    static let boatKinds = 4      // 0 sailboat, 1 tugboat, 2 cargo ship, 3 small fishing/rowing boat

    // MARK: - Geometry cache

    private static var cache: [String: SCNGeometry] = [:]
    private static let lock = NSLock()

    private static func make(_ key: String, _ build: (MeshBuilder) -> Void) -> SCNNode {
        lock.lock()
        var geo = cache[key]
        lock.unlock()
        if geo == nil {
            let m = MeshBuilder()
            build(m)
            m.resetXf()
            let g = m.geometry()
            lock.lock()
            if let existing = cache[key] { geo = existing } else { cache[key] = g; geo = g }
            lock.unlock()
        }
        let child = SCNNode(geometry: geo!)
        child.name = Layout.vehicleNodeName
        let holder = SCNNode()
        holder.addChildNode(child)
        return holder
    }

    @inline(__always) private static func wrap(_ v: Int, _ n: Int) -> Int { ((v % n) + n) % n }

    // MARK: - Shared colours

    private static let ink = rgb(0x34343C)
    private static let tyre = rgb(0x2E2E36)
    private static let glass = rgb(0x33405A)
    private static let cream = rgb(0xF3E6C8)
    private static let white = rgb(0xF4F1EA)
    private static let gold = rgb(0xF2C14E)
    private static let lamp = rgb(0xFFF1B5)
    private static let tailLamp = rgb(0xD8352B)
    private static let steel = rgb(0xB9BDC4)
    private static let bumperGrey = rgb(0x6A6A74)
    private static let red = rgb(0xD9443A)
    private static let woodLight = rgb(0xC9935A)
    private static let woodDark = rgb(0x8A5A36)

    // MARK: - Shape helpers

    /// Closed cylinder starting at `c`, running `len` along `axis` (0 = x, 1 = y, 2 = z).
    private static func cyl(_ m: MeshBuilder, _ c: V3, _ r: Float, _ len: Float, _ col: V3,
                            axis: Int, segs: Int = 10, sharp: Bool = true) {
        let z: Float = 0
        let p: [(Float, Float)] = sharp
            ? [(z, z), (r, z), (r, z), (r, len), (r, len), (z, len)]
            : [(z, z), (r, z), (r, len), (z, len)]
        m.lathe(c, p, segs, col, axis: axis)
    }

    /// Wheel centred at (x, y, z), axle along x.
    private static func wheel(_ m: MeshBuilder, _ x: Float, _ y: Float, _ z: Float, r: Float, w: Float, _ col: V3, segs: Int = 10) {
        cyl(m, V3(x - w / 2, y, z), r, w, col, axis: 0, segs: segs)
    }

    /// Road wheel with a light hub cap on its outer face; `side` is -1 or +1.
    private static func roadWheel(_ m: MeshBuilder, side: Float, x: Float, z: Float, r: Float) {
        let w: Float = 0.06
        wheel(m, side * x, r, z, r: r, w: w, tyre)
        let outer = side * x + side * (w / 2 + 0.002)
        if side > 0 {
            m.lathe(V3(outer, r, z), [(r * 0.5, 0), (0, 0)], 8, steel, axis: 0)
        } else {
            m.lathe(V3(outer, r, z), [(0, 0), (r * 0.5, 0)], 8, steel, axis: 0)
        }
    }

    private static func roadAxles(_ m: MeshBuilder, _ zs: [Float], r: Float) {
        for z in zs {
            roadWheel(m, side: -1, x: 0.145, z: z, r: r)
            roadWheel(m, side: 1, x: 0.145, z: z, r: r)
        }
    }

    /// Headlights at the front and tail lights at the back of a road vehicle.
    private static func lights(_ m: MeshBuilder, front: Float, back: Float, y: Float, x: Float = 0.1) {
        for sx: Float in [-x, x] {
            m.block(sx, y, front + 0.004, 0.06, 0.04, 0.012, lamp)
            m.block(sx, y, back - 0.004, 0.05, 0.035, 0.012, tailLamp)
        }
    }

    // MARK: - Rail helpers

    /// Headstocks (buffer beams) and buffers at both ends; buffers end exactly at ±half.
    private static func railEnds(_ m: MeshBuilder, half: Float, beam: V3) {
        for s: Float in [-1, 1] {
            m.block(0, 0.11, s * (half - 0.0375), 0.44, 0.11, 0.025, beam)
            let z0 = s > 0 ? half - 0.025 : -half
            for bx: Float in [-0.14, 0.14] {
                cyl(m, V3(bx, 0.165, z0), 0.03, 0.025, ink, axis: 2, segs: 8, sharp: false)
            }
        }
    }

    /// Two-axle bogies centred at `centres`; wheels at x = ±gauge.
    private static func bogies(_ m: MeshBuilder, _ centres: [Float], spread: Float, frame: V3, wheelCol: V3) {
        let g = Layout.gauge
        for bz in centres {
            m.block(0, 0.03, bz, 0.32, 0.1, spread * 2 + 0.12, frame)
            for az in [bz - spread, bz + spread] {
                for sx in [-g, g] { wheel(m, sx, 0.09, az, r: 0.09, w: 0.06, wheelCol) }
            }
        }
    }

    /// Standard car underframe: bogies, deck (top at y = 0.22), headstocks and buffers. Length = carLength.
    private static func carBase(_ m: MeshBuilder, deck: V3, deckTop: V3? = nil, beam: V3 = red) {
        let half = Layout.carLength / 2
        bogies(m, [-0.38, 0.38], spread: 0.12, frame: ink, wheelCol: tyre)
        m.block(0, 0.13, 0, 0.46, 0.09, (half - 0.05) * 2, deck, top: deckTop)
        railEnds(m, half: half, beam: beam)
    }

    // MARK: - Locomotives

    private struct SteamPaint { let body: UInt32; let roof: UInt32; let frame: UInt32; let wheels: UInt32 }
    private static let steamPaints: [SteamPaint] = [
        SteamPaint(body: 0xE0483C, roof: 0x34343C, frame: 0x34343C, wheels: 0x34343C), // red
        SteamPaint(body: 0x3E9B5A, roof: 0x2E3A33, frame: 0x2E2E36, wheels: 0xD9443A), // green
        SteamPaint(body: 0x3D7FD1, roof: 0x2E2E36, frame: 0x2E2E36, wheels: 0xD9443A), // blue
        SteamPaint(body: 0x34343C, roof: 0xD9443A, frame: 0xD9443A, wheels: 0xD9443A), // black, red trim
    ]

    static func steamLoco(_ variant: Int) -> SCNNode {
        let v = wrap(variant, steamPaints.count)
        return make("steam-\(v)") { m in
            let p = steamPaints[v]
            let body = rgb(p.body), roof = rgb(p.roof), frame = rgb(p.frame), wheels = rgb(p.wheels)
            let half = Layout.locoLength / 2
            let g = Layout.gauge

            // Frame, running board, ends
            m.block(0, 0.04, 0.05, 0.3, 0.12, 1.3, ink)
            m.block(0, 0.16, 0, 0.48, 0.05, (half - 0.05) * 2, frame)
            railEnds(m, half: half, beam: red)

            // Wheels: three coupled drivers and a small trailing axle
            for z: Float in [0.42, 0.19, -0.04] {
                for sx in [-g, g] { wheel(m, sx, 0.09, z, r: 0.09, w: 0.06, wheels) }
            }
            for sx in [-g, g] { wheel(m, sx, 0.065, -0.46, r: 0.065, w: 0.06, wheels) }
            for sx: Float in [-0.24, 0.24] { m.block(sx, 0.07, 0.19, 0.015, 0.025, 0.5, steel) }

            // Cylinders
            for sx: Float in [-0.19, 0.19] { m.block(sx, 0.08, 0.62, 0.1, 0.11, 0.18, frame) }

            // Boiler, bands, smokebox
            let by: Float = 0.38
            cyl(m, V3(0, by, -0.12), 0.17, 0.64, body, axis: 2, segs: 10)
            for z: Float in [0.04, 0.3] { m.lathe(V3(0, by, z), [(0.175, 0), (0.175, 0.025)], 10, gold, axis: 2) }
            cyl(m, V3(0, by, 0.5), 0.178, 0.2, ink, axis: 2, segs: 10)
            m.lathe(V3(0, by, 0.702), [(0.11, 0), (0, 0)], 10, rgb(0x55555F), axis: 2)

            // Chimney (top exactly at Layout.chimney), dome, lamp
            let ch = Layout.chimney
            m.lathe(V3(ch.x, 0.5, ch.z),
                    [(0, 0), (0.055, 0), (0.055, 0), (0.055, 0.27), (0.08, 0.31), (0.08, ch.y - 0.5), (0.08, ch.y - 0.5), (0, ch.y - 0.5)],
                    10, ink)
            m.lathe(V3(0, 0.5, 0.17), [(0.075, 0), (0.075, 0.07), (0.055, 0.11), (0, 0.125)], 10, gold)
            m.block(0, 0.53, 0.68, 0.08, 0.07, 0.05, lamp)

            // Cab
            m.block(0, 0.21, -0.34, 0.46, 0.4, 0.44, body)
            m.block(0, 0.43, -0.3, 0.48, 0.11, 0.22, glass)
            for sx: Float in [-0.13, 0.13] { m.block(sx, 0.49, -0.115, 0.1, 0.08, 0.012, glass) }
            m.block(0, 0.61, -0.34, 0.5, 0.045, 0.52, roof)

            // Coal bunker
            m.block(0, 0.21, -0.655, 0.44, 0.24, 0.19, body)
            m.block(0, 0.45, -0.655, 0.38, 0.03, 0.15, rgb(0x26262B))
            m.pyramid(0, 0.48, -0.655, 0.32, 0.06, 0.13, rgb(0x2E2E33))
        }
    }

    private static let dieselPaints: [(UInt32, UInt32, UInt32)] = [  // main, stripe, roof
        (0xF4C13A, 0xD9443A, 0x3A3A44), // yellow / red
        (0xEE8232, 0xF4EFE4, 0x3A3A44), // orange / white
        (0x3D74C9, 0xF4C13A, 0xD8D8D0), // blue / yellow
        (0x4AA36A, 0xF4C13A, 0x3A3A44), // green / yellow
        (0xD9443A, 0xF4EFE4, 0x3A3A44), // red / white
    ]

    static func dieselLoco(_ variant: Int) -> SCNNode {
        let v = wrap(variant, dieselPaints.count)
        return make("diesel-\(v)") { m in
            let (mc, sc, rc) = dieselPaints[v]
            let main = rgb(mc), stripe = rgb(sc), roof = rgb(rc)
            let half = Layout.locoLength / 2

            // Running gear
            bogies(m, [-0.5, 0.5], spread: 0.15, frame: ink, wheelCol: tyre)
            for bz: Float in [-0.5, 0.5] {
                for sx: Float in [-0.24, 0.24] { m.block(sx, 0.04, bz, 0.015, 0.1, 0.46, ink) }
            }
            m.block(0, 0.03, 0, 0.34, 0.1, 0.4, rgb(0x55555F)) // fuel tank
            m.block(0, 0.14, 0, 0.48, 0.07, (half - 0.05) * 2, stripe, top: rgb(0x55555F))
            railEnds(m, half: half, beam: stripe)

            // Short nose
            m.block(0, 0.21, 0.62, 0.34, 0.21, 0.24, main, top: roof)
            m.block(0, 0.3, 0.6225, 0.35, 0.05, 0.245, stripe)
            m.block(0, 0.35, 0.745, 0.08, 0.05, 0.012, lamp)

            // Cab with wrap-around windows
            m.block(0, 0.21, 0.31, 0.46, 0.39, 0.38, main)
            m.block(0, 0.3, 0.31, 0.47, 0.05, 0.385, stripe)
            m.block(0, 0.45, 0.31, 0.48, 0.1, 0.4, glass)
            m.block(0, 0.6, 0.31, 0.48, 0.05, 0.42, roof)

            // Long hood
            m.block(0, 0.21, -0.31, 0.36, 0.27, 0.86, main, top: roof)
            m.block(0, 0.3, -0.31, 0.37, 0.05, 0.87, stripe)
            for z: Float in [-0.58, -0.36] { cyl(m, V3(0, 0.48, z), 0.075, 0.012, ink, axis: 1, segs: 10, sharp: false) }
            m.block(0, 0.48, -0.1, 0.06, 0.05, 0.08, ink)
            m.block(0, 0.4, -0.745, 0.07, 0.04, 0.012, lamp)
        }
    }

    // MARK: - Coaches

    private static let coachPaints: [(UInt32, UInt32, UInt32)] = [  // lower, upper, roof
        (0xC8463D, 0xF3E6C8, 0x6B6B74),
        (0x3E8E5A, 0xF3E6C8, 0x3E4A44),
        (0x3F74C4, 0xF4F1EA, 0xD9443A),
        (0xF2C14E, 0xF4F1EA, 0x3F74C4),
        (0x8C6BC2, 0xF3E6C8, 0x5A5A62),
        (0x3BA8A0, 0xF3E6C8, 0xEE8232),
    ]

    static func coach(_ variant: Int) -> SCNNode {
        let v = wrap(variant, coachPaints.count)
        return make("coach-\(v)") { m in
            let (lc, uc, rc) = coachPaints[v]
            let lower = rgb(lc), upper = rgb(uc), roof = rgb(rc)
            carBase(m, deck: ink)
            let len: Float = 1.15
            m.block(0, 0.22, 0, 0.46, 0.28, len, lower)
            m.block(0, 0.5, 0, 0.46, 0.08, len, upper)
            m.block(0, 0.39, 0, 0.475, 0.1, 1.03, glass)
            for s: Float in [-1, 1] { m.block(0, 0.25, s * 0.58, 0.16, 0.25, 0.012, glass) }
            m.block(0, 0.58, 0, 0.5, 0.035, 1.19, roof)
            m.gable(0, 0.615, 0, 0.5, 0.07, 1.19, roof, end: roof)
        }
    }

    // MARK: - Freight

    static func freightCar(_ kind: Int, _ variant: Int) -> SCNNode {
        let k = wrap(kind, freightKinds)
        switch k {
        case 0: return boxcar(variant)
        case 1: return tanker(variant)
        case 2: return hopper(variant)
        case 3: return logCar(variant)
        case 4: return containerCar(variant)
        default: return gondola(variant)
        }
    }

    private static let boxcarPaints: [(UInt32, UInt32)] = [
        (0xA9483A, 0x7E3A32), (0x8A5A3C, 0x6A4630), (0x4A78B8, 0xD8D8D0), (0xE8B33A, 0x8A5A3C), (0x5C8F55, 0x3E4A44),
    ]

    private static func boxcar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, boxcarPaints.count)
        return make("f0-\(v)") { m in
            let body = rgb(boxcarPaints[v].0), roof = rgb(boxcarPaints[v].1)
            carBase(m, deck: ink)
            m.block(0, 0.22, 0, 0.46, 0.4, 1.15, body)
            m.block(0, 0.25, 0, 0.475, 0.34, 0.3, body * 0.72)  // sliding door
            for z: Float in [-0.4, 0.4] { m.block(0, 0.24, z, 0.47, 0.36, 0.025, body * 0.82) }
            m.block(0, 0.62, 0, 0.48, 0.04, 1.19, roof)
            m.block(0, 0.66, 0, 0.12, 0.015, 1.1, roof * 0.8)  // roof walk
        }
    }

    private static let tankerPaints: [UInt32] = [0xC9CDD2, 0xF2F0EA, 0x34343C]

    private static func tanker(_ variant: Int) -> SCNNode {
        let v = wrap(variant, tankerPaints.count)
        return make("f1-\(v)") { m in
            let tank = rgb(tankerPaints[v])
            let trim = v == 2 ? rgb(0xF2C14E) : rgb(0x55555F)
            carBase(m, deck: ink)
            for z: Float in [-0.36, 0.36] { m.block(0, 0.22, z, 0.3, 0.08, 0.1, ink) }  // saddles
            let r: Float = 0.18, l: Float = 1.12
            m.lathe(V3(0, 0.42, -l / 2),
                    [(0, 0), (0.1, 0.008), (0.15, 0.03), (r, 0.08), (r, l - 0.08), (0.15, l - 0.03), (0.1, l - 0.008), (0, l)],
                    14, tank, axis: 2)
            m.lathe(V3(0, 0.42, -0.2), [(r + 0.006, 0), (r + 0.006, 0.03)], 14, trim, axis: 2)
            m.lathe(V3(0, 0.42, 0.17), [(r + 0.006, 0), (r + 0.006, 0.03)], 14, trim, axis: 2)
            m.lathe(V3(0, 0.56, 0), [(0.08, 0), (0.08, 0.08), (0.065, 0.11), (0, 0.12)], 10, tank * 0.85)
            m.block(0, 0.6, 0, 0.26, 0.012, 0.2, trim)  // walkway around dome
        }
    }

    private static let hopperPaints: [UInt32] = [0x8C8F94, 0x6E7378, 0x9A7B5C, 0x5A6E8C]

    private static func hopper(_ variant: Int) -> SCNNode {
        let v = wrap(variant, hopperPaints.count)
        return make("f2-\(v)") { m in
            let body = rgb(hopperPaints[v])
            let coal = rgb(0x26262B), coalHi = rgb(0x3A3A42)
            carBase(m, deck: ink)
            m.block(0, 0.04, 0, 0.28, 0.1, 0.28, body * 0.75)  // discharge chute
            for sx: Float in [-0.215, 0.215] { m.block(sx, 0.22, 0, 0.03, 0.34, 1.15, body) }
            for s: Float in [-1, 1] { m.block(0, 0.22, s * 0.56, 0.4, 0.34, 0.03, body) }
            for z: Float in [-0.3, 0, 0.3] {
                for sx: Float in [-0.236, 0.236] { m.block(sx, 0.22, z, 0.012, 0.34, 0.035, body * 0.8) }
            }
            m.block(0, 0.22, 0, 0.4, 0.3, 1.09, coal)
            for z: Float in [-0.36, 0, 0.36] { m.pyramid(0, 0.52, z, 0.38, 0.13, 0.34, z == 0 ? coalHi : coal) }
        }
    }

    private static let logPaints: [(UInt32, UInt32)] = [  // bark, deck
        (0x7A5034, 0x9A6B43), (0x8E6040, 0x6A4630), (0x6A4A33, 0xA9483A),
    ]

    private static func logCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, logPaints.count)
        return make("f3-\(v)") { m in
            let bark = rgb(logPaints[v].0), deck = rgb(logPaints[v].1)
            let cut = rgb(0xE6C08E)
            carBase(m, deck: deck)
            for z: Float in [-0.5, -0.17, 0.17, 0.5] {
                for sx: Float in [-0.215, 0.215] { m.block(sx, 0.22, z, 0.03, 0.29, 0.035, ink) }
            }
            let r: Float = 0.065, l: Float = 1.1
            let dy = (2 * r * 2 * r - r * r).squareRoot()
            let logs: [V2] = [V2(-0.13, 0.22 + r), V2(0, 0.22 + r), V2(0.13, 0.22 + r),
                              V2(-0.065, 0.22 + r + dy), V2(0.065, 0.22 + r + dy)]
            for p in logs {
                m.lathe(V3(p.x, p.y, -l / 2), [(r, 0), (r, l)], 8, bark, axis: 2)
                m.lathe(V3(p.x, p.y, -l / 2), [(0, 0), (r, 0)], 8, cut, axis: 2)
                m.lathe(V3(p.x, p.y, l / 2), [(r, 0), (0, 0)], 8, cut, axis: 2)
            }
        }
    }

    private static let containerColours: [UInt32] = [0xD9443A, 0x3F74C4, 0xF2C14E, 0x4AA36A, 0xEE8232, 0xF4F1EA, 0x8C6BC2, 0x3BA8A0]

    /// A ribbed shipping container whose bottom centre is at (x, y, z), length along z.
    private static func container(_ m: MeshBuilder, _ x: Float, _ y: Float, _ z: Float, w: Float, h: Float, l: Float, _ c: V3, ribs: Int) {
        let top = simd_min(c * 1.15 + V3(0.03, 0.03, 0.03), V3(1, 1, 1))
        m.block(x, y, z, w, h, l, c, top: top)
        guard ribs > 0 else { return }
        for i in 0..<ribs {
            let rz = z - l / 2 + l * (Float(i) + 0.5) / Float(ribs)
            m.block(x, y + 0.02, rz, w + 0.012, h - 0.04, 0.025, c * 0.78)
        }
    }

    private static func containerCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, containerColours.count * 3)
        return make("f4-\(v)") { m in
            let n = containerColours.count
            carBase(m, deck: rgb(0x4A5260), deckTop: rgb(0x5A6270))
            let c0 = rgb(containerColours[v % n]), c1 = rgb(containerColours[(v + 3) % n])
            if (v / n) % 3 == 2 {
                container(m, 0, 0.22, 0, w: 0.44, h: 0.32, l: 1.12, c0, ribs: 5)
            } else {
                container(m, 0, 0.22, -0.285, w: 0.44, h: 0.32, l: 0.54, c0, ribs: 3)
                container(m, 0, 0.22, 0.285, w: 0.44, h: 0.32, l: 0.54, c1, ribs: 3)
            }
        }
    }

    private static let gondolaPaints: [UInt32] = [0x4F8A5B, 0x56708F, 0x8A5A3C, 0xC2583A]

    private static func gondola(_ variant: Int) -> SCNNode {
        let v = wrap(variant, gondolaPaints.count * 2)
        return make("f5-\(v)") { m in
            let body = rgb(gondolaPaints[v % gondolaPaints.count])
            carBase(m, deck: ink)
            for sx: Float in [-0.215, 0.215] { m.block(sx, 0.22, 0, 0.03, 0.24, 1.15, body) }
            for s: Float in [-1, 1] { m.block(0, 0.22, s * 0.56, 0.4, 0.24, 0.03, body) }
            for z: Float in [-0.29, 0.29] {
                for sx: Float in [-0.236, 0.236] { m.block(sx, 0.22, z, 0.012, 0.24, 0.035, body * 0.8) }
            }
            if v < gondolaPaints.count {
                // Heap of sand
                let sand = rgb(0xE3C27A)
                m.block(0, 0.22, 0, 0.4, 0.18, 1.09, sand)
                m.gable(0, 0.4, 0, 0.4, 0.12, 1.09, sand * 1.06, end: sand)
            } else {
                // Wooden crates
                let side = woodLight, top = rgb(0xE0B07A)
                m.block(0, 0.22, -0.36, 0.34, 0.3, 0.32, side, top: top)
                m.block(0.02, 0.22, 0.02, 0.3, 0.26, 0.34, side * 0.9, top: top)
                m.block(-0.01, 0.22, 0.37, 0.34, 0.3, 0.3, side, top: top)
                m.block(0, 0.52, -0.36, 0.2, 0.14, 0.2, side * 0.95, top: top)
            }
        }
    }

    static func caboose() -> SCNNode {
        make("caboose") { m in
            let body = rgb(0xD24A3A), roof = rgb(0x3A3A44), rail = gold
            carBase(m, deck: ink)
            m.block(0, 0.22, 0, 0.46, 0.3, 0.96, body)
            for z: Float in [-0.25, 0.25] { m.block(0, 0.34, z, 0.475, 0.1, 0.14, glass) }
            for s: Float in [-1, 1] { m.block(0, 0.24, s * 0.48, 0.14, 0.24, 0.012, glass) }  // end doors
            m.block(0, 0.52, 0, 0.5, 0.04, 1.04, roof)
            // Cupola
            m.block(0, 0.56, 0, 0.34, 0.1, 0.3, body)
            m.block(0, 0.59, 0, 0.35, 0.05, 0.31, glass)
            m.block(0, 0.66, 0, 0.38, 0.035, 0.36, roof)
            // Stove pipe
            cyl(m, V3(0, 0.56, -0.38), 0.025, 0.1, ink, axis: 1, segs: 6, sharp: false)
            // End platform railings
            for s: Float in [-1, 1] {
                let z = s * 0.555
                m.block(0, 0.38, z, 0.42, 0.025, 0.025, rail)
                for sx: Float in [-0.2, 0.2] { m.block(sx, 0.22, z, 0.025, 0.18, 0.025, rail) }
            }
        }
    }

    // MARK: - Road vehicles

    private static let carPaints: [(UInt32, UInt32)] = [  // body, roof
        (0xE0483C, 0xF4F1EA), // red
        (0xF4C13A, 0x3A3A44), // yellow (taxi for the hatchback)
        (0x3F7FD6, 0xF4F1EA), // blue
        (0xF4F1EA, 0xE0483C), // white
        (0x7FD3B0, 0xF4F1EA), // mint
        (0xF08A3A, 0x3A3A44), // orange
        (0x9A78D0, 0xF4F1EA), // purple
    ]

    private static let roadLengths: [Float] = [0.62, 0.68, 1.05, 1.0, 0.75]

    static func roadLength(_ kind: Int) -> Float { roadLengths[wrap(kind, roadKinds)] }

    static func roadVehicle(_ kind: Int, _ variant: Int) -> SCNNode {
        switch wrap(kind, roadKinds) {
        case 0: return smallCar(variant)
        case 1: return hatchback(variant)
        case 2: return bus(variant)
        case 3: return truck(variant)
        default: return pickupOrVan(variant)
        }
    }

    private static func bumpers(_ m: MeshBuilder, half: Float, depth: Float) {
        for s: Float in [-1, 1] { m.block(0, 0.05, s * (half - depth / 2), 0.33, 0.05, depth, bumperGrey) }
    }

    private static func smallCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, carPaints.count)
        return make("r0-\(v)") { m in
            let body = rgb(carPaints[v].0), roof = rgb(carPaints[v].1)
            roadAxles(m, [-0.18, 0.18], r: 0.065)
            m.block(0, 0.06, 0, 0.32, 0.14, 0.56, body)
            bumpers(m, half: 0.31, depth: 0.04)
            m.block(0, 0.2, -0.04, 0.28, 0.12, 0.32, body)
            m.block(0, 0.215, -0.04, 0.29, 0.075, 0.33, glass)
            m.block(0, 0.32, -0.04, 0.29, 0.03, 0.33, roof)
            lights(m, front: 0.28, back: -0.28, y: 0.13)
        }
    }

    private static func hatchback(_ variant: Int) -> SCNNode {
        let v = wrap(variant, carPaints.count)
        return make("r1-\(v)") { m in
            let body = rgb(carPaints[v].0), roof = rgb(carPaints[v].1)
            let taxi = v == 1
            roadAxles(m, [-0.2, 0.2], r: 0.065)
            m.block(0, 0.06, 0, 0.32, 0.14, 0.62, body)
            bumpers(m, half: 0.34, depth: 0.04)
            m.block(0, 0.2, -0.07, 0.29, 0.13, 0.44, body)
            m.block(0, 0.215, -0.07, 0.3, 0.08, 0.45, glass)
            m.block(0, 0.33, -0.07, 0.3, 0.03, 0.45, taxi ? body : roof)
            if taxi {
                m.block(0, 0.11, 0, 0.325, 0.035, 0.5, ink)                       // side stripe
                m.block(0, 0.36, -0.05, 0.13, 0.045, 0.07, white, top: tailLamp) // roof sign
            }
            lights(m, front: 0.31, back: -0.31, y: 0.14)
        }
    }

    private static let busPaints: [(UInt32, UInt32, UInt32)] = [  // body, roof, stripe
        (0xF4C13A, 0xF4F1EA, 0x3A3A44),
        (0xE0483C, 0xF4F1EA, 0xF4F1EA),
    ]

    private static func bus(_ variant: Int) -> SCNNode {
        let v = wrap(variant, busPaints.count)
        return make("r2-\(v)") { m in
            let (bc, rc, sc) = busPaints[v]
            let body = rgb(bc), roof = rgb(rc), stripe = rgb(sc)
            roadAxles(m, [-0.3, 0.32], r: 0.075)
            m.block(0, 0.06, 0, 0.34, 0.38, 1.01, body)
            bumpers(m, half: 0.525, depth: 0.03)
            m.block(0, 0.17, 0, 0.345, 0.04, 1.015, stripe)
            m.block(0, 0.26, -0.02, 0.35, 0.1, 0.9, glass)
            m.block(0, 0.2, 0.5, 0.3, 0.18, 0.02, glass)    // windscreen
            m.block(0, 0.27, -0.5, 0.26, 0.09, 0.02, glass) // rear window
            m.block(-0.171, 0.08, 0.36, 0.012, 0.3, 0.12, glass) // door (kerb side, -x)
            m.block(0, 0.44, 0, 0.32, 0.03, 0.95, roof)
            lights(m, front: 0.505, back: -0.505, y: 0.1, x: 0.12)
        }
    }

    private static let truckPaints: [(UInt32, UInt32)] = [  // cab, box
        (0xE0483C, 0xF4F1EA), (0x3F7FD6, 0xF4F1EA), (0x4AA36A, 0xF4C13A),
        (0xF08A3A, 0xF4F1EA), (0xF4C13A, 0x3F7FD6), (0xF4F1EA, 0xE0483C),
    ]

    private static func truck(_ variant: Int) -> SCNNode {
        let v = wrap(variant, truckPaints.count)
        return make("r3-\(v)") { m in
            let cab = rgb(truckPaints[v].0), box = rgb(truckPaints[v].1)
            roadAxles(m, [-0.38, -0.24, 0.36], r: 0.07)
            m.block(0, 0.06, -0.02, 0.28, 0.06, 0.92, ink)
            // Cab
            m.block(0, 0.06, 0.355, 0.32, 0.32, 0.23, cab)
            m.block(0, 0.26, 0.355, 0.33, 0.08, 0.24, glass)
            m.block(0, 0.38, 0.355, 0.32, 0.03, 0.23, cab * 0.8)
            m.block(0, 0.05, 0.48, 0.33, 0.05, 0.04, bumperGrey)
            for sx: Float in [-0.1, 0.1] { m.block(sx, 0.12, 0.4704, 0.06, 0.04, 0.012, lamp) }
            // Cargo box
            m.block(0, 0.12, -0.2, 0.34, 0.36, 0.58, box, top: simd_min(box * 1.08, V3(1, 1, 1)))
            m.block(0, 0.2, -0.2, 0.345, 0.05, 0.585, cab)
            for sx: Float in [-0.12, 0.12] { m.block(sx, 0.14, -0.494, 0.05, 0.035, 0.012, tailLamp) }
        }
    }

    private static let vanPaints: [UInt32] = [0xF4F1EA, 0xE0483C, 0x7FD3B0, 0x3F7FD6, 0xF4C13A]

    private static func pickupOrVan(_ variant: Int) -> SCNNode {
        let v = wrap(variant, vanPaints.count * 2)
        return make("r4-\(v)") { m in
            let body = rgb(vanPaints[v % vanPaints.count])
            let isVan = (v + v / vanPaints.count) % 2 == 0
            roadAxles(m, [-0.22, 0.22], r: 0.068)
            m.block(0, 0.06, 0, 0.32, 0.13, 0.71, body)
            bumpers(m, half: 0.375, depth: 0.04)
            if isVan {
                m.block(0, 0.19, -0.08, 0.32, 0.2, 0.55, body)
                m.block(0, 0.27, 0.07, 0.33, 0.08, 0.27, glass)
                m.block(0, 0.39, -0.08, 0.31, 0.025, 0.53, body == white ? red : white)
                m.block(0, 0.13, 0, 0.325, 0.03, 0.715, body == white ? rgb(0x3F7FD6) : white)
            } else {
                m.block(0, 0.19, 0, 0.3, 0.16, 0.24, body)
                m.block(0, 0.21, 0, 0.31, 0.08, 0.25, glass)
                m.block(0, 0.35, 0, 0.31, 0.03, 0.25, body * 0.8)
                // Load bed
                m.block(0, 0.19, -0.225, 0.27, 0.006, 0.21, rgb(0x4A4A55))
                for sx: Float in [-0.1475, 0.1475] { m.block(sx, 0.19, -0.235, 0.025, 0.08, 0.23, body) }
                m.block(0, 0.19, -0.3425, 0.32, 0.08, 0.025, body)
                m.block(0, 0.196, -0.23, 0.15, 0.12, 0.13, woodLight, top: rgb(0xE0B07A))
            }
            lights(m, front: 0.355, back: -0.355, y: 0.14)
        }
    }

    // MARK: - Boats

    /// Convex hull outline in (x, z): square-ish stern, pointed bow at +z.
    private static func hullOutline(w: Float, stern: Float, shoulder: Float, bow: Float) -> [V2] {
        let mid = shoulder + (bow - shoulder) * 0.55
        return [V2(-w * 0.95, stern), V2(w * 0.95, stern), V2(w, shoulder), V2(w * 0.66, mid),
                V2(0, bow), V2(-w * 0.66, mid), V2(-w, shoulder)]
    }

    /// Two-tone hull: tapered bottom from -0.06 to `split`, straight topsides up to `top`.
    private static func hull(_ m: MeshBuilder, _ o: [V2], split: Float, top: Float, bottom: V3, side: V3, deck: V3, taper: Float = 0.6) {
        m.extrude(o, -0.06, split, bottom, bottomScale: taper)
        m.extrude(o, split, top, side, top: deck)
    }

    static func boat(_ kind: Int, _ variant: Int) -> SCNNode {
        switch wrap(kind, boatKinds) {
        case 0: return sailboat(variant)
        case 1: return tugboat(variant)
        case 2: return cargoShip(variant)
        default: return smallBoat(variant)
        }
    }

    private static let sailPaints: [(UInt32, UInt32)] = [  // hull, jib
        (0xD9443A, 0xF2C14E), (0x3F74C4, 0xD9443A), (0xF4F1EA, 0x3F74C4), (0xF2C14E, 0xEE8232), (0x3BA8A0, 0xF29BB6),
    ]

    private static func sailboat(_ variant: Int) -> SCNNode {
        let v = wrap(variant, sailPaints.count)
        return make("b0-\(v)") { m in
            let hc = rgb(sailPaints[v].0), jib = rgb(sailPaints[v].1)
            let o = hullOutline(w: 0.18, stern: -0.48, shoulder: 0.05, bow: 0.52)
            hull(m, o, split: 0.03, top: 0.1, bottom: hc, side: hc == white ? rgb(0x3F74C4) : white, deck: rgb(0xD9B27C))
            m.block(0, 0.1, -0.2, 0.2, 0.07, 0.22, white, top: rgb(0xD9B27C)) // cabin
            m.block(0, 0.12, -0.2, 0.205, 0.03, 0.18, glass)
            // Mast and boom
            cyl(m, V3(0, 0.1, 0.08), 0.018, 0.86, rgb(0x8A6A4A), axis: 1, segs: 6, sharp: false)
            m.block(0, 0.18, -0.17, 0.025, 0.025, 0.5, rgb(0x8A6A4A))
            // Sails (both sides)
            let sailWhite = rgb(0xFAF8F2)
            let main = [V3(0, 0.21, 0.06), V3(0, 0.93, 0.06), V3(0, 0.21, -0.42)]
            let fore = [V3(0, 0.85, 0.1), V3(0, 0.16, 0.45), V3(0, 0.2, 0.1)]
            for sx: Float in [-1, 1] {
                m.face(main, sailWhite, out: V3(sx, 0, 0))
                m.face(fore, jib, out: V3(sx, 0, 0))
            }
        }
    }

    private static let tugPaints: [(UInt32, UInt32)] = [  // superstructure/topsides colour, funnel band
        (0xD9443A, 0xF2C14E), (0xEE8232, 0x34343C), (0x3F74C4, 0xF2C14E), (0x4AA36A, 0xF4F1EA), (0xF2C14E, 0xD9443A),
    ]

    private static func tugboat(_ variant: Int) -> SCNNode {
        let v = wrap(variant, tugPaints.count)
        return make("b1-\(v)") { m in
            let main = rgb(tugPaints[v].0), band = rgb(tugPaints[v].1)
            let o = hullOutline(w: 0.21, stern: -0.43, shoulder: 0.08, bow: 0.46)
            hull(m, o, split: 0.05, top: 0.16, bottom: ink, side: main, deck: rgb(0xB8A58A), taper: 0.7)
            m.extrude(o.map { $0 * 1.05 }, 0.06, 0.11, rgb(0x2A2A30))  // rubber fender
            // Deckhouse and wheelhouse
            m.block(0, 0.16, -0.06, 0.3, 0.1, 0.36, white)
            m.block(0, 0.26, 0.03, 0.26, 0.14, 0.2, white)
            m.block(0, 0.31, 0.03, 0.27, 0.06, 0.21, glass)
            m.block(0, 0.4, 0.03, 0.3, 0.03, 0.24, main)
            // Funnel
            cyl(m, V3(0, 0.26, -0.15), 0.06, 0.2, main, axis: 1, segs: 10, sharp: false)
            m.lathe(V3(0, 0.38, -0.15), [(0.062, 0), (0.062, 0.04)], 10, band)
            m.lathe(V3(0, 0.46, -0.15), [(0.062, 0), (0.062, 0.002), (0, 0.002)], 10, ink)
            // Tow bollard at the stern
            cyl(m, V3(0, 0.16, -0.34), 0.03, 0.06, ink, axis: 1, segs: 8, sharp: false)
        }
    }

    private static let shipPaints: [(UInt32, UInt32)] = [  // topsides, funnel
        (0x34507A, 0xF2C14E), (0x2E6B4F, 0xD9443A), (0x3A3A44, 0xEE8232), (0xD9443A, 0x3F74C4), (0x3F7FD6, 0xF4F1EA),
    ]

    private static func cargoShip(_ variant: Int) -> SCNNode {
        let v = wrap(variant, shipPaints.count * 3)
        return make("b2-\(v)") { m in
            let side = rgb(shipPaints[v % shipPaints.count].0), funnel = rgb(shipPaints[v % shipPaints.count].1)
            let bottom = v % shipPaints.count == 3 ? ink : rgb(0xB0403A)
            let o = hullOutline(w: 0.3, stern: -1.1, shoulder: 0.55, bow: 1.1)
            hull(m, o, split: 0.07, top: 0.22, bottom: bottom, side: side, deck: rgb(0x9A968E), taper: 0.8)
            // Raised forecastle
            m.extrude([V2(-0.23, 0.72), V2(0.23, 0.72), V2(0.18, 0.85), V2(0.1, 0.97), V2(0, 1.04), V2(-0.1, 0.97), V2(-0.18, 0.85)],
                      0.22, 0.27, side, top: rgb(0x9A968E))
            // Container stacks
            var rng = RNG(UInt64(v) &* 0x9E37 &+ 17)
            let n = containerColours.count
            for z: Float in [-0.56, -0.21, 0.14, 0.49] {
                for x: Float in [-0.13, 0.13] {
                    let levels = 1 + rng.int(3)
                    for l in 0..<levels {
                        let c = rgb(containerColours[rng.int(n)])
                        container(m, x, 0.22 + Float(l) * 0.125, z, w: 0.24, h: 0.12, l: 0.32, c, ribs: 0)
                    }
                }
            }
            // Bridge at the stern
            m.block(0, 0.22, -0.88, 0.48, 0.3, 0.26, white)
            m.block(0, 0.43, -0.88, 0.49, 0.06, 0.27, glass)
            m.block(0, 0.52, -0.87, 0.54, 0.025, 0.28, rgb(0xC8C4BC))
            cyl(m, V3(0, 0.545, -0.95), 0.065, 0.14, funnel, axis: 1, segs: 10, sharp: false)
            m.lathe(V3(0, 0.645, -0.95), [(0.067, 0), (0.067, 0.04), (0, 0.04)], 10, ink)
        }
    }

    private static let smallBoatPaints: [(UInt32, UInt32)] = [  // hull, rim
        (0xF4F1EA, 0x3F74C4), (0x4AA36A, 0xF4F1EA), (0xD9443A, 0xF4F1EA), (0xF2C14E, 0x3F74C4), (0x3F74C4, 0xF2C14E),
    ]

    private static func smallBoat(_ variant: Int) -> SCNNode {
        let v = wrap(variant, smallBoatPaints.count)
        return make("b3-\(v)") { m in
            let hc = rgb(smallBoatPaints[v].0), rim = rgb(smallBoatPaints[v].1)
            let o = hullOutline(w: 0.15, stern: -0.28, shoulder: 0.0, bow: 0.3)
            m.extrude(o, -0.05, 0.08, hc, top: rim, bottomScale: 0.6)
            m.extrude(o.map { $0 * 0.8 + V2(0, -0.005) }, 0.0, 0.084, hc, top: rgb(0xC9935A))  // inside floor
            for z: Float in [-0.12, 0.08] { m.block(0, 0.084, z, 0.22, 0.02, 0.06, woodDark) }     // thwarts
            for sx: Float in [-0.055, 0.055] { m.block(sx, 0.104, -0.02, 0.025, 0.012, 0.36, rgb(0xE0B07A)) } // oars
            m.block(0, 0.04, -0.295, 0.07, 0.11, 0.05, ink)  // little outboard motor
        }
    }
}
