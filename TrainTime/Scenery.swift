import SceneKit
import simd

/// Everything scattered over the land tile by tile: woods, meadows, crops, beaches, towns,
/// animals, and what stands beside roads, tracks and water.
extension Gen {
    private enum Crop: Int, CaseIterable { case stripes, sunflowers, corn, pumpkins, tulips }
    private static let blossom = [rgb(0xF6B8CB), rgb(0xFAD3DD), rgb(0xF29BB6)]
    private static let autumn = [rgb(0xE8923C), rgb(0xD9603A), rgb(0xF0BC4A)]
    private static let petals = [Toy.red, Toy.yellow, Toy.white, Toy.pink, Toy.purple, Toy.blue]
    private static let foam = rgb(0xA9E3EA), shallow = rgb(0x74CEDB)

    @inline(__always) private func jitter(_ a: Float) -> Float { rng.range(-a, a) }

    func scenery() {
        var bales = 0
        var churchOK = true
        for j in 0..<R {
            for i in 0..<R {
                let k = i + j * R
                let L = level(i, j)
                if occ[k] || L < 0 { continue }
                let d = dst(i, j)
                let x = ox + Float(i) + 0.5, z = oz + Float(j) + 0.5
                let y = Float(L) * World.step
                if d < 1.6 || excluded(x, z) {
                    // Beside the tracks and roads: only grass and flowers. World's rail distance is
                    // measured along the axis and overestimates on slanted links by up to ~15%.
                    if d >= 1.0 && (1...2).contains(L) && !town[k] && !field[k] && !excluded(x, z) { meadow(x, y, z) }
                    continue
                }
                if town[k] { townTile(i, j, x, y, z, d, churchOK: &churchOK); continue }
                if field[k] { crop(x, y, z, k, bales: &bales); continue }
                switch L {
                case 0: beach(i, j, x, y, z)
                case 1...4: grassland(k, L, x, y, z)
                case 5...7: rocks(k, L, x, y, z)
                default: snow(L, x, y, z)
                }
            }
        }
    }

    // MARK: Grass and woods

    /// Tufts of grass everywhere, flowers in drifts of one or two colours.
    private func meadow(_ x: Float, _ y: Float, _ z: Float) {
        if rng.chance(0.3) { tuft(x + jitter(0.4), y, z + jitter(0.4), rgb(0x86B455)) }
        let drift = valueNoise(x / 7, z / 7, seed &+ 71)
        guard drift > 0.62, rng.chance(0.75) else { return }
        let hue = Int(valueNoise(x / 19, z / 19, seed &+ 72) * 17)
        for _ in 0..<(2 + rng.int(4)) {
            flower(x + jitter(0.45), y, z + jitter(0.45), Gen.petals[(hue + rng.int(2)) % Gen.petals.count])
        }
    }

    private func tuft(_ x: Float, _ y: Float, _ z: Float, _ c: V3) {
        for _ in 0..<3 {
            let a = rng.f() * 6.28, h = rng.range(0.08, 0.16)
            let s = V3(cos(a), 0, sin(a)) * 0.022, p = V3(x + jitter(0.05), y, z + jitter(0.05))
            tiny.face([p - s, p + s, p + V3(jitter(0.05), h, jitter(0.05))], c, out: V3(1, 0.5, 1))
        }
    }

    /// A stem with a flat four-cornered bloom facing the sky.
    private func flower(_ x: Float, _ y: Float, _ z: Float, _ c: V3) {
        let h = rng.range(0.07, 0.13), r = rng.range(0.03, 0.048), a = rng.f()
        tiny.face([V3(x - 0.008, y, z + 0.008), V3(x + 0.008, y, z - 0.008), V3(x, y + h, z)], Toy.green, out: V3(1, 0, 1))
        let ring = (0..<4).map { i -> V3 in let t = a + Float(i) * .pi / 2; return V3(x + cos(t) * r, y + h, z + sin(t) * r) }
        tiny.face(ring, c, out: up)
        let m = r * 0.35
        tiny.face(ring.map { V3(x + ($0.x - x) * m / r, y + h + 0.006, z + ($0.z - z) * m / r) }, Toy.yellow * 0.95, out: up)
    }

    private func grassland(_ k: Int, _ L: Int, _ x: Float, _ y: Float, _ z: Float) {
        let fn = forest[k]
        let dense = fn > 0.6
        guard rng.chance(smooth01((fn - 0.48) / 0.14) * 0.9 + 0.035) else {
            meadow(x, y, z)
            open(L, x, y, z)
            return
        }
        let pCon: Float = L == 4 ? 0.6 : (L == 3 ? 0.4 : (dense && L == 2 ? 0.2 : 0.03))
        if dense && rng.chance(0.55) {
            plant(x - 0.2 + jitter(0.06), y, z - 0.17 + jitter(0.06), rng.range(0.75, 1.05), pCon)
            plant(x + 0.2 + jitter(0.06), y, z + 0.19 + jitter(0.06), rng.range(0.75, 1.05), pCon)
        } else {
            plant(x + jitter(0.22), y, z + jitter(0.22), rng.range(0.8, 1.3), pCon)
        }
        if rng.chance(0.07) {
            for _ in 0..<(1 + rng.int(3)) { toadstool(x + jitter(0.45), y, z + jitter(0.45), rng.range(0.8, 1.4)) }
        }
        if rng.chance(0.012) { woodlandAnimal(x, y, z) }
    }

    /// Now and then something to discover on open grass.
    private func open(_ L: Int, _ x: Float, _ y: Float, _ z: Float) {
        let r = rng.f()
        if r < 0.03 { bush(x + jitter(0.25), y, z + jitter(0.25)) }
        else if r < 0.036 { flock(x, y, z) }
        else if r < 0.041 { woodlandAnimal(x, y, z) }
        else if r < 0.046 { picnic(x, y, z) }
        else if r < 0.051 { rock(x, y, z, rng.range(0.4, 0.8)) }
    }

    private func stand(_ x: Float, _ y: Float, _ z: Float, scale: Float = 1, _ draw: () -> Void) {
        mb.setXf(at: V3(x, y, z), yaw: rng.f() * 6.28, scale: scale)
        draw()
        mb.resetXf()
    }

    private func flock(_ x: Float, _ y: Float, _ z: Float) {
        let kind = rng.int(3)
        for (dx, dz) in [(-0.25, -0.22), (0.24, -0.1), (-0.05, 0.27)] as [(Float, Float)] {
            stand(x + dx, y, z + dz) {
                switch kind {
                case 0: mb.sheep(rng.chance(0.15) ? Toy.ink * 1.6 : Toy.white)
                case 1: mb.cow(rng.chance(0.5) ? Toy.ink : rgb(0xA8683A))
                default: mb.horse(rng.pick([rgb(0xA8683A), rgb(0xE8DCC8), rgb(0x6A4630)]), rng.pick([Toy.ink, Toy.white]))
                }
            }
        }
    }

    private func woodlandAnimal(_ x: Float, _ y: Float, _ z: Float) {
        switch rng.int(5) {
        case 0: stand(x, y, z) { mb.deer() }
        case 1: stand(x, y, z) { mb.bear(rgb(0x8A5A3C)) }
        default:
            for _ in 0..<2 { stand(x + jitter(0.4), y, z + jitter(0.4), scale: 1.1) { mb.bunny(rng.pick([Toy.white, rgb(0xB08A66), rgb(0x8E8A86)])) } }
        }
    }

    private func picnic(_ x: Float, _ y: Float, _ z: Float) {
        let c = rng.pick([Toy.red, Toy.blue, Toy.green])
        for i in 0..<4 {
            for j in 0..<4 {
                let x0 = x - 0.3 + Float(i) * 0.15, z0 = z - 0.3 + Float(j) * 0.15
                tiny.face([V3(x0, y + 0.012, z0), V3(x0 + 0.15, y + 0.012, z0), V3(x0 + 0.15, y + 0.012, z0 + 0.15), V3(x0, y + 0.012, z0 + 0.15)],
                          (i + j) % 2 == 0 ? c : Toy.white, out: up)
            }
        }
        mb.block(x, y, z, 0.13, 0.08, 0.09, Toy.wood)
        for (dx, dz) in [(-0.25, 0.05), (0.22, -0.12)] as [(Float, Float)] {
            stand(x + dx, y, z + dz, scale: 0.85) { mb.person(rng.pick(Toy.bright), Toy.blue, skin: rng.pick(Toy.skin)) }
        }
    }

    @inline(__always) private func plant(_ x: Float, _ y: Float, _ z: Float, _ s: Float, _ pConifer: Float) {
        if rng.chance(pConifer) { conifer(x, y, z, s); return }
        // Groves of cherry blossom and of autumn colours among the green.
        let g = valueNoise(x / 21, z / 21, seed &+ 81)
        let leaf = g > 0.78 ? rng.pick(Gen.blossom) : g < 0.2 ? rng.pick(Gen.autumn) : rng.pick(Pal.leaf)
        roundTree(x, y, z, s, leaf)
        if g >= 0.2 && g <= 0.78 && rng.chance(0.1) {
            for i in 0..<5 { let a = Float(i) * 1.26; tiny.ball(V3(x + cos(a) * 0.33 * s, y + 0.42 * s, z + sin(a) * 0.33 * s), 0.035, Toy.red, segs: 4) }
        }
    }

    // MARK: Rocks and snow

    private func rocks(_ k: Int, _ L: Int, _ x: Float, _ y: Float, _ z: Float) {
        let pForest = smooth01((forest[k] - 0.48) / 0.14) * 0.9 + 0.035
        if L == 5 && rng.chance(pForest * 0.7) || L == 6 && rng.chance(pForest * 0.2) {
            conifer(x + jitter(0.22), y, z + jitter(0.22), rng.range(0.8, 1.2))
        } else if rng.chance(0.13) {
            rock(x + jitter(0.2), y, z + jitter(0.2), rng.range(0.7, 1.4))
            if rng.chance(0.4) { rock(x + jitter(0.3), y, z + jitter(0.3), rng.range(0.4, 0.7)) }
        } else if rng.chance(0.012) {
            stand(x, y, z, scale: 0.9) { mb.sheep(rgb(0xE0D4C0)) }          // mountain goats, more or less
        } else if rng.chance(0.15) {
            tuft(x + jitter(0.4), y, z + jitter(0.4), rgb(0x9C9A58))
        }
    }

    private func snow(_ L: Int, _ x: Float, _ y: Float, _ z: Float) {
        let r = rng.f()
        if r < 0.07 && L == 8 { conifer(x + jitter(0.2), y, z + jitter(0.2), rng.range(0.7, 1.0), snow: true) }
        else if r < 0.085 { stand(x, y, z, scale: 1.1) { mb.snowman() } }
        else if r < 0.1 { for _ in 0..<3 { stand(x + jitter(0.35), y, z + jitter(0.35)) { mb.penguin() } } }
    }

    // MARK: Fields

    private func crop(_ x: Float, _ y: Float, _ z: Float, _ k: Int, bales: inout Int) {
        // One crop per patch.
        let kind = Crop(rawValue: Int(rand01(Int(floor(x / 17)), Int(floor(z / 17)), seed &+ 43) * Float(Crop.allCases.count))) ?? .stripes
        let ploughed = topCol[k] == Pal.crop
        switch kind {
        case .stripes:
            if bales < 10 && rng.chance(0.03) { hayBales(x, y, z); bales += 1 }
            else if ploughed { for i in 0..<4 { tuft(x - 0.375 + Float(i) * 0.25, y, z + jitter(0.3), rgb(0x7FB24A)) } }
            else if rng.chance(0.012) { stand(x, y, z, scale: 0.9) { mb.person(Toy.blue, Toy.blue, hat: rgb(0xEAD480)) } }
        case .sunflowers:
            guard ploughed else { return }
            for (dx, dz) in [(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)] as [(Float, Float)] {
                let p = V3(x + dx + jitter(0.05), y, z + dz + jitter(0.05)), h = rng.range(0.28, 0.38)
                tiny.beam(p, p + V3(0, h, 0), 0.02, Toy.green)
                // The flower leans towards +x+z, where the overview looks from.
                let c = p + V3(0.02, h, 0.02), u = V3(-0.71, 0, 0.71), v = V3(-0.35, 0.87, -0.35)
                func disc(_ r: Float, _ o: Float) -> [V3] { (0..<7).map { let a = Float($0) * 0.8976; return c + (u * cos(a) + v * sin(a)) * r + V3(o, o, o) } }
                tiny.face(disc(0.095, 0), Toy.yellow, out: V3(1, 0.6, 1)); tiny.face(disc(0.045, 0.006), Toy.wood, out: V3(1, 0.6, 1))
            }
        case .corn:
            for i in 0..<3 where ploughed {
                let p = V3(x - 0.33 + Float(i) * 0.33, y, z + jitter(0.25)), h = rng.range(0.3, 0.42)
                tiny.cone(p, 0.06, h, rgb(0x6FAE45), segs: 4)
                tiny.block(p.x + 0.03, p.y + h * 0.5, p.z + 0.03, 0.035, 0.09, 0.035, Toy.yellow)
            }
        case .pumpkins:
            guard ploughed else { return }
            for _ in 0..<2 {
                let p = V3(x + jitter(0.35), y, z + jitter(0.35)), r = rng.range(0.07, 0.12)
                tiny.lathe(p, [(r * 0.7, 0), (r, r * 0.7), (r * 0.6, r * 1.3), (0, r * 1.25)], 6, Toy.orange)
                tiny.block(p.x, p.y + r * 1.2, p.z, 0.02, 0.05, 0.02, Toy.green)
            }
        case .tulips:
            let c = Gen.petals[(Int(floor(x)) &+ Int(floor(z))) & 3]
            for i in 0..<6 { flower(x - 0.4 + Float(i % 3) * 0.35, y, z - 0.25 + Float(i / 3) * 0.45, c) }
        }
    }

    // MARK: Beach and water's edge

    private func beach(_ i: Int, _ j: Int, _ x: Float, _ y: Float, _ z: Float) {
        let r = rng.f()
        if r < 0.04 { palm(x + jitter(0.2), y, z + jitter(0.2)) }
        else if r < 0.052 { parasol(x, y, z); stand(x + 0.3, y, z - 0.25, scale: 0.9) { mb.person(rng.pick(Toy.bright), rng.pick(Toy.skin), skin: rng.pick(Toy.skin)) } }
        else if r < 0.06 { sandcastle(x, y, z) }
        else if r < 0.065 { mb.ball(V3(x, y + 0.09, z), 0.09, rng.pick(Toy.bright)) }
        else if r < 0.08 { starfish(x, y, z) }
        else if r < 0.088 { stand(x, y, z) { turtle() } }
        else if r < 0.14 { tiny.ball(V3(x + jitter(0.4), y + 0.01, z + jitter(0.4)), 0.03, rng.pick([Toy.white, Toy.pink, Toy.orange]), segs: 4) }
        else if r < 0.19 { tuft(x + jitter(0.4), y, z + jitter(0.4), rgb(0xB9B565)) }
    }

    private func sandcastle(_ x: Float, _ y: Float, _ z: Float) {
        let c = rgb(0xDDBE7E)
        stand(x, y, z) {
            mb.block(0, 0, 0, 0.3, 0.1, 0.3, c)
            for a: Float in [-0.14, 0.14] { for b: Float in [-0.14, 0.14] { mb.drum(V3(a, 0, b), 0.055, 0.17, c * 1.05, segs: 6) } }
            mb.cone(V3(0, 0.1, 0), 0.08, 0.16, c, segs: 6)
            mb.flag(V3(0, 0.2, 0), 0.17, Toy.red)
        }
        mb.drum(V3(x + 0.33, y, z + 0.1), 0.045, 0.08, Toy.blue, r1: 0.06, segs: 6)
    }

    private func starfish(_ x: Float, _ y: Float, _ z: Float) {
        for i in 0..<5 {
            let a = Float(i) * 1.2566, d = V3(cos(a), 0, sin(a)), s = V3(-sin(a), 0, cos(a)) * 0.025
            let c = V3(x, y + 0.02, z)
            tiny.face([c - s, c + s, c + d * 0.1 - V3(0, 0.012, 0)], Toy.orange, out: up)
        }
    }

    private func turtle() {
        let c = rgb(0x5FAE58)
        mb.lathe(V3(0, 0.02, 0), [(0.13, 0), (0.1, 0.06), (0, 0.1)], 8, c)
        mb.ball(V3(0, 0.05, 0.15), 0.035, c * 1.3, segs: 6)
        for x: Float in [-0.11, 0.11] { for z: Float in [-0.08, 0.09] { mb.block(x, 0, z, 0.06, 0.02, 0.05, c * 1.3) } }
    }

    /// Pale water along the shore, wavelets further out, reeds, lilies, rocks and buoys.
    func shallows() {
        let y = World.waterY + 0.006
        for j in 0..<R {
            for i in 0..<R where level(i, j) < 0 {
                let x0 = ox + Float(i), z0 = oz + Float(j), x = x0 + 0.5, z = z0 + 0.5
                var shores: [(V2, V2)] = []                   // edge middle, inward normal
                if level(i - 1, j) >= 0 { shores.append((V2(x0, z), V2(1, 0))) }
                if level(i + 1, j) >= 0 { shores.append((V2(x0 + 1, z), V2(-1, 0))) }
                if level(i, j - 1) >= 0 { shores.append((V2(x, z0), V2(0, 1))) }
                if level(i, j + 1) >= 0 { shores.append((V2(x, z0 + 1), V2(0, -1))) }
                if shores.isEmpty {
                    if rng.chance(0.05) { wavelet(x + jitter(0.3), y, z + jitter(0.3)) }
                    continue
                }
                ground.face([V3(x0, y, z0), V3(x0 + 1, y, z0), V3(x0 + 1, y, z0 + 1), V3(x0, y, z0 + 1)], Gen.shallow, out: up)
                for (m, n) in shores {
                    let t = V2(-n.y, n.x) * 0.5, q = m + n * 0.13
                    ground.face([V3(m.x - t.x, y + 0.004, m.y - t.y), V3(m.x + t.x, y + 0.004, m.y + t.y), V3(q.x + t.x, y + 0.004, q.y + t.y), V3(q.x - t.x, y + 0.004, q.y - t.y)],
                                Gen.foam, out: up)
                }
                if dst(i, j) < 1.8 { continue }                // keep bridges clear
                let (m, n) = shores[0], r = rng.f()
                if r < 0.16 {
                    for _ in 0..<5 {
                        let p = m + n * rng.range(0.08, 0.35) + V2(-n.y, n.x) * jitter(0.45), h = rng.range(0.25, 0.45)
                        tiny.beam(V3(p.x, y, p.y), V3(p.x + jitter(0.04), y + h, p.y), 0.016, rgb(0x7FA650))
                        if rng.chance(0.5) { tiny.block(p.x, y + h * 0.8, p.y, 0.035, 0.1, 0.035, Toy.wood) }
                    }
                } else if r < 0.26 {
                    for _ in 0..<3 {
                        let p = V2(x + jitter(0.3), z + jitter(0.3)), s = rng.range(0.08, 0.14)
                        tiny.face((0..<7).map { let a = Float($0) * 0.8; return V3(p.x + cos(a) * s, y + 0.012, p.y + sin(a) * s) }, rgb(0x5FAE58), out: up)
                        if rng.chance(0.5) { tiny.cone(V3(p.x, y + 0.012, p.y), 0.05, 0.06, Toy.pink, segs: 5) }
                    }
                } else if r < 0.3 {
                    mb.lathe(V3(m.x + n.x * 0.35, y - 0.05, m.y + n.y * 0.35), [(0.2, 0), (0.17, 0.13), (0, 0.2)], 6, rng.pick(Pal.rock))
                    mb.ball(V3(m.x + n.x * 0.35, y + 0.19, m.y + n.y * 0.35), 0.045, Toy.white, segs: 6)      // gull
                }
            }
        }
    }

    private func wavelet(_ x: Float, _ y: Float, _ z: Float) {
        // Short strokes that run left to right on screen in the overview.
        let u = V3(0.7071, 0, -0.7071), v = V3(0.7071, 0, 0.7071), l = rng.range(0.12, 0.26)
        for k in 0..<2 {
            let c = V3(x, y, z) + u * (Float(k) * 0.17) + v * (Float(k) * 0.12)
            tiny.face([c - u * l, c + v * 0.03, c + u * l, c - v * 0.012], Gen.foam, out: up)
        }
    }

    // MARK: Town

    private func townTile(_ i: Int, _ j: Int, _ x: Float, _ y: Float, _ z: Float, _ d: Float, churchOK: inout Bool) {
        let r = rng.f()
        if r < 0.44 {
            building(i, j, x, y, z, d, churchOK: &churchOK)
            occ[i + j * R] = true
        } else if r < 0.55 {
            // Tree in a round bed of flowers.
            tiny.drum(V3(x, y, z), 0.24, 0.05, Pal.stone, segs: 8)
            roundTree(x, y, z, rng.range(0.7, 1.0), rng.pick(rng.chance(0.3) ? Gen.blossom : Pal.leaf))
            for q in 0..<5 { let a = Float(q) * 1.26; flower(x + cos(a) * 0.17, y + 0.04, z + sin(a) * 0.17, rng.pick(Gen.petals)) }
        } else if r < 0.63 {
            for _ in 0..<(1 + rng.int(2)) {
                stand(x + jitter(0.35), y, z + jitter(0.35), scale: rng.range(0.7, 1.05)) {
                    mb.person(rng.pick(Toy.bright), rng.pick([Toy.blue, Toy.ink, Toy.wood]), hat: rng.chance(0.25) ? rng.pick(Toy.bright) : nil, skin: rng.pick(Toy.skin))
                }
            }
        } else if r < 0.68 {
            lampPost(x, y, z, V2(0, 1))
        } else if r < 0.72 {
            mb.setXf(at: V3(x, y, z), yaw: rng.chance(0.5) ? 0 : .pi / 2); bench(0, 0); mb.resetXf()
        } else if r < 0.75 {
            fountain(x, y, z)
        } else if r < 0.79 {
            stall(x, y, z)
        } else if r < 0.82 {
            hopscotch(x, y, z)
        }
    }

    func lampPost(_ x: Float, _ y: Float, _ z: Float, _ arm: V2) {
        let c = Pal.darkMetal
        mb.block(x, y, z, 0.035, 0.62, 0.035, c)
        let e = V3(x + arm.x * 0.2, y + 0.63, z + arm.y * 0.2)
        mb.beam(V3(x, y + 0.6, z), e, 0.028, c)
        mb.box(e - V3(0, 0.025, 0), V3(0.09, 0.05, 0.09), Pal.lamp, top: c)
    }

    private func fountain(_ x: Float, _ y: Float, _ z: Float) {
        let p = V3(x, y, z)
        mb.lathe(p, [(0.36, 0), (0.36, 0.11), (0.3, 0.11), (0.3, 0.07)], 10, Pal.stone)
        mb.lathe(p + V3(0, 0.075, 0), [(0.3, 0), (0, 0.001)], 10, Gen.shallow)
        mb.drum(p, 0.05, 0.28, Pal.stone)
        mb.lathe(p + V3(0, 0.28, 0), [(0.03, 0), (0.14, 0.05), (0, 0.055)], 8, Pal.stone)
        tiny.lathe(p + V3(0, 0.33, 0), [(0.02, 0), (0.05, 0.12), (0, 0.17)], 6, Gen.foam)
    }

    private func stall(_ x: Float, _ y: Float, _ z: Float) {
        let c = rng.pick(Toy.bright)
        mb.setXf(at: V3(x, y, z), yaw: rng.chance(0.5) ? 0 : .pi / 2)
        mb.block(0, 0, 0, 0.62, 0.2, 0.3, Toy.wood)
        for (n, fx) in [Float(-0.2), 0, 0.2].enumerated() { for q in 0..<3 { mb.ball(V3(fx + Float(q % 2) * 0.05 - 0.025, 0.22, -0.08 + Float(q) * 0.08), 0.032, [Toy.red, Toy.orange, Toy.green][n], segs: 5) } }
        for fx: Float in [-0.3, 0.3] { mb.block(fx, 0.2, -0.12, 0.025, 0.33, 0.025, Toy.white) }
        for q in 0..<6 {
            let x0 = -0.36 + Float(q) * 0.12
            mb.sheet([V3(x0, 0.58, -0.18), V3(x0 + 0.12, 0.58, -0.18), V3(x0 + 0.12, 0.46, 0.24), V3(x0, 0.46, 0.24)], q % 2 == 0 ? c : Toy.white)
        }
        mb.resetXf()
    }

    private func hopscotch(_ x: Float, _ y: Float, _ z: Float) {
        for n in 0..<6 {
            let two = n % 3 == 1, zc = z - 0.4 + Float(n) * 0.15
            for q in 0..<(two ? 2 : 1) {
                let xc = x + (two ? Float(q) * 0.15 - 0.075 : 0), h: Float = 0.065
                tiny.face([V3(xc - h, y + 0.006, zc - h), V3(xc + h, y + 0.006, zc - h), V3(xc + h, y + 0.006, zc + h), V3(xc - h, y + 0.006, zc + h)], Toy.bright[(n + q) % 8], out: up)
            }
        }
    }

    // MARK: Beside roads and railways

    /// True for dry, level ground at infrastructure height with nothing on it.
    private func verge(_ q: V2) -> Bool {
        let i = Int(floor(q.x - ox)), j = Int(floor(q.y - oz))
        guard i >= 0, i < R, j >= 0, j < R else { return false }
        return level(i, j) == World.infraLevel && !excluded(q.x, q.y) && !occ[i + j * R]
    }

    /// Street lamps in town and signposts elsewhere along roads, telegraph poles along tracks.
    func roadside() {
        for e in [EdgeKey(vertical: true, k: rx, m: rz), EdgeKey(vertical: false, k: rx, m: rz)] {
            guard e.vertical ? World.hasV(e.k, e.m) : World.hasH(e.k, e.m) else { continue }
            let p = World.roadPath(vertical: e.vertical, e.k, e.m)
            var s: Float = 3, side: Float = 1
            while s < p.length - 3 {
                let d = p.dir(s), n = V2(-d.y, d.x) * side
                let q = p.sample(s).p + n * 0.8
                if verge(q) && World.railDist(q.x, q.y) > 1.6 {
                    let k = Int(floor(q.x - ox)) + Int(floor(q.y - oz)) * R
                    if town[k] { lampPost(q.x, World.infraY, q.y, -n) }
                    else if rng.chance(0.2) { roadSign(q, facing: side > 0 ? -d : d) }
                }
                s += 2.6; side = -side
            }
        }
        for l in [RailLink(vertical: false, k: rx, m: rz), RailLink(vertical: true, k: rx, m: rz)] where World.hasLink(l) {
            let p = World.linkPath(l)
            var last: V2?
            var s: Float = 1.5
            while s < p.length - 1 {
                let d = p.dir(s), c = p.sample(s).p
                let q = c + V2(d.y, -d.x)            // the side the chase camera does not ride on
                if verge(q) && World.roadDist(q.x, q.y) > 1.2 && !World.railCoveredAt(c, link: l) {
                    telegraphPole(q, d, from: last)
                    last = q
                } else {
                    last = nil
                }
                s += 3
            }
        }
    }

    private func telegraphPole(_ q: V2, _ d: V2, from last: V2?) {
        let y = World.infraY, n = V2(-d.y, d.x)
        mb.block(q.x, y, q.y, 0.045, 0.95, 0.045, Pal.trunk)
        func tip(_ p: V2, _ o: Float) -> V3 { V3(p.x + n.x * o, y + 0.89, p.y + n.y * o) }
        mb.beam(tip(q, -0.17), tip(q, 0.17), 0.03, Pal.trunk)
        guard let last else { return }
        for o: Float in [-0.14, 0.14] {
            let a = tip(last, o), b = tip(q, o), m = (a + b) / 2 - V3(0, 0.1, 0)
            tiny.beam(a, m, 0.01, Toy.ink); tiny.beam(m, b, 0.01, Toy.ink)
        }
    }

    /// Warning triangle with an animal-crossing dot, or a round sign.
    private func roadSign(_ q: V2, facing f: V2) {
        mb.setXf(at: V3(q.x, World.infraY, q.y), yaw: atan2(f.x, f.y))
        mb.block(0, 0, 0, 0.025, 0.42, 0.025, Toy.grey)
        if rng.chance(0.5) {
            mb.sheet([V3(-0.12, 0.4, 0.016), V3(0.12, 0.4, 0.016), V3(0, 0.61, 0.016)], Toy.red)
            mb.sheet([V3(-0.07, 0.43, 0.02), V3(0.07, 0.43, 0.02), V3(0, 0.55, 0.02)], Toy.yellow)
        } else {
            mb.lathe(V3(0, 0.5, 0.016), [(0.1, 0), (0, 0.002)], 10, Toy.blue, axis: 2)
            mb.lathe(V3(0, 0.5, 0.012), [(0, -0.002), (0.1, 0)], 10, Toy.grey, axis: 2)
            mb.box(V3(0, 0.5, 0.022), V3(0.1, 0.03, 0.006), Toy.white)
        }
        mb.resetXf()
    }
}
