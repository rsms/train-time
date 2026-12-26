import SceneKit
import simd

/// Aircraft: a few planes, helicopters, airships and hot-air balloons that drift across the
/// view. They only ever appear and disappear out of sight, except when the app has just started.
final class Sky {
    final class Flyer: Vehicle {
        let node: SCNNode
        let kind: FlyerKind
        var pos: V2
        /// Direction of travel as an angle from +x towards +z.
        var course: Float
        let speed: Float
        let altitude: Float
        let phase: Float
        var age: Float = 0
        var gone = false
        var position: V3 { V3(pos.x, altitude, pos.y) }
        var heading: V2 { V2(cos(course), sin(course)) }
        var size: Float { kind.size }
        init(node: SCNNode, kind: FlyerKind, pos: V2, course: Float, speed: Float, altitude: Float, phase: Float) {
            self.node = node; self.kind = kind; self.pos = pos; self.course = course
            self.speed = speed; self.altitude = altitude; self.phase = phase
        }
    }

    private static let count = 4
    /// Appear this far outside the view: high things show up on screen before the ground below them.
    private static let spawnMargin: Float = 16
    private static let despawnMargin: Float = 40

    private let root: SCNNode
    private var rng = RNG(hash2(3, 5, World.seed &+ 777))
    private(set) var flyers: [Flyer] = []
    private var spawnTimer: Float = 0
    private var started = false

    init(root: SCNNode) { self.root = root }

    func update(_ dt: Float, focus: V2, viewRadius vr: Float) {
        for i in flyers.indices.reversed() where !(simd_distance(flyers[i].pos, focus) < vr + Sky.despawnMargin) {
            flyers[i].gone = true
            flyers[i].node.removeFromParentNode()
            flyers.remove(at: i)
        }
        if !started {
            started = true
            for i in 0..<Sky.count { spawn(focus, distance: vr * (0.2 + 0.25 * Float(i))) }
        }
        spawnTimer -= dt
        if spawnTimer <= 0 {
            spawnTimer = 3
            if flyers.count < Sky.count { spawn(focus, distance: vr + Sky.spawnMargin) }
        }
        for f in flyers { step(f, dt) }
    }

    private func spawn(_ focus: V2, distance: Float) {
        // Keep the mix varied: prefer a kind that is not flying already.
        let missing = FlyerKind.allCases.filter { k in !flyers.contains { $0.kind == k } }
        let kind = rng.pick(missing.isEmpty ? FlyerKind.allCases : missing)
        let a = rng.range(-.pi, .pi)
        // Head for somewhere near the middle of the view.
        let f = Flyer(node: Vehicles.flyer(kind, rng.int(60)), kind: kind, pos: focus + V2(cos(a), sin(a)) * distance,
                      course: a + .pi + rng.range(-0.5, 0.5), speed: kind.speed * rng.range(0.85, 1.15),
                      altitude: kind.altitude + rng.range(-0.5, 0.5), phase: rng.range(0, 6))
        root.addChildNode(f.node)
        flyers.append(f)
        step(f, 0)
    }

    private func step(_ f: Flyer, _ dt: Float) {
        f.age += dt
        // Balloons only drift; everything else sweeps through gentle bends.
        let turn = (f.kind == .balloon ? 0.04 : 0.13) * sin(f.age * 0.17 + f.phase)
        f.course = wrapAngle(f.course + turn * dt)
        f.pos += f.heading * (f.speed * dt)
        let d = f.heading
        f.node.simdPosition = f.position + V3(0, 0.12 * sin(f.age * 0.9 + f.phase), 0)
        f.node.simdEulerAngles = V3(0, atan2(d.x, d.y), turn * 2.2)
    }
}
