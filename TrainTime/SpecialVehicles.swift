import SceneKit
import simd

/// What can be met on the roads. `traffic` lists each kind as often as it should turn up.
enum RoadKind {
    case smallCar, hatchback, bus, truck, van
    case fireEngine, police, ambulance, garbageTruck, iceCream, mixer, dumpTruck, tractor, raceCar

    static let traffic: [RoadKind] = [
        .smallCar, .smallCar, .smallCar, .smallCar, .hatchback, .hatchback, .hatchback, .hatchback,
        .bus, .bus, .truck, .truck, .van, .van, .fireEngine, .fireEngine, .police, .police, .ambulance,
        .garbageTruck, .garbageTruck, .iceCream, .iceCream, .mixer, .mixer, .dumpTruck, .dumpTruck, .tractor, .raceCar,
    ]

    /// Bumper to bumper.
    var length: Float {
        switch self {
        case .smallCar: return 0.62
        case .hatchback, .police: return 0.68
        case .bus: return 1.05
        case .truck, .garbageTruck, .mixer: return 1.0
        case .van, .ambulance, .iceCream: return 0.75
        case .fireEngine: return 1.1
        case .dumpTruck: return 0.95
        case .tractor: return 1.05
        case .raceCar: return 0.72
        }
    }
}

/// What can be met on the water, including a few animals who are treated just like boats.
enum BoatKind {
    case sailboat, tugboat, cargoShip, smallBoat, pirateShip, ducks, whale, submarine, ferry

    static let traffic: [BoatKind] = [
        .sailboat, .sailboat, .sailboat, .sailboat, .tugboat, .tugboat, .smallBoat, .smallBoat,
        .cargoShip, .pirateShip, .pirateShip, .ducks, .ducks, .ducks, .whale, .whale, .submarine, .submarine, .ferry,
    ]

    var length: Float {
        switch self {
        case .sailboat: return 1.0
        case .tugboat: return 0.9
        case .cargoShip: return 2.2
        case .smallBoat: return 0.6
        case .pirateShip: return 1.6
        case .ducks: return 0.8
        case .whale: return 1.5
        case .submarine: return 1.2
        case .ferry: return 2.0
        }
    }

    /// Where smoke (or a whale's spout) comes out, how often in seconds, and how big it is.
    var funnel: (at: V3, interval: Float, size: Float)? {
        switch self {
        case .tugboat: return (V3(0, 0.48, -0.15), 0.7, 0.6)
        case .ferry: return (V3(0, 0.78, -0.3), 0.9, 0.7)
        case .whale: return (V3(0, 0.36, 0.3), 0.55, 0.9)
        default: return nil
        }
    }
}

enum FlyerKind: CaseIterable {
    case biplane, balloon, helicopter, airship

    var speed: Float {
        switch self {
        case .biplane: return 3.6
        case .balloon: return 0.55
        case .helicopter: return 2.4
        case .airship: return 1.2
        }
    }

    /// All fly clear of the highest hills (2.7) and what stands on them.
    var altitude: Float {
        switch self {
        case .biplane: return 6.2
        case .balloon: return 5.4
        case .helicopter: return 4.8
        case .airship: return 7.6
        }
    }

    var size: Float {
        switch self {
        case .biplane: return 0.8
        case .balloon: return 0.9
        case .helicopter: return 0.7
        case .airship: return 1.3
        }
    }
}

extension Vehicles {
    /// Adds a part that keeps turning by itself.
    private static func spin(_ node: SCNNode, _ part: SCNNode, at p: V3, axis: V3, period: TimeInterval) -> SCNNode {
        part.simdPosition = p
        part.runAction(.repeatForever(.rotate(by: 2 * .pi, around: SCNVector3(axis), duration: period)))
        node.addChildNode(part)
        return node
    }

    // MARK: - Road

    static func roadVehicle(_ kind: RoadKind, _ variant: Int) -> SCNNode {
        switch kind {
        case .smallCar: return smallCar(variant)
        case .hatchback: return hatchback(variant)
        case .bus: return bus(variant)
        case .truck: return truck(variant)
        case .van: return pickupOrVan(variant)
        case .fireEngine: return fireEngine()
        case .police: return police()
        case .ambulance: return ambulance()
        case .garbageTruck: return garbageTruck()
        case .iceCream: return iceCreamVan(variant)
        case .mixer: return mixer(variant)
        case .dumpTruck: return dumpTruck()
        case .tractor: return tractor(variant)
        case .raceCar: return raceCar(variant)
        }
    }

    /// Flashing roof light: a little box with two blue and two pale sides, turning.
    private static func beacon(_ node: SCNNode, at p: V3) -> SCNNode {
        let lamp = make("beacon") { m in
            let h: Float = 0.03
            for (i, d) in [V3(1, 0, 0), V3(0, 0, 1), V3(-1, 0, 0), V3(0, 0, -1)].enumerated() {
                let s = V3(-d.z, 0, d.x) * h, o = d * h
                m.face([o - s, o + s, o + s + V3(0, 0.05, 0), o - s + V3(0, 0.05, 0)], i % 2 == 0 ? rgb(0x2F6BFF) : rgb(0xCFE4FF), out: d)
            }
            m.face([V3(-h, 0.05, -h), V3(h, 0.05, -h), V3(h, 0.05, h), V3(-h, 0.05, h)], rgb(0x2F6BFF), out: V3(0, 1, 0))
        }
        return spin(node, lamp, at: p, axis: V3(0, 1, 0), period: 0.9)
    }

    /// Lorry chassis and cab, front bumper at `half`.
    private static func lorry(_ m: MeshBuilder, half: Float, cab: V3, axles: [Float]) {
        roadAxles(m, axles, r: 0.07)
        m.block(0, 0.06, -0.02, 0.28, 0.06, half * 2 - 0.08, ink)
        let z = half - 0.145
        m.block(0, 0.06, z, 0.33, 0.32, 0.23, cab)
        m.block(0, 0.24, z, 0.34, 0.1, 0.24, glass)
        m.block(0, 0.38, z, 0.33, 0.03, 0.23, cab * 0.85)
        m.block(0, 0.05, half - 0.02, 0.33, 0.05, 0.04, bumperGrey)
        for sx: Float in [-0.11, 0.11] { m.block(sx, 0.12, half - 0.027, 0.06, 0.04, 0.012, lamp) }
    }

    private static func fireEngine() -> SCNNode {
        let n = make("fire") { m in
            lorry(m, half: 0.55, cab: red, axles: [-0.36, 0.38])
            m.block(0, 0.12, -0.15, 0.34, 0.26, 0.76, red)
            m.block(0, 0.2, -0.15, 0.345, 0.04, 0.765, white)
            for sx: Float in [-0.172, 0.172] { for z: Float in [-0.38, -0.15, 0.08] { m.block(sx, 0.25, z, 0.008, 0.1, 0.17, steel) } }
            // Ladder: two rails and rungs, resting on the cab and reaching out behind.
            for sx: Float in [-0.06, 0.06] { m.beam(V3(sx, 0.43, -0.55), V3(sx, 0.52, 0.42), 0.022, white) }
            for i in 0..<9 { let t = Float(i) / 8; m.beam(V3(-0.06, 0.43 + 0.09 * t, -0.53 + 0.93 * t), V3(0.06, 0.43 + 0.09 * t, -0.53 + 0.93 * t), 0.018, white) }
            m.drum(V3(0, 0.38, -0.3), 0.08, 0.05, bumperGrey)
            for sx: Float in [-0.12, 0.12] { m.block(sx, 0.14, -0.534, 0.05, 0.035, 0.012, tailLamp) }
        }
        return beacon(n, at: V3(0.11, 0.41, 0.42))
    }

    private static func police() -> SCNNode {
        let n = make("police") { m in
            roadAxles(m, [-0.2, 0.2], r: 0.065)
            let blue = rgb(0x2F63C0)
            m.block(0, 0.06, 0, 0.32, 0.14, 0.62, white)
            m.block(0, 0.1, 0, 0.325, 0.05, 0.5, blue)
            bumpers(m, half: 0.34, depth: 0.04)
            m.block(0, 0.2, -0.05, 0.29, 0.13, 0.36, white)
            m.block(0, 0.215, -0.05, 0.3, 0.08, 0.37, glass)
            m.block(0, 0.33, -0.05, 0.3, 0.025, 0.37, blue)
            lights(m, front: 0.31, back: -0.31, y: 0.14)
        }
        return beacon(n, at: V3(0, 0.355, -0.05))
    }

    private static func ambulance() -> SCNNode {
        let n = make("ambulance") { m in
            roadAxles(m, [-0.22, 0.22], r: 0.068)
            m.block(0, 0.06, 0, 0.32, 0.13, 0.71, white)
            bumpers(m, half: 0.375, depth: 0.04)
            m.block(0, 0.19, -0.11, 0.33, 0.24, 0.49, white)
            m.block(0, 0.19, 0.17, 0.3, 0.14, 0.13, glass)
            m.block(0, 0.14, 0, 0.335, 0.04, 0.715, tailLamp)
            for sx: Float in [-0.167, 0.167] {
                m.block(sx, 0.24, -0.12, 0.006, 0.14, 0.045, tailLamp)
                m.block(sx, 0.2875, -0.12, 0.006, 0.045, 0.14, tailLamp)
            }
            lights(m, front: 0.355, back: -0.355, y: 0.14)
        }
        return beacon(n, at: V3(0, 0.43, 0.04))
    }

    private static func garbageTruck() -> SCNNode {
        make("garbage") { m in
            let g = rgb(0x4AA36A)
            lorry(m, half: 0.5, cab: rgb(0xF4F1EA), axles: [-0.34, -0.2, 0.34])
            m.block(0, 0.12, -0.1, 0.36, 0.36, 0.52, g, top: g * 1.15)
            for z: Float in [-0.25, -0.1, 0.05] { m.block(0, 0.13, z, 0.372, 0.34, 0.03, g * 0.8) }
            m.extrude([V2(-0.17, -0.48), V2(0.17, -0.48), V2(0.17, -0.36), V2(-0.17, -0.36)], 0.12, 0.42, g * 0.7)
            m.block(0, 0.14, -0.485, 0.24, 0.14, 0.01, ink)
        }
    }

    private static func iceCreamVan(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 2)
        return make("ice-\(v)") { m in
            let body = v == 0 ? Toy.pink : Toy.mint, cream = rgb(0xFFF6E0)
            roadAxles(m, [-0.22, 0.22], r: 0.068)
            m.block(0, 0.06, 0, 0.32, 0.14, 0.71, body)
            bumpers(m, half: 0.375, depth: 0.04)
            m.block(0, 0.2, -0.1, 0.33, 0.22, 0.5, cream)
            m.block(0, 0.2, 0.18, 0.3, 0.15, 0.14, glass)
            for sx: Float in [-0.167, 0.167] { m.block(sx, 0.25, -0.12, 0.006, 0.11, 0.26, glass) }
            for sx: Float in [-0.19, 0.19] { m.block(sx, 0.37, -0.12, 0.09, 0.015, 0.3, body) }
            m.block(0, 0.42, -0.1, 0.35, 0.025, 0.52, body)
            // Giant cone on the roof.
            m.lathe(V3(0, 0.44, -0.1), [(0.02, 0), (0.085, 0.17)], 8, rgb(0xE0A860))
            m.ball(V3(0, 0.64, -0.1), 0.1, v == 0 ? Toy.mint : Toy.pink, ry: 0.085)
            m.ball(V3(0, 0.75, -0.1), 0.07, cream, ry: 0.06)
            m.ball(V3(0, 0.82, -0.1), 0.025, tailLamp, segs: 6)
            lights(m, front: 0.355, back: -0.355, y: 0.14)
        }
    }

    private static func mixer(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 2)
        let n = make("mixer-\(v)") { m in
            lorry(m, half: 0.5, cab: v == 0 ? Toy.orange : Toy.blue, axles: [-0.36, -0.22, 0.34])
            m.block(0, 0.12, -0.36, 0.2, 0.16, 0.08, ink)
            m.block(0, 0.12, 0.12, 0.2, 0.2, 0.06, ink)
        }
        let drum = make("mixerdrum-\(v)") { m in
            let c = v == 0 ? white : Toy.yellow
            m.lathe(V3(0, 0, -0.3), [(0.07, 0), (0.17, 0.2), (0.17, 0.38), (0.09, 0.54), (0, 0.54)], 10, c, axis: 2)
            for i in 0..<3 {
                let a = Float(i) * 2.0944
                m.beam(V3(cos(a) * 0.12, sin(a) * 0.12, -0.2), V3(cos(a + 1.2) * 0.175, sin(a + 1.2) * 0.175, 0.06), 0.03, tailLamp)
            }
        }
        return spin(n, drum, at: V3(0, 0.36, -0.12), axis: V3(0, 0, 1), period: 5)
    }

    private static func dumpTruck() -> SCNNode {
        make("dump") { m in
            let y = Toy.digger
            roadAxles(m, [-0.28, 0.28], r: 0.1)
            m.block(0, 0.09, 0, 0.26, 0.08, 0.9, ink)
            m.block(0, 0.12, 0.33, 0.34, 0.27, 0.25, y)
            m.block(0, 0.27, 0.33, 0.35, 0.09, 0.2, glass)
            m.block(0, 0.17, 0.4615, 0.2, 0.07, 0.012, ink)
            // Tipper: flared box full of earth, with a lip over the cab.
            m.extrude([V2(-0.2, -0.46), V2(0.2, -0.46), V2(0.2, 0.18), V2(-0.2, 0.18)], 0.17, 0.42, y, top: y * 0.8, bottomScale: 0.75)
            m.block(0, 0.41, 0.3, 0.36, 0.03, 0.27, y)
            for (x, z, r) in [(-0.06, -0.3, 0.14), (0.05, -0.08, 0.15), (0.02, -0.2, 0.13)] as [(Float, Float, Float)] {
                m.cone(V3(x, 0.42, z), r, 0.13, rgb(0x8A6242), segs: 7)
            }
        }
    }

    /// Tractor pulling a hay trailer.
    private static func tractor(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 2)
        return make("tractor-\(v)") { m in
            let c = v == 0 ? Toy.green : Toy.red
            for sx: Float in [-1, 1] {
                roadWheel(m, side: sx, x: 0.15, z: 0.16, r: 0.12)
                roadWheel(m, side: sx, x: 0.13, z: 0.43, r: 0.065)
                roadWheel(m, side: sx, x: 0.15, z: -0.32, r: 0.07)
            }
            m.block(0, 0.1, 0.36, 0.16, 0.14, 0.3, c)
            m.block(0, 0.1, 0.14, 0.2, 0.08, 0.2, c)
            for sx: Float in [-0.1, 0.1] { for z: Float in [0.05, 0.21] { m.block(sx, 0.18, z, 0.018, 0.24, 0.018, ink) } }
            m.block(0, 0.42, 0.13, 0.25, 0.025, 0.23, c)
            m.placed(V3(0, 0.14, 0.11)) { m.person(Toy.blue, Toy.blue, hat: rgb(0xEAD480)) }
            m.block(0.05, 0.24, 0.42, 0.02, 0.13, 0.02, ink)
            m.block(0, 0.09, -0.06, 0.03, 0.03, 0.18, ink)
            m.block(0, 0.12, -0.32, 0.34, 0.04, 0.4, woodLight)
            for (x, y, z) in [(-0.08, 0.16, -0.42), (0.08, 0.16, -0.42), (-0.08, 0.16, -0.22), (0.08, 0.16, -0.22), (0, 0.27, -0.32)] as [(Float, Float, Float)] {
                m.block(x, y, z, 0.15, 0.11, 0.18, rgb(0xDBB862))
            }
        }
    }

    private static func raceCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, Toy.bright.count)
        return make("race-\(v)") { m in
            let c = Toy.bright[v]
            roadAxles(m, [-0.22, 0.22], r: 0.075)
            m.extrude([V2(-0.12, -0.3), V2(0.12, -0.3), V2(0.12, 0.05), V2(0.05, 0.35), V2(-0.05, 0.35), V2(-0.12, 0.05)], 0.04, 0.16, c)
            m.block(0, 0.05, 0.33, 0.34, 0.025, 0.07, white)
            m.block(0, 0.25, -0.31, 0.34, 0.025, 0.09, white)
            for sx: Float in [-0.14, 0.14] { m.block(sx, 0.15, -0.31, 0.018, 0.1, 0.05, ink) }
            m.ball(V3(0, 0.2, -0.05), 0.055, v % 2 == 0 ? Toy.yellow : Toy.red)
            m.block(0, 0.16, -0.17, 0.09, 0.1, 0.16, c)
        }
    }

    // MARK: - Rail

    private static let bulletPaints: [(UInt32, UInt32)] = [(0xF7F4EC, 0x3F7FD6), (0xF7F4EC, 0xE0483C), (0x4FC0B0, 0xF6C83E), (0xF29BB6, 0xF7F4EC)]

    /// Streamlined high-speed train. `tail` gives the same car facing backwards.
    static func bulletLoco(_ variant: Int, tail: Bool) -> SCNNode {
        let v = wrap(variant, bulletPaints.count)
        return make("bullet-\(v)-\(tail)") { m in
            m.setXf(at: V3(0, 0, 0), yaw: tail ? .pi : 0)
            let body = rgb(bulletPaints[v].0), stripe = rgb(bulletPaints[v].1)
            let half = Layout.locoLength / 2
            bogies(m, [-0.5, 0.25], spread: 0.13, frame: ink, wheelCol: tyre)
            // Cross-sections from the coach end to the tip of the nose: z, half width, height.
            let ribs: [(z: Float, w: Float, h: Float)] = [(-half, 0.23, 0.6), (0.1, 0.23, 0.6), (0.35, 0.225, 0.54), (0.55, 0.19, 0.4), (0.7, 0.13, 0.28), (half, 0.05, 0.2)]
            func rib(_ r: (z: Float, w: Float, h: Float)) -> [V3] {
                let y0: Float = 0.1, s = r.h - y0
                return [V3(-r.w * 0.9, y0, r.z), V3(-r.w, y0 + s * 0.35, r.z), V3(-r.w, y0 + s * 0.72, r.z), V3(-r.w * 0.6, r.h, r.z),
                        V3(r.w * 0.6, r.h, r.z), V3(r.w, y0 + s * 0.72, r.z), V3(r.w, y0 + s * 0.35, r.z), V3(r.w * 0.9, y0, r.z)]
            }
            for i in 1..<ribs.count {
                let a = rib(ribs[i - 1]), b = rib(ribs[i])
                for k in 0..<7 {
                    let mid = (a[k] + a[k + 1]) / 2
                    // Windscreen on the slope, stripe along the lower side.
                    let c = k == 3 && i == 3 ? glass : (k == 0 || k == 6 ? stripe : body)
                    m.face([a[k], a[k + 1], b[k + 1], b[k]], c, out: V3(mid.x, mid.y - 0.3, 0))
                }
            }
            m.face(rib(ribs[0]), body, out: V3(0, 0, -1))
            m.face(rib(ribs[ribs.count - 1]), stripe, out: V3(0, 0, 1))
            m.block(0, 0.37, -0.36, 0.475, 0.1, 0.7, glass)
            for sx: Float in [-0.09, 0.09] { m.block(sx, 0.24, 0.72, 0.06, 0.04, 0.03, lamp) }
        }
    }

    static func bulletCoach(_ variant: Int) -> SCNNode {
        let v = wrap(variant, bulletPaints.count)
        return make("bulletcoach-\(v)") { m in
            let body = rgb(bulletPaints[v].0), stripe = rgb(bulletPaints[v].1)
            let l = Layout.carLength
            bogies(m, [-0.38, 0.38], spread: 0.12, frame: ink, wheelCol: tyre)
            m.block(0, 0.1, 0, 0.44, 0.17, l, stripe)
            m.block(0, 0.27, 0, 0.46, 0.23, l, body)
            m.gable(0, 0.5, 0, 0.46, 0.1, l, body, end: body)
            m.block(0, 0.35, 0, 0.475, 0.11, 1.05, glass)
            m.block(0, 0.12, -0.45, 0.47, 0.36, 0.14, stripe)
        }
    }

    /// Open wagon with animals looking out.
    static func animalCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 4)
        return make("f6-\(v)") { m in
            let paint = [Toy.blue, Toy.green, Toy.orange, Toy.purple][v]
            carBase(m, deck: ink, deckTop: rgb(0xE8C878))
            for sx: Float in [-0.215, 0.215] { m.block(sx, 0.22, 0, 0.03, 0.14, 1.15, paint) }
            for s: Float in [-1, 1] { m.block(0, 0.22, s * 0.56, 0.4, 0.14, 0.03, paint) }
            m.placed(V3(0, 0.22, 0)) {
                switch v {
                case 0:
                    m.placed(V3(0, 0, -0.28), scale: 0.9) { m.giraffe() }
                    m.placed(V3(0, 0, 0.26), scale: 0.75) { m.giraffe() }
                case 1: m.placed(V3(0, 0, -0.05), scale: 1.05) { m.elephant() }
                case 2:
                    m.placed(V3(0, 0, -0.28)) { m.lion() }
                    m.placed(V3(0, 0, 0.28)) { m.zebra() }
                default:
                    m.placed(V3(0, 0, -0.3)) { m.cow() }
                    m.placed(V3(0, 0, 0.3)) { m.cow(rgb(0xA8683A)) }
                }
            }
        }
    }

    static func carCarrier(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 3)
        return make("f7-\(v)") { m in
            carBase(m, deck: rgb(0x56708F))
            func car(_ y: Float, _ z: Float, _ c: V3) {
                for wz: Float in [-0.13, 0.13] { for sx: Float in [-0.12, 0.12] { wheel(m, sx, y + 0.045, z + wz, r: 0.045, w: 0.05, tyre, segs: 7) } }
                m.block(0, y + 0.03, z, 0.28, 0.09, 0.44, c)
                m.block(0, y + 0.12, z - 0.03, 0.25, 0.08, 0.24, glass, top: c)
            }
            for (i, z) in [Float(-0.28), 0.28].enumerated() {
                car(0.22, z, Toy.bright[(v * 3 + i) % 8])
                car(0.51, z, Toy.bright[(v * 3 + i + 4) % 8])
            }
            m.block(0, 0.48, 0, 0.44, 0.03, 1.15, rgb(0x56708F))
            for sx: Float in [-0.21, 0.21] { for z: Float in [-0.55, 0, 0.55] { m.block(sx, 0.22, z, 0.03, 0.27, 0.03, rgb(0x56708F)) } }
        }
    }

    static func dinosaurCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 3)
        return make("f8-\(v)") { m in
            carBase(m, deck: ink, deckTop: rgb(0x8EC060))
            m.placed(V3(0, 0.22, 0)) {
                switch v {
                case 0: m.placed(V3(0, 0, 0.12), scale: 0.62) { m.tyrannosaurus(rgb(0x5FAE58)) }
                case 1: m.placed(V3(0, 0, 0.06), scale: 0.72) { m.triceratops(rgb(0xE08A4C)) }
                default: m.placed(V3(0, 0, 0.08), scale: 0.72) { m.stegosaurus(rgb(0x6A9BD8), Toy.orange) }
                }
            }
            for sx: Float in [-0.21, 0.21] {
                for z: Float in [-0.55, -0.18, 0.18, 0.55] { m.block(sx, 0.22, z, 0.02, 0.16, 0.02, Toy.wood) }
                m.block(sx, 0.32, 0, 0.018, 0.02, 1.12, Toy.wood)
            }
        }
    }

    /// Flat car piled with presents.
    static func presentCar(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 3)
        return make("f9-\(v)") { m in
            carBase(m, deck: red, deckTop: woodLight)
            func present(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ c: V3, _ r: V3) {
                m.block(x, y, z, w, h, w, c)
                m.block(x, y, z, w + 0.012, h + 0.006, w * 0.18, r)
                m.block(x, y, z, w * 0.18, h + 0.006, w + 0.012, r)
                for s: Float in [-0.035, 0.035] { m.ball(V3(x + s, y + h + 0.025, z), 0.03, r, segs: 5) }
            }
            let c = (0..<5).map { Toy.bright[(v * 3 + $0 * 3) % 8] }
            present(0, 0.22, -0.38, 0.36, 0.3, c[0], Toy.white)
            present(0.03, 0.22, 0.0, 0.32, 0.22, c[1], Toy.yellow)
            present(-0.02, 0.22, 0.38, 0.36, 0.26, c[2], Toy.white)
            present(0.02, 0.44, 0.02, 0.2, 0.18, c[3], Toy.white)
            present(0, 0.48, 0.38, 0.2, 0.15, c[4], Toy.red)
        }
    }

    // MARK: - Water

    static func boat(_ kind: BoatKind, _ variant: Int) -> SCNNode {
        switch kind {
        case .sailboat: return sailboat(variant)
        case .tugboat: return tugboat(variant)
        case .cargoShip: return cargoShip(variant)
        case .smallBoat: return smallBoat(variant)
        case .pirateShip: return pirateShip()
        case .ducks: return ducks()
        case .whale: return whale(variant)
        case .submarine: return submarine(variant)
        case .ferry: return ferry()
        }
    }

    private static func pirateShip() -> SCNNode {
        make("pirate") { m in
            let hullC = rgb(0x8A5230), trim = rgb(0xE8B33A)
            let o = hullOutline(w: 0.26, stern: -0.7, shoulder: 0.25, bow: 0.75)
            hull(m, o, split: 0.06, top: 0.26, bottom: rgb(0x5A3420), side: hullC, deck: rgb(0xC9935A), taper: 0.7)
            m.extrude(o.map { $0 * 1.03 }, 0.2, 0.235, trim)
            m.block(0, 0.26, -0.55, 0.44, 0.2, 0.3, hullC, top: rgb(0xC9935A))
            m.block(0, 0.32, -0.705, 0.3, 0.08, 0.01, rgb(0xFFE38A))
            for sx: Float in [-1, 1] { for z: Float in [-0.25, 0, 0.22] { m.block(sx * 0.262, 0.12, z, 0.03, 0.06, 0.07, ink) } }
            m.beam(V3(0, 0.26, 0.68), V3(0, 0.42, 1.0), 0.035, woodDark)
            for (z, h) in [(-0.3, 0.95), (0.2, 1.15)] as [(Float, Float)] {
                m.block(0, 0.26, z, 0.04, h, 0.04, woodDark)
                // Square sails, bellied forwards.
                for (y0, y1, w) in [(0.45, 0.8, 0.34), (0.86, 1.08, 0.24)] as [(Float, Float, Float)] where 0.26 + h > y1 {
                    let ym = (y0 + y1) / 2
                    m.sheet([V3(-w, y0, z + 0.04), V3(w, y0, z + 0.04), V3(w, ym, z + 0.13), V3(-w, ym, z + 0.13)], white)
                    m.sheet([V3(-w, ym, z + 0.13), V3(w, ym, z + 0.13), V3(w, y1, z + 0.04), V3(-w, y1, z + 0.04)], tailLamp)
                    m.block(0, y1, z + 0.03, w * 2.1, 0.02, 0.02, woodDark)
                }
            }
            // Black flag with a friendly skull.
            m.sheet([V3(0, 1.41, 0.2), V3(0, 1.41, -0.06), V3(0, 1.26, -0.06), V3(0, 1.26, 0.2)], ink)
            m.ball(V3(0, 1.345, 0.07), 0.04, white, segs: 6)
            m.placed(V3(0.08, 0.46, -0.52)) { m.person(Toy.red, ink, hat: ink) }
        }
    }

    /// A mother duck with a row of ducklings.
    private static func ducks() -> SCNNode {
        make("ducks") { m in
            m.placed(V3(0, 0, 0.26), scale: 2.1) { m.duck(white) }
            for (i, x) in [Float(0.04), -0.05, 0.03, -0.02].enumerated() {
                m.placed(V3(x, 0, 0.02 - Float(i) * 0.13), scale: 0.95) { m.duck() }
            }
        }
    }

    private static func whale(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 2)
        return make("whale-\(v)") { m in
            let c = v == 0 ? rgb(0x4F86C6) : rgb(0x5C6B86), belly = rgb(0xDCE8F0)
            // Body along z, mostly above water so that it reads from high up.
            m.lathe(V3(0, 0.06, -0.55), [(0, 0), (0.09, 0.08), (0.2, 0.4), (0.27, 0.8), (0.24, 1.1), (0.12, 1.25), (0, 1.28)], 10, c, axis: 2)
            m.lathe(V3(0, 0.02, -0.3), [(0, 0), (0.2, 0.3), (0.255, 0.6), (0.23, 0.86), (0.1, 1.02), (0, 1.04)], 10, belly, axis: 2)
            // Raised tail with flukes.
            m.beam(V3(0, 0.08, -0.5), V3(0, 0.3, -0.72), 0.1, c)
            for sx: Float in [-1, 1] {
                m.sheet([V3(0, 0.28, -0.66), V3(sx * 0.27, 0.38, -0.8), V3(sx * 0.2, 0.4, -0.88), V3(0, 0.33, -0.78)], c)
                m.sheet([V3(sx * 0.2, 0.02, 0.32), V3(sx * 0.46, 0.0, 0.12), V3(sx * 0.42, 0.01, 0.02), V3(sx * 0.2, 0.02, 0.14)], c)
                m.block(sx * 0.2, 0.14, 0.52, 0.05, 0.05, 0.05, white)
                m.block(sx * 0.215, 0.15, 0.535, 0.035, 0.03, 0.03, ink)
            }
        }
    }

    private static func submarine(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 2)
        return make("sub-\(v)") { m in
            let c = v == 0 ? Toy.yellow : Toy.orange, trim = v == 0 ? Toy.red : Toy.blue
            m.lathe(V3(0, 0.08, -0.55), [(0, 0), (0.1, 0.06), (0.19, 0.25), (0.2, 0.75), (0.15, 1.0), (0, 1.1)], 12, c, axis: 2)
            m.lathe(V3(0, 0.08, -0.05), [(0.205, 0), (0.205, 0.05)], 12, trim, axis: 2)
            m.drum(V3(0, 0.2, 0.05), 0.12, 0.22, c, r1: 0.11, segs: 10)
            m.drum(V3(0, 0.42, 0.05), 0.125, 0.03, trim, segs: 10)
            m.beam(V3(0, 0.44, 0.03), V3(0, 0.66, 0.03), 0.03, steel)
            m.beam(V3(0, 0.65, 0.02), V3(0, 0.65, 0.13), 0.04, steel)
            for sx: Float in [-1, 1] {
                for z: Float in [-0.22, 0.12, 0.3] { m.ball(V3(sx * 0.17, 0.13, z), 0.05, glass, segs: 7) }
            }
            m.block(0, 0.08, -0.5, 0.03, 0.24, 0.12, trim)
            m.block(0, 0.09, -0.5, 0.34, 0.03, 0.12, trim)
        }
    }

    private static func ferry() -> SCNNode {
        make("ferry") { m in
            let o = hullOutline(w: 0.34, stern: -0.95, shoulder: 0.55, bow: 1.0)
            hull(m, o, split: 0.07, top: 0.24, bottom: tailLamp, side: white, deck: rgb(0x8E98A4), taper: 0.8)
            m.block(0, 0.24, -0.15, 0.56, 0.16, 1.2, white)
            m.block(0, 0.28, -0.15, 0.57, 0.07, 1.12, glass)
            m.block(0, 0.4, -0.2, 0.46, 0.14, 0.8, white)
            m.block(0, 0.44, -0.2, 0.47, 0.06, 0.72, glass)
            m.block(0, 0.54, 0.02, 0.32, 0.11, 0.24, white)
            m.block(0, 0.57, 0.03, 0.33, 0.06, 0.24, glass)
            m.drum(V3(0, 0.54, -0.3), 0.08, 0.22, Toy.blue, segs: 10)
            m.lathe(V3(0, 0.66, -0.3), [(0.082, 0), (0.082, 0.05)], 10, Toy.yellow)
            // Cars waiting on the foredeck, lifeboats along the sides.
            for (i, x) in [Float(-0.14), 0.14].enumerated() {
                m.block(x, 0.25, 0.62, 0.15, 0.08, 0.26, Toy.bright[i * 3 + 1])
                m.block(x, 0.33, 0.6, 0.13, 0.05, 0.13, glass)
            }
            for sx: Float in [-0.27, 0.27] { for z: Float in [-0.45, 0.0] { m.block(sx, 0.41, z, 0.07, 0.05, 0.2, Toy.orange) } }
        }
    }

    // MARK: - Air

    static func flyer(_ kind: FlyerKind, _ variant: Int) -> SCNNode {
        switch kind {
        case .biplane: return biplane(variant)
        case .balloon: return balloon(variant)
        case .helicopter: return helicopter(variant)
        case .airship: return airship(variant)
        }
    }

    private static func biplane(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 4)
        let n = make("plane-\(v)") { m in
            let c = [Toy.red, Toy.yellow, Toy.blue, Toy.orange][v], wing = [Toy.yellow, Toy.red, white, white][v]
            m.lathe(V3(0, 0, -0.62), [(0, 0), (0.05, 0.02), (0.12, 0.6), (0.13, 1.0), (0.09, 1.12), (0, 1.12)], 9, c, axis: 2)
            for y: Float in [-0.1, 0.24] { m.box(V3(0, y, 0.18), V3(1.5, 0.035, 0.28), wing) }
            for x: Float in [-0.55, 0.55] { for z: Float in [0.08, 0.28] { m.beam(V3(x, -0.1, z), V3(x, 0.24, z), 0.025, woodDark) } }
            for x: Float in [-0.09, 0.09] { m.beam(V3(x, 0.08, 0.18), V3(x, 0.24, 0.18), 0.025, woodDark) }
            m.box(V3(0, 0.03, -0.54), V3(0.52, 0.03, 0.17), wing)
            m.box(V3(0, 0.13, -0.56), V3(0.03, 0.22, 0.16), wing)
            m.ball(V3(0, 0.17, -0.08), 0.065, Toy.skin[0], segs: 7)
            m.block(0, 0.18, -0.03, 0.12, 0.03, 0.03, ink)
            for x: Float in [-0.15, 0.15] {
                wheel(m, x, -0.24, 0.24, r: 0.06, w: 0.04, tyre, segs: 8)
                m.beam(V3(x, -0.24, 0.24), V3(x * 0.5, -0.08, 0.24), 0.025, ink)
            }
            // Trailing banner in rainbow colours.
            m.beam(V3(0, 0, -0.6), V3(0, 0, -0.95), 0.012, ink)
            for (i, k) in [Toy.red, Toy.orange, Toy.yellow, Toy.green, Toy.blue, Toy.purple].enumerated() {
                let z0 = -0.95 - Float(i) * 0.2, wave: Float = i % 2 == 0 ? 0.04 : -0.04
                m.sheet([V3(-wave, -0.13, z0), V3(-wave, 0.13, z0), V3(wave, 0.13, z0 - 0.2), V3(wave, -0.13, z0 - 0.2)], k)
            }
        }
        let prop = make("prop") { m in
            m.box(V3(0, 0, 0), V3(0.56, 0.05, 0.02), woodDark)
            m.ball(V3(0, 0, 0.02), 0.045, ink, segs: 6)
        }
        return spin(n, prop, at: V3(0, 0, 0.53), axis: V3(0, 0, 1), period: 0.35)
    }

    /// Hot-air balloon with rainbow gores; the origin is halfway up.
    private static func balloon(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 4)
        return make("balloon-\(v)") { m in
            let palettes: [[V3]] = [[Toy.red, Toy.yellow], [Toy.blue, white], [Toy.red, Toy.orange, Toy.yellow, Toy.green, Toy.blue, Toy.purple], [Toy.pink, white, Toy.mint]]
            let cs = palettes[v]
            let prof: [(Float, Float)] = [(0.13, -0.42), (0.4, -0.12), (0.66, 0.28), (0.74, 0.62), (0.62, 0.96), (0.34, 1.2), (0, 1.29)]
            let segs = 12
            for i in 0..<segs {
                let a0 = Float(i) / Float(segs) * 2 * .pi, a1 = Float(i + 1) / Float(segs) * 2 * .pi
                for k in 1..<prof.count {
                    let (r0, y0) = prof[k - 1], (r1, y1) = prof[k]
                    let q = [V3(r0 * cos(a0), y0, r0 * sin(a0)), V3(r0 * cos(a1), y0, r0 * sin(a1)), V3(r1 * cos(a1), y1, r1 * sin(a1)), V3(r1 * cos(a0), y1, r1 * sin(a0))]
                    let mid = (a0 + a1) / 2
                    m.face(r1 > 0 ? q : [q[0], q[1], q[2]], cs[i % cs.count], out: V3(cos(mid), y0 > 0.6 ? 1 : -0.2, sin(mid)))
                }
            }
            for sx: Float in [-0.1, 0.1] { for z: Float in [-0.1, 0.1] { m.beam(V3(sx, -0.42, z), V3(sx, -0.72, z), 0.012, ink) } }
            m.box(V3(0, -0.8, 0), V3(0.26, 0.18, 0.26), woodLight, top: woodDark)
            m.box(V3(0, -0.72, 0), V3(0.29, 0.03, 0.29), woodDark)
            m.placed(V3(-0.05, -0.86, 0)) { m.person(Toy.red, Toy.blue) }
            m.placed(V3(0.06, -0.86, 0.02), scale: 0.85) { m.person(Toy.yellow, Toy.green, skin: Toy.skin[1]) }
        }
    }

    private static func helicopter(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 3)
        let n = make("heli-\(v)") { m in
            let c = [Toy.red, Toy.yellow, Toy.blue][v]
            m.lathe(V3(0, 0, -0.32), [(0, 0), (0.14, 0.08), (0.2, 0.3), (0.19, 0.5), (0.1, 0.66), (0, 0.7)], 10, c, axis: 2)
            m.lathe(V3(0, 0.03, 0.02), [(0.195, 0), (0.18, 0.2), (0.09, 0.34), (0, 0.38)], 10, glass, axis: 2)
            m.beam(V3(0, 0.06, -0.24), V3(0, 0.12, -0.85), 0.08, c)
            m.box(V3(0, 0.2, -0.85), V3(0.03, 0.24, 0.13), white)
            m.box(V3(0, 0.1, -0.76), V3(0.3, 0.025, 0.1), white)
            m.box(V3(0, 0.0, -0.06), V3(0.41, 0.05, 0.3), white)
            m.block(0, 0.18, 0, 0.14, 0.06, 0.24, c * 0.85)
            m.block(0, 0.24, 0, 0.035, 0.08, 0.035, ink)
            for sx: Float in [-0.17, 0.17] {
                m.beam(V3(sx, -0.28, -0.3), V3(sx, -0.28, 0.32), 0.03, ink)
                for z: Float in [-0.14, 0.14] { m.beam(V3(sx, -0.28, z), V3(sx * 0.6, -0.13, z), 0.022, ink) }
            }
        }
        let rotor = make("rotor") { m in
            m.box(V3(0, 0, 0), V3(1.5, 0.015, 0.07), ink)
            m.box(V3(0, 0, 0), V3(0.07, 0.015, 1.5), ink)
        }
        return spin(n, rotor, at: V3(0, 0.33, 0), axis: V3(0, 1, 0), period: 0.7)
    }

    private static func airship(_ variant: Int) -> SCNNode {
        let v = wrap(variant, 3)
        return make("airship-\(v)") { m in
            let c = [Toy.mint, Toy.pink, white][v], band = [Toy.orange, Toy.yellow, Toy.red][v]
            m.lathe(V3(0, 0, -1.25), [(0, 0), (0.2, 0.1), (0.42, 0.6), (0.5, 1.2), (0.46, 1.8), (0.28, 2.3), (0, 2.5)], 12, c, axis: 2)
            m.lathe(V3(0, 0, -0.2), [(0.497, 0), (0.508, 0.12), (0.508, 0.26), (0.5, 0.38)], 12, band, axis: 2)
            for (x, y) in [(0, 0.34), (0, -0.34), (0.34, 0), (-0.34, 0)] as [(Float, Float)] {
                m.box(V3(x, y, -1.0), V3(x == 0 ? 0.03 : 0.36, x == 0 ? 0.36 : 0.03, 0.34), band)
            }
            m.box(V3(0, -0.56, 0.1), V3(0.2, 0.16, 0.6), white)
            m.box(V3(0, -0.54, 0.1), V3(0.21, 0.07, 0.54), glass)
        }
    }
}
