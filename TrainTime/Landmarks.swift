import SceneKit
import simd

/// The fun places: farm, castle, fairground, dinosaur park and so on. Each needs a patch of
/// fairly even ground, which it levels, and is drawn in local coordinates around the middle
/// of that patch with its front towards +z, the side the overview camera sees.
extension Gen {
    private struct Landmark {
        /// Size in tiles across (x) and deep (z).
        let w: Int, d: Int
        let floor: V3?
        let draw: (Gen) -> () -> Void
    }

    private static let grass = rgb(0xA9CF74)
    private static let earth = rgb(0xCFA878)
    private static let concrete = rgb(0xD9D5CC)

    /// Neighbouring regions use different stretches of this list and share at most two places,
    /// so there is always something new next door. The order spreads similar places apart.
    private static let meadow: [Landmark] = [
        Landmark(w: 8, d: 6, floor: grass, draw: Gen.farm),
        Landmark(w: 6, d: 6, floor: grass, draw: Gen.castle),
        Landmark(w: 7, d: 6, floor: earth, draw: Gen.constructionSite),
        Landmark(w: 5, d: 4, floor: grass, draw: Gen.playground),
        Landmark(w: 7, d: 6, floor: rgb(0x9CC66A), draw: Gen.dinosaurPark),
        Landmark(w: 8, d: 6, floor: rgb(0xEBDDB8), draw: Gen.fairground),
        Landmark(w: 5, d: 4, floor: nil, draw: Gen.campsite),
        Landmark(w: 5, d: 5, floor: concrete, draw: Gen.launchPad),
        Landmark(w: 5, d: 4, floor: nil, draw: Gen.mushroomVillage),
        Landmark(w: 7, d: 6, floor: grass, draw: Gen.zoo),
        Landmark(w: 6, d: 4, floor: grass, draw: Gen.footballPitch),
        Landmark(w: 6, d: 6, floor: grass, draw: Gen.raceTrack),
        Landmark(w: 5, d: 3, floor: nil, draw: Gen.windFarm),
        Landmark(w: 9, d: 4, floor: grass, draw: Gen.airfield),
        Landmark(w: 5, d: 2, floor: nil, draw: Gen.rainbow),
        Landmark(w: 5, d: 4, floor: concrete, draw: Gen.fireStation),
        Landmark(w: 5, d: 4, floor: grass, draw: Gen.orchard),
    ]
    private static let perRegion = 6

    func landmarks() {
        let n = Gen.meadow.count
        let first = ((rx &* 4 &+ rz &* 8) % n + n) % n
        for k in 0..<Gen.perRegion { place(Gen.meadow[(first + k) % n], levels: 1...4) }
        if (rx &+ rz) & 1 == 0 { place(Landmark(w: 5, d: 4, floor: nil, draw: Gen.beachParty), levels: 0...0) }
        if (rx &+ rz) & 1 != 0 { place(Landmark(w: 5, d: 4, floor: nil, draw: Gen.mine), levels: 5...7) }
        place(Landmark(w: 5, d: 4, floor: nil, draw: Gen.snowCamp), levels: 8...9)
        shoreLighthouse()
        windmills()
    }

    // MARK: Siting

    /// Looks for a spot (a bounded number of tries), levels it and draws the landmark there.
    private func place(_ l: Landmark, levels: ClosedRange<Int>) {
        for _ in 0..<70 {
            let turned = rng.chance(0.5)          // front towards +x instead of +z
            let w = turned ? l.d : l.w, d = turned ? l.w : l.d
            let i0 = 1 + rng.int(R - 2 - w), j0 = 1 + rng.int(R - 2 - d)
            let base = level(i0 + w / 2, j0 + d / 2)
            guard levels.contains(base), fits(i0, j0, w, d, base) else { continue }
            for j in j0..<(j0 + d) {
                for i in i0..<(i0 + w) {
                    let k = i + j * R
                    lv[(i + 1) + (j + 1) * G] = Int8(base)
                    occ[k] = true; town[k] = false; field[k] = false
                    topCol[k] = l.floor ?? Pal.level[base]
                }
            }
            let c = V3(ox + Float(i0) + Float(w) / 2, Float(base) * World.step, oz + Float(j0) + Float(d) / 2)
            at(c, yaw: turned ? .pi / 2 : 0, l.draw(self))
            return
        }
    }

    /// All land, within a step of `base`, and clear of tracks (tunnels too), roads and other things.
    private func fits(_ i0: Int, _ j0: Int, _ w: Int, _ d: Int, _ base: Int) -> Bool {
        for j in j0..<(j0 + d) {
            for i in i0..<(i0 + w) {
                let L = level(i, j)
                if L < 0 || abs(L - base) > 1 || dst(i, j) < 2.2 || occ[i + j * R] { return false }
            }
        }
        for j in stride(from: j0, through: j0 + d, by: 1) {
            for i in stride(from: i0, through: i0 + w, by: 1) {
                let x = ox + Float(i), z = oz + Float(j)
                if excluded(x, z) || World.railDist(x, z) < 2.2 { return false }
            }
        }
        return true
    }

    /// Runs `body` with everything drawn relative to `p`, facing `yaw`.
    private func at(_ p: V3, yaw: Float, _ body: () -> Void) {
        for m in [mb, ground, tiny] { m.setXf(at: p, yaw: yaw) }
        frame = (p, yaw)
        body()
        for m in [mb, ground, tiny] { m.resetXf() }
    }

    /// A part of the current landmark that keeps turning about `axis`, `period` seconds a turn.
    private func spinner(_ p: V3, axis: V3, period: TimeInterval, _ build: (MeshBuilder) -> Void) {
        let m = MeshBuilder()
        build(m)
        turning(SCNNode(geometry: m.geometry()), p, axis: axis, period: period)
    }

    private func turning(_ part: SCNNode, _ p: V3, axis: V3, period: TimeInterval) {
        part.simdPosition = p
        part.runAction(.repeatForever(.rotate(by: 2 * .pi, around: SCNVector3(axis), duration: period)))
        attach(part)
    }

    private func attach(_ n: SCNNode) {
        let holder = SCNNode()
        holder.simdPosition = frame.p
        holder.simdEulerAngles = V3(0, frame.yaw, 0)
        holder.addChildNode(n)
        moving.append(holder)
    }

    private func park(_ kind: RoadKind, _ x: Float, _ z: Float, yaw: Float) {
        let n = Vehicles.roadVehicle(kind, rng.int(60))
        n.simdPosition = V3(x, 0, z)
        n.simdEulerAngles = V3(0, yaw, 0)
        attach(n)
        rides.append(ModelRide(node: n, size: kind.length / 2))
    }

    // MARK: Shared bits

    private func fence(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float, _ c: V3 = Toy.white, h: Float = 0.2) {
        for (a, b) in [(V2(x0, z0), V2(x1, z0)), (V2(x1, z0), V2(x1, z1)), (V2(x1, z1), V2(x0, z1)), (V2(x0, z1), V2(x0, z0))] {
            let n = max(1, Int(simd_distance(a, b) / 0.5))
            for i in 0..<n {
                let p = a + (b - a) * (Float(i) / Float(n))
                mb.block(p.x, 0, p.y, 0.04, h, 0.04, c)
            }
            for y in [h * 0.45, h * 0.85] { mb.beam(V3(a.x, y, a.y), V3(b.x, y, b.y), 0.025, c) }
        }
    }

    private func tree(_ x: Float, _ z: Float, _ s: Float, _ leaf: V3) {
        mb.placed(V3(x, 0, z), scale: s) {
            mb.lathe(V3(0, 0, 0), Shp.trunk, 5, Pal.trunk)
            mb.lathe(V3(0, 0.15, 0), Shp.crown, 8, leaf)
        }
    }

    private func pond(_ x: Float, _ z: Float, _ rx: Float, _ rz: Float) {
        for (g, y, c) in [(Float(1.12), Float(0.012), rgb(0xE9D6A4)), (1, 0.02, rgb(0x6FC9DA))] {
            let ring = (0..<12).map { i -> V3 in
                let a = Float(i) / 12 * 2 * .pi
                return V3(x + cos(a) * rx * g, y, z + sin(a) * rz * g)
            }
            ground.face(ring, c, out: V3(0, 1, 0))
        }
    }

    private func patch(_ x: Float, _ z: Float, _ w: Float, _ d: Float, _ c: V3, y: Float = 0.01) {
        ground.face([V3(x - w / 2, y, z - d / 2), V3(x + w / 2, y, z - d / 2), V3(x + w / 2, y, z + d / 2), V3(x - w / 2, y, z + d / 2)], c, out: V3(0, 1, 0))
    }

    private func people(_ n: Int, _ x: ClosedRange<Float>, _ z: ClosedRange<Float>) {
        for _ in 0..<n {
            let p = V3(rng.range(x.lowerBound, x.upperBound), 0, rng.range(z.lowerBound, z.upperBound))
            somebody(p, scale: rng.range(0.75, 1.05))
        }
    }

    private func somebody(_ p: V3, scale: Float = 1, hat: V3? = nil) {
        mb.placed(p, yaw: rng.f() * 6.28, scale: scale) {
            mb.person(rng.pick(Toy.bright), rng.pick([Toy.blue, Toy.ink, Toy.wood, Toy.green]), hat: hat, skin: rng.pick(Toy.skin))
        }
    }

    // MARK: Places

    func farm() {
        // Barn with a hipped red roof, white trim and big doors.
        mb.placed(V3(-2.4, 0, -1.4)) {
            mb.block(0, 0, 0, 1.5, 0.75, 1.5, Toy.red)
            mb.gable(0, 0.75, 0, 1.66, 0.6, 1.6, rgb(0x7E3A32), end: Toy.red)
            mb.block(0, 0, 0.755, 0.6, 0.55, 0.02, Toy.white)
            for x: Float in [-0.14, 0.14] { mb.block(x, 0.03, 0.765, 0.25, 0.48, 0.02, rgb(0xB23A30)) }
            mb.beam(V3(-0.27, 0.05, 0.78), V3(0.27, 0.5, 0.78), 0.03, Toy.white)
            mb.beam(V3(0.27, 0.05, 0.78), V3(-0.27, 0.5, 0.78), 0.03, Toy.white)
            mb.block(0, 0.82, 0.755, 0.22, 0.2, 0.02, Toy.white)
        }
        for (x, h) in [(-3.5, 1.5), (-1.25, 1.2)] as [(Float, Float)] {
            mb.drum(V3(x, 0, -2.2), 0.32, h, Toy.steel, segs: 10)
            mb.lathe(V3(x, h, -2.2), [(0.33, 0), (0.25, 0.17), (0, 0.27)], 10, Toy.blue)
        }
        // Paddock.
        fence(-0.5, -2.7, 3.7, 0.2)
        for _ in 0..<3 { animal(0.0...1.4, -2.3 ... -0.2) { self.mb.cow(self.rng.chance(0.5) ? Toy.ink : rgb(0xA8683A)) } }
        for _ in 0..<4 { animal(1.6...3.3, -1.2 ... -0.2) { self.mb.sheep() } }
        animal(1.8...3.2, -2.3 ... -1.7) { self.mb.horse(rgb(0xA8683A), Toy.ink) }
        // Pig pen with mud, duck pond, chickens.
        patch(-2.9, 1.7, 1.6, 1.3, rgb(0x9A7350))
        fence(-3.7, 1.05, -2.1, 2.35, Toy.wood, h: 0.16)
        for _ in 0..<4 { animal(-3.5 ... -2.4, 1.3...2.1) { self.mb.pig() } }
        pond(-0.7, 1.7, 0.9, 0.7)
        for (x, z) in [(-0.9, 1.5), (-0.5, 1.8), (-0.8, 2.0)] as [(Float, Float)] { mb.placed(V3(x, 0.02, z), yaw: rng.f() * 6.28) { mb.duck(rng.chance(0.4) ? Toy.white : Toy.yellow) } }
        for _ in 0..<5 { animal(-3 ... -1.4, -0.4...0.7) { self.mb.chicken() } }
        // Vegetable patch with pumpkins, carrots and a scarecrow.
        patch(2.1, 1.6, 2.9, 2.1, rgb(0x9A7350))
        for r in 0..<4 {
            let z = 0.85 + Float(r) * 0.5
            for c in 0..<7 {
                let x = 0.9 + Float(c) * 0.4
                if r % 2 == 0 { mb.ball(V3(x, 0.07, z), 0.09, Toy.orange, ry: 0.07, segs: 6) } else { tiny.cone(V3(x, 0.01, z), 0.07, 0.15, Toy.green, segs: 5) }
            }
        }
        mb.placed(V3(2.2, 0, 1.6)) {
            mb.block(0, 0, 0, 0.03, 0.5, 0.03, Toy.wood)
            mb.block(0, 0.32, 0, 0.5, 0.03, 0.03, Toy.wood)
            mb.block(0, 0.24, 0, 0.17, 0.2, 0.08, Toy.blue)
            mb.ball(V3(0, 0.53, 0), 0.075, rgb(0xEAD480), segs: 7)
            mb.cone(V3(0, 0.56, 0), 0.14, 0.17, Toy.wood)
        }
        park(.tractor, -1.2, 0.3, yaw: 0.9)
        somebody(V3(-1.9, 0, 0.6), hat: rgb(0xEAD480))
    }

    private func animal(_ x: ClosedRange<Float>, _ z: ClosedRange<Float>, _ draw: () -> Void) {
        mb.placed(V3(rng.range(x.lowerBound, x.upperBound), 0, rng.range(z.lowerBound, z.upperBound)), yaw: rng.f() * 6.28, draw)
    }

    func castle() {
        let stone = rgb(0xCFC8BC), roof = rng.pick([Toy.blue, Toy.red, Toy.purple])
        pond(0, 0, 2.95, 2.95)
        patch(0, 0, 4.4, 4.4, Pal.level[2], y: 0.03)
        func tower(_ x: Float, _ z: Float, _ r: Float, _ h: Float) {
            mb.drum(V3(x, 0, z), r, h, stone, segs: 10)
            mb.drum(V3(x, h, z), r * 1.18, 0.16, stone * 1.08, segs: 10)
            mb.cone(V3(x, h + 0.16, z), r * 1.25, r * 2.3, roof, segs: 10)
            mb.flag(V3(x, h + 0.1 + r * 2.3, z), 0.36, rng.pick(Toy.bright))
            for a: Float in [0, .pi / 2] { mb.placed(V3(x, 0, z), yaw: a) { mb.block(0, h * 0.62, r * 0.98, 0.09, 0.2, 0.03, Toy.ink) } }
        }
        for x: Float in [-1.8, 1.8] { for z: Float in [-1.8, 1.8] { tower(x, z, 0.4, 1.35) } }
        func wall(_ a: V2, _ b: V2) {
            let c = (a + b) / 2, along = abs(a.x - b.x) > 0.1
            let l = simd_distance(a, b)
            mb.block(c.x, 0, c.y, along ? l : 0.26, 0.85, along ? 0.26 : l, stone)
            for i in 0..<Int(l / 0.32) {
                let p = a + (b - a) * ((Float(i) + 0.5) * 0.32 / l)
                mb.block(p.x, 0.85, p.y, 0.16, 0.13, 0.16, stone)
            }
        }
        wall(V2(-1.5, -1.8), V2(1.5, -1.8)); wall(V2(-1.8, -1.5), V2(-1.8, 1.5)); wall(V2(1.8, -1.5), V2(1.8, 1.5))
        wall(V2(-1.5, 1.8), V2(-0.45, 1.8)); wall(V2(0.45, 1.8), V2(1.5, 1.8))
        // Gatehouse and drawbridge.
        for x: Float in [-0.52, 0.52] { mb.block(x, 0, 1.8, 0.3, 1.15, 0.4, stone * 1.05); mb.pyramid(x, 1.15, 1.8, 0.4, 0.35, 0.5, roof) }
        mb.block(0, 0.68, 1.8, 0.8, 0.35, 0.34, stone * 1.05)
        for x in stride(from: Float(-0.28), through: 0.3, by: 0.14) { mb.block(x, 0.25, 1.86, 0.025, 0.45, 0.025, Toy.ink) }
        mb.block(0, 0.02, 2.5, 0.62, 0.05, 1.0, Toy.wood)
        // Keep.
        mb.block(0, 0, -0.5, 1.5, 1.5, 1.3, stone * 1.04)
        mb.pyramid(0, 1.5, -0.5, 1.7, 0.75, 1.5, roof)
        mb.block(0, 0, 0.16, 0.34, 0.5, 0.03, Toy.wood)
        for x: Float in [-0.45, 0.45] { for y: Float in [0.65, 1.1] { mb.block(x, y, 0.155, 0.17, 0.24, 0.02, rgb(0xFFE38A)) } }
        tower(0.75, -1.15, 0.32, 2.1)
        // A friendly dragon guards the lawn.
        mb.placed(V3(-0.95, 0.03, 1.0), yaw: 0.6, scale: 0.95) { dragon() }
        for x: Float in [-0.4, 0.4] { somebody(V3(x, 0.03, 1.35), hat: Toy.steel) }
    }

    private func dragon() {
        let c = rgb(0x58B868), wing = Toy.orange
        for x: Float in [-0.13, 0.13] { mb.block(x, 0, 0.08, 0.1, 0.1, 0.2, c * 0.85) }
        mb.ball(V3(0, 0.3, 0), 0.23, c, ry: 0.27)
        mb.ball(V3(0, 0.27, 0.07), 0.19, rgb(0xF2DE8A), ry: 0.22)
        mb.beam(V3(0, 0.45, 0.08), V3(0, 0.75, 0.2), 0.13, c)
        mb.block(0, 0.7, 0.28, 0.19, 0.16, 0.28, c)
        for x: Float in [-0.05, 0.05] { mb.cone(V3(x, 0.85, 0.2), 0.03, 0.12, Toy.yellow, segs: 5); mb.block(x * 1.6, 0.82, 0.36, 0.045, 0.05, 0.03, Toy.white) }
        for s: Float in [-1, 1] {
            mb.sheet([V3(s * 0.12, 0.45, -0.08), V3(s * 0.7, 0.85, -0.2), V3(s * 0.62, 0.5, -0.24), V3(s * 0.4, 0.4, -0.2), V3(s * 0.15, 0.25, -0.12)], wing)
        }
        mb.beam(V3(0, 0.16, -0.15), V3(0, 0.08, -0.5), 0.13, c)
        mb.beam(V3(0, 0.08, -0.47), V3(0.18, 0.14, -0.72), 0.07, c)
        mb.cone(V3(0.19, 0.12, -0.74), 0.07, 0.13, wing, segs: 4)
    }

    func constructionSite() {
        fence(-3.3, -2.8, 3.3, 2.8, Toy.orange, h: 0.17)
        // Tower crane whose jib swings slowly round.
        let mast: Float = 3.2
        mb.block(-2.2, 0, -1.7, 0.6, 0.12, 0.6, Toy.grey)
        for x: Float in [-0.12, 0.12] { for z: Float in [-0.12, 0.12] { mb.block(-2.2 + x, 0.1, -1.7 + z, 0.04, mast, 0.04, Toy.digger) } }
        for i in 0..<8 {
            let y = 0.15 + Float(i) * 0.39, s: Float = i % 2 == 0 ? 1 : -1
            mb.beam(V3(-2.2 - 0.12 * s, y, -1.57), V3(-2.2 + 0.12 * s, y + 0.39, -1.57), 0.025, Toy.digger)
            mb.beam(V3(-2.07, y, -1.7 - 0.12 * s), V3(-2.07, y + 0.39, -1.7 + 0.12 * s), 0.025, Toy.digger)
        }
        spinner(V3(-2.2, mast + 0.1, -1.7), axis: V3(0, 1, 0), period: 45) { m in
            m.block(0, 0, 0, 0.32, 0.3, 0.32, Toy.red)
            m.block(0.1, 0.05, 0.19, 0.2, 0.18, 0.1, Toy.glass)
            for x: Float in [-0.07, 0.07] { m.beam(V3(x, 0.32, -0.9), V3(x, 0.32, 2.4), 0.035, Toy.digger) }
            m.beam(V3(0, 0.48, -0.2), V3(0, 0.36, 2.4), 0.035, Toy.digger)
            for i in 0..<8 { m.beam(V3(0, 0.33, 0.1 + Float(i) * 0.29), V3(0, 0.47 - Float(i) * 0.012, 0.24 + Float(i) * 0.29), 0.022, Toy.digger) }
            m.block(0, 0.12, -0.8, 0.26, 0.26, 0.26, Toy.grey)
            m.beam(V3(0, 0.32, 1.9), V3(0, -1.25, 1.9), 0.014, Toy.ink)
            m.block(0, -1.5, 1.9, 0.5, 0.05, 0.14, Toy.red)
            m.beam(V3(0, -1.25, 1.9), V3(0.2, -1.46, 1.9), 0.012, Toy.ink)
            m.beam(V3(0, -1.25, 1.9), V3(-0.2, -1.46, 1.9), 0.012, Toy.ink)
        }
        // Half-built house of columns and slabs.
        for f in 0..<3 {
            let y = Float(f) * 0.55
            mb.block(1.4, y, -1.4, 2.2, 0.07, 1.7, Gen.concrete)
            if f == 2 { break }
            for x: Float in [0.45, 1.4, 2.35] { for z: Float in [-2.1, -0.7] { mb.block(x, y, z, 0.1, 0.57, 0.1, Gen.concrete * 0.88) } }
        }
        mb.block(0.95, 0.07, -2.12, 0.9, 0.48, 0.08, Pal.brick)
        mb.block(1.9, 1.17, -1.0, 0.4, 0.12, 0.3, Pal.brick)
        somebody(V3(1.1, 1.17, -0.9), hat: Toy.yellow)
        mb.placed(V3(-0.6, 0, 1.2), yaw: 0.7) { excavator() }
        mb.placed(V3(1.1, 0, 1.6), yaw: -0.9) { bulldozer() }
        for (x, z, r) in [(-1.7, 1.9, 0.5), (-1.2, 2.2, 0.38), (2.6, 1.9, 0.42)] as [(Float, Float, Float)] { mb.cone(V3(x, 0, z), r, r * 0.85, rgb(0xA87C52)) }
        for i in 0..<6 { mb.cone(V3(-0.2 + Float(i) * 0.35, 0, 2.5), 0.06, 0.16, Toy.orange, segs: 6) }
        for (x, y) in [(0, 0.09), (0.2, 0.09), (0.1, 0.26)] as [(Float, Float)] { mb.lathe(V3(-3.0 + x, y, -0.3), [(0.055, 0), (0.09, 0), (0.09, 0.9), (0.055, 0.9)], 8, Toy.grey, axis: 2) }
        for _ in 0..<3 { somebody(V3(rng.range(-0.6, 2.6), 0, rng.range(0.1, 0.7)), hat: Toy.yellow) }
        park(.dumpTruck, -2.4, 0.9, yaw: 2.6)
        park(.mixer, 2.6, 0.5, yaw: 0.2)
    }

    private func tracks(_ w: Float, _ l: Float) {
        for x in [-w, w] {
            mb.block(x, 0, 0, 0.11, 0.13, l, Toy.ink)
            for z in [-l / 2, l / 2] { mb.lathe(V3(x - 0.055, 0.065, z), [(0, 0), (0.065, 0), (0.065, 0.11), (0, 0.11)], 8, Toy.ink, axis: 0) }
        }
    }

    private func excavator() {
        tracks(0.17, 0.5)
        mb.block(0, 0.13, -0.04, 0.44, 0.2, 0.5, Toy.digger)
        mb.block(-0.1, 0.33, 0.06, 0.2, 0.2, 0.24, Toy.glass, top: Toy.digger)
        mb.block(0, 0.14, -0.32, 0.42, 0.17, 0.1, Toy.ink)
        mb.beam(V3(0.1, 0.28, 0.18), V3(0.1, 0.75, 0.55), 0.08, Toy.digger)
        mb.beam(V3(0.1, 0.75, 0.52), V3(0.1, 0.36, 0.95), 0.06, Toy.digger)
        mb.block(0.1, 0.2, 0.97, 0.2, 0.17, 0.16, Toy.grey)
        for x: Float in [0.03, 0.1, 0.17] { mb.block(x, 0.16, 1.03, 0.025, 0.06, 0.025, Toy.ink) }
    }

    private func bulldozer() {
        tracks(0.17, 0.46)
        mb.block(0, 0.1, 0.02, 0.24, 0.2, 0.5, Toy.digger)
        mb.block(0, 0.3, -0.12, 0.24, 0.18, 0.2, Toy.glass, top: Toy.digger)
        mb.block(0.06, 0.3, 0.15, 0.03, 0.12, 0.03, Toy.ink)
        mb.block(0, 0.01, 0.42, 0.56, 0.24, 0.05, Toy.digger)
        for x: Float in [-0.17, 0.17] { mb.beam(V3(x, 0.1, 0.1), V3(x, 0.08, 0.42), 0.04, Toy.ink) }
    }

    func playground() {
        // Slide with a little tower.
        mb.placed(V3(-1.5, 0, -0.8)) {
            for x: Float in [-0.25, 0.25] { for z: Float in [-0.25, 0.25] { mb.block(x, 0, z, 0.05, 1.05, 0.05, Toy.blue) } }
            mb.block(0, 0.55, 0, 0.55, 0.05, 0.55, Toy.yellow)
            mb.pyramid(0, 1.05, 0, 0.75, 0.35, 0.75, Toy.red)
            for i in 0..<8 {
                let t0 = Float(i) / 8, t1 = Float(i + 1) / 8
                func p(_ t: Float) -> V3 { V3(0, 0.58 - 0.54 * smooth01(t), 0.27 + 1.15 * t) }
                mb.sheet([p(t0) + V3(-0.14, 0, 0), p(t0) + V3(0.14, 0, 0), p(t1) + V3(0.14, 0, 0), p(t1) + V3(-0.14, 0, 0)], Toy.red)
                for x: Float in [-0.15, 0.15] { mb.beam(p(t0) + V3(x, 0.04, 0), p(t1) + V3(x, 0.04, 0), 0.035, Toy.orange) }
            }
            for i in 0..<5 { mb.beam(V3(-0.12, 0.1 + Float(i) * 0.1, -0.4 + Float(i) * 0.03), V3(0.12, 0.1 + Float(i) * 0.1, -0.4 + Float(i) * 0.03), 0.025, Toy.white) }
            mb.placed(V3(0, 0.6, 0)) { mb.person(Toy.purple, Toy.blue) }
        }
        // Swings.
        mb.placed(V3(0.9, 0, -1.1)) {
            for x: Float in [-0.7, 0.7] { for z: Float in [-0.3, 0.3] { mb.beam(V3(x, 0, z), V3(x, 0.95, 0), 0.05, Toy.green) } }
            mb.beam(V3(-0.75, 0.95, 0), V3(0.75, 0.95, 0), 0.05, Toy.green)
            for (x, dz) in [(-0.35, 0.28), (0.3, -0.2)] as [(Float, Float)] {
                for s: Float in [-0.07, 0.07] { mb.beam(V3(x + s, 0.95, 0), V3(x + s, 0.28, dz), 0.014, Toy.ink) }
                mb.block(x, 0.26, dz, 0.2, 0.03, 0.1, Toy.red)
                mb.placed(V3(x, 0.28, dz), scale: 0.8) { mb.person(rng.pick(Toy.bright), Toy.blue, skin: rng.pick(Toy.skin)) }
            }
        }
        // Sandpit, seesaw and a roundabout that turns.
        mb.block(-0.2, 0, 1.2, 1.3, 0.09, 1.0, Toy.wood, top: rgb(0xF3DFA5))
        mb.cone(V3(-0.4, 0.09, 1.1), 0.14, 0.16, rgb(0xE8CB86)); mb.drum(V3(0, 0.09, 1.35), 0.06, 0.1, Toy.red, r1: 0.075)
        somebody(V3(-0.1, 0.09, 1.0), scale: 0.75)
        mb.block(1.7, 0, 0.3, 0.1, 0.18, 0.12, Toy.ink)
        mb.beam(V3(1.7, 0.1, -0.4), V3(1.7, 0.32, 1.0), 0.08, Toy.yellow)
        mb.placed(V3(1.7, 0.13, -0.3), scale: 0.8) { mb.person(Toy.red, Toy.blue) }
        mb.placed(V3(1.7, 0.33, 0.9), yaw: .pi, scale: 0.8) { mb.person(Toy.green, Toy.ink, skin: Toy.skin[1]) }
        spinner(V3(1.0, 0.05, 1.45), axis: V3(0, 1, 0), period: 7) { m in
            m.drum(V3(0, 0, 0), 0.42, 0.06, Toy.blue, segs: 12)
            for i in 0..<4 {
                let a = Float(i) * .pi / 2
                m.beam(V3(0, 0.3, 0), V3(cos(a) * 0.36, 0.3, sin(a) * 0.36), 0.03, Toy.yellow)
                m.beam(V3(cos(a) * 0.36, 0.05, sin(a) * 0.36), V3(cos(a) * 0.36, 0.3, sin(a) * 0.36), 0.03, Toy.yellow)
                m.placed(V3(cos(a + 0.8) * 0.26, 0.06, sin(a + 0.8) * 0.26), scale: 0.75) { m.person(Toy.bright[i * 2], Toy.ink, skin: Toy.skin[i % 3]) }
            }
        }
        for (x, z) in [(-2.2, 1.5), (2.2, -1.6), (-2.2, -1.7)] as [(Float, Float)] { tree(x, z, 1.1, rng.pick(Pal.leaf)) }
        bench(-1.5, 1.5)
    }

    func bench(_ x: Float, _ z: Float) {
        mb.block(x, 0.09, z, 0.4, 0.025, 0.12, Toy.wood)
        mb.block(x, 0.14, z - 0.06, 0.4, 0.08, 0.02, Toy.wood)
        for s: Float in [-0.15, 0.15] { mb.block(x + s, 0, z, 0.03, 0.09, 0.1, Toy.ink) }
    }

    func dinosaurPark() {
        fence(-3.4, -2.8, 3.4, 2.8, Toy.wood, h: 0.26)
        mb.placed(V3(-1.3, 0, 0.1), yaw: 0.9, scale: 1.1) { mb.brontosaurus(rgb(0x6FAEDB)) }
        mb.placed(V3(1.4, 0, 1.0), yaw: -0.5, scale: 1.15) { mb.tyrannosaurus(rgb(0x5FAE58)) }
        mb.placed(V3(-1.9, 0, 1.9), yaw: 1.6, scale: 0.95) { mb.triceratops(rgb(0xE08A4C)) }
        mb.placed(V3(0.2, 0, 2.1), yaw: 1.2, scale: 0.9) { mb.stegosaurus(rgb(0xB48AD8), Toy.yellow) }
        mb.placed(V3(0.5, 0, -0.6), yaw: 2.2, scale: 0.42) { mb.tyrannosaurus(rgb(0x7FC86A)) }
        // Eggs in a nest.
        mb.drum(V3(2.7, 0, 2.2), 0.28, 0.07, rgb(0xC9A25A))
        for (x, z) in [(2.6, 2.15), (2.78, 2.12), (2.7, 2.32)] as [(Float, Float)] { mb.ball(V3(x, 0.13, z), 0.07, Toy.white, ry: 0.09, segs: 6) }
        // Volcano with glowing lava.
        mb.lathe(V3(2.0, 0, -1.6), [(1.15, 0), (0.62, 0.75), (0.34, 1.3), (0.24, 1.2)], 10, rgb(0x8C6A5A))
        mb.lathe(V3(2.0, 1.2, -1.6), [(0.25, 0), (0, 0.01)], 10, Toy.orange)
        for (a, l) in [(0.7, 0.8), (1.7, 0.55), (2.6, 0.7)] as [(Float, Float)] {
            mb.beam(V3(2.0 + cos(a) * 0.33, 1.28, -1.6 + sin(a) * 0.33), V3(2.0 + cos(a) * (0.33 + l * 0.5), 1.28 - l, -1.6 + sin(a) * (0.33 + l * 0.5)), 0.1, Toy.red)
        }
        // Ferns.
        for _ in 0..<12 {
            let x = rng.range(-3.1, 3.1), z = rng.range(-2.5, 2.5)
            if x > 0.6 && z < -0.4 { continue }
            for i in 0..<5 {
                let a = Float(i) * 1.257
                tiny.sheet([V3(x, 0.02, z), V3(x + cos(a) * 0.13 + 0.03, 0.17, z + sin(a) * 0.13), V3(x + cos(a) * 0.3, 0.06, z + sin(a) * 0.3)], Pal.palmLeaf)
            }
        }
        pond(-2.4, -1.8, 0.75, 0.6)
        people(3, -0.8...0.8, 2.5...2.7)
    }

    func fairground() {
        // Ferris wheel: the round cabins look the same whichever way up they are.
        let hub = V3(-2.4, 1.85, -1.6)
        for s: Float in [-1, 1] { for z: Float in [-0.24, 0.24] { mb.beam(V3(hub.x + s * 0.75, 0, hub.z + z), V3(hub.x, hub.y, hub.z + z), 0.08, Toy.white) } }
        mb.block(hub.x, 0, hub.z, 1.9, 0.08, 0.7, Toy.blue)
        spinner(hub, axis: V3(0, 0, 1), period: 24) { m in
            let n = 10, r: Float = 1.5
            func rim(_ i: Int, _ z: Float) -> V3 { let a = Float(i) / Float(n) * 2 * .pi; return V3(cos(a) * r, sin(a) * r, z) }
            m.beam(V3(0, 0, -0.27), V3(0, 0, 0.27), 0.14, Toy.red)
            for i in 0..<n {
                for z: Float in [-0.14, 0.14] {
                    m.beam(rim(i, z), rim(i + 1, z), 0.045, Toy.red)
                    m.beam(V3(0, 0, z), rim(i, z), 0.03, Toy.white)
                }
                m.ball(rim(i, 0), 0.17, Toy.bright[i % 8], segs: 9)
            }
        }
        // Carousel.
        mb.drum(V3(0.6, 0, -1.6), 0.85, 0.08, Toy.pink, segs: 14)
        spinner(V3(0.6, 0.08, -1.6), axis: V3(0, 1, 0), period: 10) { m in
            m.drum(V3(0, 0, 0), 0.2, 0.75, Toy.white, segs: 8)
            m.stripedCone(V3(0, 0.72, 0), 0.88, 0.38, Toy.red, Toy.white, segs: 14)
            m.ball(V3(0, 1.13, 0), 0.06, Toy.yellow, segs: 6)
            for i in 0..<6 {
                let a = Float(i) / 6 * 2 * .pi, p = V3(cos(a) * 0.6, 0, sin(a) * 0.6)
                m.beam(p, p + V3(0, 0.75, 0), 0.022, Toy.yellow)
                m.placed(p + V3(0, i % 2 == 0 ? 0.1 : 0.2, 0), yaw: -a, scale: 0.75) { m.horse(Toy.bright[i], Toy.white) }
            }
        }
        // Circus tent.
        mb.stripedDrum(V3(2.6, 0, -1.3), 1.0, 0.6, Toy.red, Toy.white, segs: 14)
        mb.stripedCone(V3(2.6, 0.6, -1.3), 1.12, 0.85, Toy.red, Toy.white, segs: 14)
        mb.flag(V3(2.6, 1.42, -1.3), 0.4, Toy.yellow)
        mb.block(2.6, 0, -0.32, 0.4, 0.42, 0.06, Toy.ink)
        // Stalls, balloons and visitors.
        for (i, x) in [Float(-2.9), -1.4, 0.1].enumerated() {
            let c = Toy.bright[(i * 3 + 1) % 8]
            mb.block(x, 0, 1.6, 0.9, 0.24, 0.45, Toy.white, top: Toy.wood)
            for s: Float in [-0.42, 0.42] { mb.block(x + s, 0.24, 1.42, 0.035, 0.42, 0.035, Toy.white) }
            for k in 0..<6 {
                let x0 = x - 0.5 + Float(k) / 6
                mb.sheet([V3(x0, 0.72, 1.36), V3(x0 + 1 / 6, 0.72, 1.36), V3(x0 + 1 / 6, 0.56, 1.92), V3(x0, 0.56, 1.92)], k % 2 == 0 ? c : Toy.white)
            }
            for k in 0..<4 { mb.ball(V3(x - 0.3 + Float(k) * 0.2, 0.3, 1.65), 0.05, Toy.bright[(i + k) % 8], segs: 5) }
        }
        for i in 0..<7 {
            let p = V3(1.5 + 0.13 * Float(i % 3), 0.75 + 0.14 * Float(i / 3), 1.5 + 0.1 * Float(i % 2))
            mb.ball(p, 0.085, Toy.bright[i], ry: 0.1, segs: 6)
            tiny.beam(p - V3(0, 0.1, 0), V3(1.6, 0.2, 1.55), 0.008, Toy.ink)
        }
        somebody(V3(1.65, 0, 1.6), hat: Toy.red)
        people(9, -3.4...3.4, 0.0...1.1)
        people(4, 1.9...3.5, 1.3...2.6)
        park(.iceCream, 2.9, 0.9, yaw: -.pi / 2)
    }

    func campsite() {
        for (x, z, yaw, c) in [(-1.5, -0.9, 0.5, Toy.orange), (0.2, -1.2, 0.0, Toy.blue), (1.6, -0.6, -0.6, Toy.green)] as [(Float, Float, Float, V3)] {
            mb.placed(V3(x, 0, z), yaw: yaw) {
                mb.gable(0, 0, 0, 0.8, 0.62, 1.0, c, end: c * 0.8)
                mb.face([V3(-0.17, 0.005, 0.505), V3(0.17, 0.005, 0.505), V3(0, 0.45, 0.505)], Toy.ink, out: V3(0, 0, 1))
            }
        }
        // Campfire.
        for i in 0..<7 { let a = Float(i) * 0.898; mb.ball(V3(cos(a) * 0.2, 0.03, 0.6 + sin(a) * 0.2), 0.05, Pal.rock[i % 3], segs: 5) }
        for a: Float in [0, 1.05, 2.1] { mb.beam(V3(cos(a) * 0.15, 0.03, 0.6 + sin(a) * 0.15), V3(-cos(a) * 0.15, 0.08, 0.6 - sin(a) * 0.15), 0.04, Toy.wood) }
        mb.cone(V3(0, 0.05, 0.6), 0.11, 0.3, Toy.orange, segs: 6); mb.cone(V3(0.02, 0.05, 0.62), 0.07, 0.2, Toy.yellow, segs: 6)
        for a: Float in [0.5, 2.4, 4.2] {
            let p = V3(cos(a) * 0.65, 0, 0.6 + sin(a) * 0.65)
            mb.placed(p, yaw: -a) { mb.lathe(V3(0, 0.06, -0.25), [(0, 0), (0.06, 0), (0.06, 0.5), (0, 0.5)], 6, Toy.wood, axis: 2) }
            mb.placed(p + V3(0, 0.1, 0), yaw: -.pi / 2 - a, scale: 0.9) { mb.person(rng.pick(Toy.bright), Toy.blue, skin: rng.pick(Toy.skin)) }
        }
        // A bear has come to see what is for dinner.
        mb.placed(V3(1.9, 0, 1.2), yaw: -1.7) { mb.bear(rgb(0x8A5A3C)) }
        mb.placed(V3(2.2, 0, 1.55), yaw: -2, scale: 0.55) { mb.bear(rgb(0x9A6A48)) }
        mb.placed(V3(-1.7, 0, 1.3), yaw: 0.9) {
            mb.extrude([V2(-0.08, -0.4), V2(0.08, -0.4), V2(0.12, 0), V2(0.08, 0.4), V2(0, 0.52), V2(-0.08, 0.4), V2(-0.12, 0)], 0, 0.12, Toy.red, top: Toy.wood, bottomScale: 0.6)
        }
        for (x, z) in [(-2.2, -1.7), (-0.7, -1.8), (1.1, -1.8), (2.3, -1.5), (-2.3, 0.3)] as [(Float, Float)] { pine(x, z, rng.range(1.1, 1.5)) }
    }

    private func pine(_ x: Float, _ z: Float, _ s: Float) {
        let c = rng.pick(Pal.pine)
        mb.placed(V3(x, 0, z), scale: s) {
            mb.lathe(V3(0, 0, 0), Shp.pineTrunk, 5, Pal.trunk)
            mb.lathe(V3(0, 0.12, 0), Shp.cone1, 7, c); mb.lathe(V3(0, 0.34, 0), Shp.cone2, 7, c); mb.lathe(V3(0, 0.54, 0), Shp.cone3, 7, c)
        }
    }

    func launchPad() {
        patch(-0.6, -0.4, 2.4, 2.4, rgb(0xB9B5AC))
        mb.drum(V3(-0.6, 0, -0.4), 0.95, 0.12, Toy.grey, segs: 12)
        // Rocket.
        let p = V3(-0.6, 0.3, -0.4)
        mb.lathe(p, [(0.26, 0), (0.33, 0.35), (0.35, 0.9), (0.32, 1.5)], 12, Toy.white)
        mb.lathe(p + V3(0, 1.5, 0), [(0.32, 0), (0.24, 0.35), (0.1, 0.68), (0, 0.8)], 12, Toy.red)
        mb.lathe(p + V3(0, 0.42, 0), [(0.345, 0), (0.352, 0.14)], 12, Toy.red)
        mb.lathe(p - V3(0, 0.16, 0), [(0.24, 0), (0.17, 0.16)], 10, Toy.ink)
        for i in 0..<4 {
            let a = Float(i) * .pi / 2 + .pi / 4, d = V3(cos(a), 0, sin(a))
            mb.sheet([p + d * 0.28 + V3(0, 0.6, 0), p + d * 0.72 - V3(0, 0.02, 0), p + d * 0.72 - V3(0, 0.2, 0), p + d * 0.26], Toy.red)
        }
        for a: Float in [0, .pi / 2] { mb.placed(p, yaw: a) {
            mb.lathe(V3(0, 1.12, 0.33), [(0.12, 0), (0.12, 0.03), (0, 0.03)], 10, Toy.yellow, axis: 2)
            mb.lathe(V3(0, 1.12, 0.36), [(0.085, 0), (0, 0.01)], 10, Toy.blue, axis: 2)
        } }
        // Gantry.
        mb.placed(V3(-1.65, 0, -0.9)) {
            for x: Float in [-0.2, 0.2] { for z: Float in [-0.2, 0.2] { mb.block(x, 0, z, 0.05, 2.5, 0.05, Toy.red) } }
            for i in 0..<5 { mb.block(0, 0.45 + Float(i) * 0.5, 0, 0.46, 0.04, 0.46, Toy.red) }
            for y: Float in [1.0, 1.6] { mb.beam(V3(0.2, y, 0.1), V3(0.75, y, 0.4), 0.07, Toy.white) }
        }
        // Mission control with a turning dish.
        mb.block(1.6, 0, -1.5, 1.2, 0.5, 0.9, Toy.white)
        mb.block(1.6, 0.18, -1.5, 1.21, 0.16, 0.91, Toy.glass)
        mb.block(1.6, 0.5, -1.5, 1.28, 0.05, 0.98, Toy.blue)
        spinner(V3(1.7, 0.55, -1.5), axis: V3(0, 1, 0), period: 14) { m in
            m.block(0, 0, 0, 0.07, 0.25, 0.07, Toy.grey)
            m.lathe(V3(0, 0.35, 0.02), [(0, 0), (0.2, 0.05), (0.32, 0.15)], 10, Toy.white, axis: 2)
            m.lathe(V3(0, 0.35, 0.0), [(0.33, 0.16), (0.2, 0.03), (0, -0.02)], 10, Toy.grey, axis: 2)
            m.beam(V3(0, 0.35, 0.02), V3(0, 0.35, 0.28), 0.025, Toy.red)
        }
        for z: Float in [0.7, 1.4] { mb.ball(V3(1.9, 0.36, z), 0.3, Toy.white, segs: 10); mb.drum(V3(1.9, 0, z), 0.15, 0.12, Toy.grey) }
        for (x, z) in [(0.5, 1.2), (0.0, 1.5), (0.9, 0.5)] as [(Float, Float)] {
            mb.placed(V3(x, 0, z), yaw: 2.8, scale: 1.1) { mb.person(Toy.white, Toy.white, skin: Toy.yellow); mb.block(0, 0.11, -0.05, 0.08, 0.1, 0.04, Toy.grey) }
        }
        mb.placed(V3(-1.5, 0, 1.5), yaw: 0.6) {                  // moon buggy
            for x: Float in [-0.17, 0.17] { for z: Float in [-0.2, 0.2] { mb.lathe(V3(x - 0.03, 0.08, z), [(0, 0), (0.08, 0), (0.08, 0.06), (0, 0.06)], 8, Toy.ink, axis: 0) } }
            mb.block(0, 0.1, 0, 0.26, 0.06, 0.55, Toy.steel)
            mb.beam(V3(0, 0.16, -0.18), V3(0, 0.4, -0.18), 0.02, Toy.ink); mb.cone(V3(0, 0.38, -0.18), 0.12, 0.06, Toy.yellow)
        }
    }

    func mushroomVillage() {
        let spots: [(Float, Float, Float)] = [(-1.5, -0.8, 1.2), (0.1, -1.1, 0.95), (1.5, -0.5, 1.1), (-0.8, 0.9, 0.75), (0.9, 1.0, 0.85)]
        for (n, (x, z, s)) in spots.enumerated() {
            mb.placed(V3(x, 0, z), yaw: rng.range(-0.3, 0.5), scale: s) {
                let cap = [Toy.red, Toy.orange, Toy.purple, Toy.red, Toy.blue][n]
                mb.lathe(V3(0, 0, 0), [(0.3, 0), (0.24, 0.25), (0.22, 0.5)], 9, rgb(0xFBF1DC))
                mb.lathe(V3(0, 0.42, 0), [(0.2, 0.02), (0.56, 0), (0.52, 0.17), (0.32, 0.4), (0, 0.5)], 11, cap)
                for i in 0..<7 { let a = Float(i) * 0.9, r: Float = i % 2 == 0 ? 0.44 : 0.27; mb.ball(V3(cos(a) * r, i % 2 == 0 ? 0.67 : 0.83, sin(a) * r), 0.06, Toy.white, ry: 0.035, segs: 6) }
                mb.block(0, 0, 0.25, 0.17, 0.27, 0.05, Toy.wood)
                mb.placed(V3(0, 0, 0), yaw: 0.9) { mb.block(0, 0.24, 0.225, 0.11, 0.11, 0.04, rgb(0xFFE38A)) }
                mb.block(0.24, 0.7, -0.12, 0.09, 0.27, 0.09, Pal.brick)
            }
        }
        for (x, z, c) in [(-0.6, 0.1, Toy.red), (0.5, 0.2, Toy.green), (1.7, 0.7, Toy.blue), (-1.7, 0.5, Toy.purple)] as [(Float, Float, V3)] {
            mb.placed(V3(x, 0, z), yaw: rng.range(-0.6, 0.8), scale: 0.85) {              // gnomes
                mb.person(c, Toy.blue)
                mb.cone(V3(0, 0.28, 0), 0.055, 0.18, Toy.red)
                mb.cone(V3(0, 0.16, 0.035), 0.035, 0.09, Toy.white, segs: 5)
            }
        }
        for _ in 0..<9 { toadstool(rng.range(-2.3, 2.3), 0, rng.range(-1.7, 1.8), rng.range(0.8, 1.5)) }
        for _ in 0..<3 { animal(-2...2, 1.4...1.8) { self.mb.bunny(self.rng.chance(0.5) ? Toy.white : rgb(0xB08A66)) } }
    }

    func toadstool(_ x: Float, _ y: Float, _ z: Float, _ s: Float) {
        tiny.drum(V3(x, y, z), 0.02 * s, 0.07 * s, Toy.white, segs: 5)
        tiny.lathe(V3(x, y + 0.06 * s, z), [(0.06 * s, 0), (0.04 * s, 0.035 * s), (0, 0.05 * s)], 6, Toy.red)
    }

    func zoo() {
        let rail = rgb(0xC99A62)
        fence(-3.4, -2.8, -0.1, -0.2, rail, h: 0.24); fence(0.1, -2.8, 3.4, -0.2, rail, h: 0.24)
        fence(-3.4, 0.6, -0.1, 2.8, rail, h: 0.24); fence(0.1, 0.6, 3.4, 2.8, rail, h: 0.24)
        patch(0, 0.2, 7, 0.7, rgb(0xE6D6B0)); patch(-1.75, 1.7, 3.2, 2.1, rgb(0xE8D49A)); patch(1.75, -1.5, 3.2, 2.5, rgb(0xDCC98C))
        mb.placed(V3(-2.4, 0, -1.6), yaw: 0.7, scale: 1.25) { mb.elephant() }
        mb.placed(V3(-1.1, 0, -1.2), yaw: -0.4, scale: 0.75) { mb.elephant() }
        pond(-1.5, -2.2, 0.7, 0.4)
        mb.placed(V3(0.9, 0, -1.6), yaw: 0.5, scale: 1.3) { mb.giraffe() }
        mb.placed(V3(1.9, 0, -2.1), yaw: 1.0, scale: 1.1) { mb.giraffe() }
        mb.placed(V3(2.6, 0, -1.0), yaw: -0.8) { mb.zebra() }
        mb.placed(V3(1.8, 0, -0.8), yaw: 1.4) { mb.zebra() }
        for (x, z, s) in [(-2.7, 1.3, 0.45), (-2.2, 1.1, 0.32)] as [(Float, Float, Float)] { mb.lathe(V3(x, 0, z), [(s, 0), (s * 0.85, s * 0.5), (0, s * 0.7)], 6, Pal.rock[0]) }
        mb.placed(V3(-1.6, 0, 1.9), yaw: 0.6) { mb.lion() }
        mb.placed(V3(-0.8, 0, 1.4), yaw: -0.9, scale: 0.85) { mb.lion() }
        pond(1.9, 1.8, 1.1, 0.7)
        mb.placed(V3(1.7, 0, 1.7), yaw: 0.8) { mb.hippo() }
        mb.placed(V3(2.4, 0, 2.0), yaw: -0.6, scale: 0.7) { mb.hippo() }
        for x: Float in [0.6, 0.85, 1.05] { mb.placed(V3(x, 0, 1.0 + x * 0.3), yaw: 0.4) { mb.penguin() } }
        people(7, -3.2...3.2, 0.05...0.4)
        for (x, z) in [(-3.0, -2.4), (3.0, -2.4), (3.05, 0.9)] as [(Float, Float)] { tree(x, z, 1.2, Pal.leaf[2]) }
    }

    func footballPitch() {
        for i in 0..<6 { patch(-2.25 + Float(i) * 0.9, 0, 0.9, 3.2, i % 2 == 0 ? rgb(0x86C05A) : rgb(0x78B24E)) }
        let w: Float = 0.045, y: Float = 0.016
        for z: Float in [-1.6, 1.6] { patch(0, z, 5.4, w, Toy.white, y: y) }
        for x: Float in [-2.7, 0, 2.7] { patch(x, 0, w, 3.2, Toy.white, y: y) }
        for s: Float in [-1, 1] { patch(s * 2.1, 0, w, 1.4, Toy.white, y: y); for z: Float in [-0.7, 0.7] { patch(s * 2.4, z, 0.6, w, Toy.white, y: y) } }
        for i in 0..<16 {
            let a = Float(i) / 16 * 2 * .pi, b = Float(i + 1) / 16 * 2 * .pi
            ground.face([V3(cos(a) * 0.5, y, sin(a) * 0.5), V3(cos(b) * 0.5, y, sin(b) * 0.5), V3(cos(b) * 0.545, y, sin(b) * 0.545), V3(cos(a) * 0.545, y, sin(a) * 0.545)], Toy.white, out: V3(0, 1, 0))
        }
        for s: Float in [-1, 1] {
            let x = s * 2.7
            for z: Float in [-0.35, 0.35] { mb.block(x, 0, z, 0.04, 0.4, 0.04, Toy.white); mb.beam(V3(x, 0.4, z), V3(x + s * 0.2, 0, z), 0.02, Toy.white) }
            mb.beam(V3(x, 0.4, -0.35), V3(x, 0.4, 0.35), 0.04, Toy.white)
        }
        for i in 0..<10 {
            let c = i % 2 == 0 ? Toy.red : Toy.blue
            mb.placed(V3(rng.range(-2.2, 2.2), 0.01, rng.range(-1.3, 1.3)), yaw: rng.f() * 6.28) { mb.person(c, Toy.white, skin: rng.pick(Toy.skin)) }
        }
        mb.ball(V3(0.25, 0.06, 0.2), 0.05, Toy.white, segs: 7)
        // Cheering crowd on two benches.
        for r in 0..<2 {
            let z = -1.78 - Float(r) * 0.14, y = Float(r) * 0.1
            mb.block(0, 0, z, 3.2, 0.1 + y, 0.14, Toy.grey)
            for k in 0..<9 where rng.chance(0.75) { mb.placed(V3(-1.4 + Float(k) * 0.35, 0.1 + y, z), scale: 0.85) { mb.person(rng.pick(Toy.bright), Toy.ink, skin: rng.pick(Toy.skin)) } }
        }
    }

    func raceTrack() {
        func ring(_ r0: Float, _ r1: Float, _ y: Float, _ c: (Int) -> V3) {
            for i in 0..<32 {
                let a = Float(i) / 32 * 2 * .pi, b = Float(i + 1) / 32 * 2 * .pi
                ground.face([V3(cos(a) * r0, y, sin(a) * r0), V3(cos(b) * r0, y, sin(b) * r0), V3(cos(b) * r1, y, sin(b) * r1), V3(cos(a) * r1, y, sin(a) * r1)], c(i), out: V3(0, 1, 0))
            }
        }
        ring(1.55, 2.6, 0.012) { _ in rgb(0x6A6A74) }
        ring(2.6, 2.75, 0.014) { $0 % 2 == 0 ? Toy.red : Toy.white }
        ring(1.42, 1.55, 0.014) { $0 % 2 == 0 ? Toy.red : Toy.white }
        // Start line and arch.
        for i in 0..<6 { for j in 0..<2 { patch(1.64 + Float(i) * 0.175, Float(j) * 0.12, 0.175, 0.12, (i + j) % 2 == 0 ? Toy.white : Toy.ink, y: 0.018) } }
        for x: Float in [1.45, 2.72] { mb.block(x, 0, 0, 0.07, 0.8, 0.07, Toy.white) }
        for i in 0..<8 { mb.block(1.52 + Float(i) * 0.163, 0.66, 0, 0.163, 0.16, 0.07, i % 2 == 0 ? Toy.ink : Toy.white) }
        // Two groups of cars lap at different speeds in their own lanes.
        for (lane, period, cars) in [(Float(1.85), 7.0, [0, 2]), (2.3, 9.5, [1, 4, 5])] {
            let group = SCNNode()
            for (i, v) in cars.enumerated() {
                let a = Float(i) * 2.0 + lane
                let car = Vehicles.roadVehicle(.raceCar, v)
                car.simdPosition = V3(cos(a) * lane, 0.015, sin(a) * lane)
                car.simdEulerAngles = V3(0, .pi - a, 0)        // nose along the direction of turning
                group.addChildNode(car)
                rides.append(ModelRide(node: car, size: 0.36))
            }
            turning(group, V3(0, 0, 0), axis: V3(0, 1, 0), period: period)
        }
        people(5, -0.7...0.7, -0.7...0.7)
        mb.flag(V3(0.9, 0, -0.5), 0.7, Toy.ink)
        for (x, z) in [(-2.7, -2.7), (2.7, -2.7), (-2.7, 2.7), (2.7, 2.7)] as [(Float, Float)] { tree(x, z, 1.0, rng.pick(Pal.leaf)) }
    }

    func windFarm() {
        for (x, z, h) in [(-1.7, 0.4, 2.1), (0, -0.6, 2.5), (1.7, 0.3, 2.2)] as [(Float, Float, Float)] {
            mb.lathe(V3(x, 0, z), [(0.1, 0), (0.05, h)], 8, Toy.white)
            mb.block(x, h - 0.05, z, 0.13, 0.13, 0.3, Toy.white)
            spinner(V3(x, h + 0.015, z + 0.18), axis: V3(0, 0, -1), period: 6 + TimeInterval(h)) { m in
                m.ball(V3(0, 0, 0.02), 0.07, Toy.red, segs: 6)
                for i in 0..<3 {
                    let a = Float(i) * 2.0944, u = V3(cos(a), sin(a), 0), v = V3(-sin(a), cos(a), 0)
                    m.sheet([u * 0.04 - v * 0.02, u * 0.2 - v * 0.05, u * 0.95 - v * 0.01, u * 0.95 + v * 0.015, u * 0.04 + v * 0.03], Toy.white)
                }
            }
        }
        for _ in 0..<5 { animal(-2.2...2.2, 0.7...1.3) { self.mb.sheep() } }
    }

    func airfield() {
        patch(0, 1.0, 8.8, 1.4, rgb(0x77777F))
        for i in 0..<8 { patch(-3.4 + Float(i) * 0.97, 1.0, 0.5, 0.07, Toy.white, y: 0.016) }
        for i in 0..<5 { patch(-4.15, 0.52 + Float(i) * 0.24, 0.35, 0.1, Toy.white, y: 0.016) }
        // Hangar: half a barrel.
        mb.placed(V3(-2.9, 0, -1.0)) {
            let n = 8, r: Float = 0.85
            for i in 0..<n {
                let a = Float(i) / Float(n) * .pi, b = Float(i + 1) / Float(n) * .pi
                let p = V3(cos(a) * r, sin(a) * r, 0), q = V3(cos(b) * r, sin(b) * r, 0), z = V3(0, 0, 0.7)
                mb.face([p - z, q - z, q + z, p + z], i % 2 == 0 ? Toy.red : Toy.white, out: p + q)
                mb.face([V3(0, 0, 0.69), p + V3(0, 0, 0.69), q + V3(0, 0, 0.69)], Toy.glass, out: V3(0, 0, 1))
                mb.face([V3(0, 0, -0.7), p - z, q - z], Toy.white, out: V3(0, 0, -1))
            }
        }
        // Tower and terminal.
        mb.block(0.2, 0, -1.2, 1.7, 0.45, 0.8, Toy.white)
        mb.block(0.2, 0.15, -1.2, 1.71, 0.18, 0.81, Toy.glass)
        mb.lathe(V3(-0.9, 0, -1.2), [(0.22, 0), (0.17, 1.4)], 8, Toy.white)
        mb.drum(V3(-0.9, 1.4, -1.2), 0.24, 0.27, Toy.glass, r1: 0.33)
        mb.drum(V3(-0.9, 1.67, -1.2), 0.36, 0.06, Toy.red)
        // Aircraft on the apron.
        for (kind, x, y, yaw) in [(FlyerKind.biplane, 1.9, 0.3, -0.6), (.helicopter, 3.6, 0.3, 0.5)] as [(FlyerKind, Float, Float, Float)] {
            let n = Vehicles.flyer(kind, rng.int(60))
            n.simdPosition = V3(x, y, -0.9)
            n.simdEulerAngles = V3(0, yaw, 0)
            attach(n)
            rides.append(ModelRide(node: n, size: kind.size))
        }
        patch(3.6, -0.9, 1.3, 1.3, rgb(0x9A9AA2)); mb.block(4.2, 0, 0.0, 0.03, 0.7, 0.03, Toy.white)
        mb.lathe(V3(4.2, 0.66, 0.0), [(0.08, 0), (0.05, 0.4)], 7, Toy.orange, axis: 2)
        people(4, -1.6...1.2, -0.6 ... -0.1)
    }

    func rainbow() {
        let bands = [Toy.red, Toy.orange, Toy.yellow, Toy.green, Toy.blue, Toy.purple]
        for (k, c) in bands.enumerated() {
            let r1 = 2.2 - Float(k) * 0.12, r0 = r1 - 0.12
            for i in 0..<18 {
                let a = Float(i) / 18 * .pi, b = Float(i + 1) / 18 * .pi
                mb.sheet([V3(cos(a) * r0, sin(a) * r0, 0), V3(cos(b) * r0, sin(b) * r0, 0), V3(cos(b) * r1, sin(b) * r1, 0), V3(cos(a) * r1, sin(a) * r1, 0)], c)
            }
        }
        for s: Float in [-1, 1] {
            for (dx, dz, r) in [(0, 0, 0.36), (0.3, 0.1, 0.27), (-0.3, 0.12, 0.25), (0.05, 0.25, 0.24)] as [(Float, Float, Float)] { mb.ball(V3(s * 1.85 + dx, r * 0.75, dz), r, Toy.white, ry: r * 0.75) }
        }
        mb.lathe(V3(0.9, 0, 0.5), [(0.12, 0), (0.2, 0.1), (0.17, 0.24)], 9, Toy.ink)
        for i in 0..<7 { mb.ball(V3(0.9 + cos(Float(i)) * 0.09, 0.26, 0.5 + sin(Float(i)) * 0.09), 0.055, Toy.yellow, segs: 5) }
        mb.placed(V3(-0.5, 0, 0.45), yaw: 0.9, scale: 1.1) {             // unicorn
            mb.horse(Toy.white, Toy.pink)
            mb.cone(V3(0, 0.45, 0.27), 0.022, 0.16, Toy.yellow, segs: 5)
        }
    }

    func fireStation() {
        mb.block(-0.3, 0, -1.0, 3.0, 0.9, 1.3, Toy.red)
        mb.block(-0.3, 0.9, -1.0, 3.12, 0.08, 1.42, Toy.white)
        for x: Float in [-1.3, -0.3, 0.7] {
            mb.block(x, 0, -0.35, 0.78, 0.62, 0.03, Toy.white)
            for y: Float in [0.12, 0.3, 0.48] { mb.block(x, y, -0.33, 0.7, 0.02, 0.02, Toy.grey) }
        }
        mb.block(1.6, 0, -1.2, 0.7, 1.9, 0.7, rgb(0xC03A30))
        mb.pyramid(1.6, 1.9, -1.2, 0.85, 0.4, 0.85, Toy.white)
        for y: Float in [0.8, 1.4] { mb.block(1.6, y, -0.845, 0.3, 0.25, 0.02, Toy.glass) }
        mb.block(-0.3, 0.68, -0.33, 0.9, 0.14, 0.03, Toy.yellow)
        park(.fireEngine, -1.3, 0.6, yaw: 0); park(.fireEngine, -0.3, 0.75, yaw: 0); park(.ambulance, 0.7, 0.5, yaw: 0)
        park(.police, 1.7, 0.4, yaw: 0.2)
        for x: Float in [-0.8, 0.2, 1.2] { somebody(V3(x, 0, 1.4), hat: Toy.yellow) }
        mb.placed(V3(2.2, 0, 1.2)) { mb.drum(V3(0, 0, 0), 0.07, 0.17, Toy.red); mb.ball(V3(0, 0.19, 0), 0.06, Toy.red, segs: 6) }   // hydrant
        mb.flag(V3(-2.2, 0, 0.6), 1.2, Toy.red)
        // A spotty fire dog.
        mb.placed(V3(-2.0, 0, 1.4), yaw: 0.8, scale: 0.55) { mb.cow() }
    }

    func orchard() {
        for r in 0..<3 {
            for c in 0..<4 {
                let x = -1.8 + Float(c) * 1.2, z = -1.4 + Float(r) * 1.2
                tree(x, z, 1.35, Pal.leaf[0])
                for i in 0..<7 {
                    let a = Float(i) * 0.9 + Float(r), h: Float = 0.42 + 0.1 * Float(i % 3)
                    mb.ball(V3(x + cos(a) * 0.45, h, z + sin(a) * 0.45), 0.045, r == 1 ? Toy.orange : Toy.red, segs: 5)
                }
            }
        }
        for (x, z) in [(-1.2, -0.7), (0.1, 0.5), (1.3, -0.8)] as [(Float, Float)] {
            mb.drum(V3(x, 0, z), 0.1, 0.12, Toy.wood, r1: 0.13)
            for i in 0..<4 { mb.ball(V3(x + cos(Float(i) * 1.6) * 0.055, 0.14, z + sin(Float(i) * 1.6) * 0.055), 0.045, Toy.red, segs: 5) }
        }
        people(3, -1.5...1.5, -0.3...0.5)
        for x: Float in [-1.6, -1.1] { for k in 0..<4 { mb.block(x, Float(k) * 0.08, 1.7, 0.25 - Float(k) * 0.02, 0.07, 0.25 - Float(k) * 0.02, Toy.yellow) } }       // beehives
        for _ in 0..<2 { animal(0.2...1.8, 1.4...1.7) { self.mb.deer() } }
    }

    func beachParty() {
        let sand = rgb(0xDDBE7E)
        // Big sandcastle.
        mb.placed(V3(-1.2, 0, -0.6)) {
            mb.block(0, 0, 0, 0.9, 0.28, 0.9, sand)
            for x: Float in [-0.42, 0.42] { for z: Float in [-0.42, 0.42] { mb.drum(V3(x, 0, z), 0.16, 0.46, sand * 1.05); mb.cone(V3(x, 0.46, z), 0.17, 0.2, sand) } }
            mb.drum(V3(0, 0.28, 0), 0.22, 0.35, sand * 1.05); mb.cone(V3(0, 0.63, 0), 0.24, 0.26, sand)
            mb.flag(V3(0, 0.85, 0), 0.25, Toy.red)
            mb.block(0, 0, 0.455, 0.2, 0.17, 0.02, sand * 0.6)
        }
        // Lifeguard tower.
        mb.placed(V3(1.6, 0, -1.0)) {
            for x: Float in [-0.24, 0.24] { for z: Float in [-0.24, 0.24] { mb.block(x, 0, z, 0.05, 0.55, 0.05, Toy.white) } }
            mb.block(0, 0.5, 0, 0.7, 0.05, 0.7, Toy.wood)
            mb.block(0, 0.55, -0.08, 0.5, 0.42, 0.42, Toy.red)
            mb.block(0, 0.7, 0.135, 0.3, 0.18, 0.02, Toy.glass)
            mb.pyramid(0, 0.97, -0.05, 0.75, 0.25, 0.7, Toy.white)
            mb.beam(V3(0, 0.52, 0.35), V3(0, 0, 0.95), 0.12, Toy.wood)
        }
        for (x, z, c, b) in [(-0.2, 1.0, Toy.red, Toy.white), (1.2, 0.9, Toy.blue, Toy.yellow)] as [(Float, Float, V3, V3)] {
            mb.block(x, 0, z, 0.03, 0.6, 0.03, Toy.white)
            mb.stripedCone(V3(x, 0.52, z), 0.45, 0.17, c, b, segs: 10)
            patch(x + 0.35, z + 0.1, 0.24, 0.55, c)
            mb.placed(V3(x + 0.35, 0.02, z - 0.1)) { mb.block(0, 0, 0.15, 0.09, 0.05, 0.3, rng.pick(Toy.skin)); mb.ball(V3(0, 0.04, -0.05), 0.045, rng.pick(Toy.skin), segs: 6) }
        }
        mb.ball(V3(0.4, 0.1, 0.1), 0.1, Toy.red); mb.lathe(V3(0.4, 0.06, 0.1), [(0.095, 0), (0.105, 0.04), (0.095, 0.08)], 8, Toy.white)
        for (x, c) in [(2.05, Toy.yellow), (2.25, Toy.mint)] as [(Float, V3)] { mb.placed(V3(x, 0, 0.1)) { mb.extrude([V2(-0.07, -0.02), V2(0.07, -0.02), V2(0.07, 0.02), V2(-0.07, 0.02)], 0, 0.6, c); mb.cone(V3(0, 0.6, 0), 0.06, 0.13, c, segs: 5) } }
        for _ in 0..<3 {                                                            // crabs
            mb.placed(V3(rng.range(-2.2, 2.2), 0, rng.range(1.4, 1.8)), yaw: rng.f() * 6.28) {
                mb.ball(V3(0, 0.05, 0), 0.07, Toy.red, ry: 0.04, segs: 7)
                for s: Float in [-1, 1] { mb.ball(V3(s * 0.09, 0.06, 0.07), 0.03, Toy.red, segs: 5); mb.block(s * 0.025, 0.08, 0.04, 0.016, 0.035, 0.016, Toy.white) }
            }
        }
        people(3, -0.6...0.8, -0.4...0.4)
        for (x, z) in [(-2.2, 0.8), (2.2, -1.8), (-2.1, -1.7)] as [(Float, Float)] { mb.placed(V3(x, 0, z), scale: 1.3) { palmShape() } }
    }

    func snowCamp() {
        mb.lathe(V3(-1.1, 0, -0.6), [(0.7, 0), (0.64, 0.3), (0.42, 0.56), (0, 0.68)], 10, rgb(0xDDEBF4))
        mb.lathe(V3(-1.1, 0.14, -0.05), [(0, 0), (0.3, 0), (0.3, 0.45), (0, 0.45)], 9, rgb(0xCFE2EE), axis: 2)
        mb.block(-1.1, 0, 0.41, 0.3, 0.28, 0.02, Toy.ink)
        for (x, z, s) in [(0.8, -0.9, 1.4), (1.6, -0.4, 1.0)] as [(Float, Float, Float)] { mb.placed(V3(x, 0, z), yaw: 0.5, scale: s) { mb.snowman() } }
        for _ in 0..<8 { animal(-0.4...2.1, 0.3...1.6) { self.mb.penguin() } }
        mb.placed(V3(-1.7, 0, 1.3), yaw: 0.9) { mb.bear(Toy.white) }
        mb.placed(V3(-1.2, 0, 1.6), yaw: 1.2, scale: 0.5) { mb.bear(Toy.white) }
        mb.placed(V3(0.1, 0, 0.0), yaw: 0.7) {                                       // sledge
            for x: Float in [-0.1, 0.1] { mb.beam(V3(x, 0.02, -0.3), V3(x, 0.02, 0.3), 0.025, Toy.red) }
            mb.block(0, 0.05, 0, 0.26, 0.03, 0.5, Toy.wood)
        }
    }

    func mine() {
        let rock = Pal.rock[2]
        mb.lathe(V3(-0.9, 0, -0.8), [(1.15, 0), (0.95, 0.6), (0.5, 1.15), (0, 1.3)], 7, rock)
        mb.block(-0.9, 0, 0.18, 0.62, 0.62, 0.2, Toy.wood); mb.block(-0.9, 0, 0.29, 0.44, 0.52, 0.02, Toy.ink)
        for x: Float in [-1.02, -0.78] { mb.beam(V3(x, 0.03, 0.2), V3(x, 0.03, 1.8), 0.03, Toy.steel) }
        for i in 0..<7 { mb.block(-0.9, 0, 0.4 + Float(i) * 0.22, 0.36, 0.02, 0.06, Toy.wood) }
        mb.block(-0.9, 0.07, 1.1, 0.3, 0.2, 0.42, Toy.grey)
        for (x, z) in [(-1.04, 0.98), (-0.76, 0.98), (-1.04, 1.22), (-0.76, 1.22)] as [(Float, Float)] { mb.block(x, 0.02, z, 0.03, 0.09, 0.09, Toy.ink) }
        func crystal(_ x: Float, _ y: Float, _ z: Float, _ s: Float, _ c: V3) {
            mb.lathe(V3(x, y, z), [(0.06 * s, 0), (0.09 * s, 0.22 * s), (0, 0.36 * s)], 5, c)
        }
        for i in 0..<4 { crystal(-1.0 + Float(i % 2) * 0.17, 0.24, 1.0 + Float(i / 2) * 0.18, 0.7, Toy.bright[(i * 3 + 4) % 8]) }
        for (x, z, c) in [(1.1, -0.8, Toy.purple), (1.9, 0.4, Toy.blue), (0.7, 1.2, Toy.pink)] as [(Float, Float, V3)] {
            for i in 0..<5 { crystal(x + cos(Float(i) * 1.3) * 0.17, 0, z + sin(Float(i) * 1.3) * 0.17, i == 0 ? 2.2 : 1.3, c) }
        }
        somebody(V3(-0.3, 0, 0.8), hat: Toy.yellow); somebody(V3(0.3, 0, 0.2), hat: Toy.yellow)
    }

    // MARK: Lighthouse and windmill

    /// Lighthouse on a beach (or low shore) next to water.
    private func shoreLighthouse() {
        guard rng.chance(0.6) else { return }
        var cands: [Int] = []
        for want in 0...1 where cands.isEmpty {
            for j in 1..<(R - 1) {
                for i in 1..<(R - 1) where level(i, j) == want && dst(i, j) >= 2.5 && free(i, j) {
                    if level(i - 1, j) < 0 || level(i + 1, j) < 0 || level(i, j - 1) < 0 || level(i, j + 1) < 0 { cands.append(i + j * R) }
                }
            }
        }
        guard !cands.isEmpty else { return }
        let k = cands[rng.int(cands.count)]
        occ[k] = true
        lighthouse(ox + Float(k % R) + 0.5, Float(level(k % R, k / R)) * World.step, oz + Float(k / R) + 0.5)
    }

    /// Windmills with turning sails on open, flat grass.
    private func windmills() {
        for _ in 0..<40 {
            let i = 1 + rng.int(R - 2), j = 1 + rng.int(R - 2), L = level(i, j)
            guard (1...3).contains(L), dst(i, j) >= 2.6, free(i, j), !field[i + j * R], forest[i + j * R] < 0.45,
                  level(i - 1, j) == L, level(i + 1, j) == L, level(i, j - 1) == L, level(i, j + 1) == L else { continue }
            for (di, dj) in [(0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)] { occ[(i + di) + (j + dj) * R] = true }
            // Sails face the overview camera, give or take.
            at(V3(ox + Float(i) + 0.5, Float(L) * World.step, oz + Float(j) + 0.5), yaw: rng.range(0.1, 1.4), windmill)
            return
        }
    }

    private func windmill() {
        mb.lathe(V3(0, 0, 0), Shp.millTower, 8, Pal.white)
        mb.lathe(V3(0, 0.95, 0), Shp.millCap, 8, Pal.millCap)
        mb.face([V3(-0.07, 0, 0.31), V3(0.07, 0, 0.31), V3(0.07, 0.24, 0.29), V3(-0.07, 0.24, 0.29)], Pal.door, out: V3(0, 0, 1))
        spinner(V3(0, 1.02, 0.3), axis: V3(0, 0, -1), period: 9) { m in
            m.box(V3(0, 0, -0.02), V3(0.09, 0.09, 0.1), Pal.darkMetal)
            for k in 0..<4 {
                let a = Float(k) * .pi / 2, u = V3(cos(a), sin(a), 0), v = V3(-sin(a), cos(a), 0)
                m.sheet([u * 0.1 - v * 0.02, u * 0.8 - v * 0.02, u * 0.8 + v * 0.15, u * 0.1 + v * 0.15], Pal.sail)
                m.beam(V3(0, 0, 0.012), u * 0.82 + V3(0, 0, 0.012), 0.025, Pal.door)
            }
        }
    }
}
