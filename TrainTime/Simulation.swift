import SceneKit
import simd

/// Moves every vehicle in the world: trains that roam the one-way railway network under
/// block signalling, cars that roam the road lattice (stopping at level crossings), boats
/// that wander the open water, and (in `sky`) aircraft.
///
/// All methods are called from SceneKit's render thread, so nothing here is locked.
/// Robustness matters more than realism: this runs unattended for hours, so every spawned
/// node is eventually removed, nothing can get stuck forever, and no NaN reaches a node.
final class Simulation {
    private enum K {
        static let maxCars = 80
        static let maxBoats = 40
        static let maxTrains = 26
        static let maxPuffs = 400
        static let despawnMargin: Float = 70
        static let trainDespawnMargin: Float = 90
        /// Cars stop this far before an intersection and rejoin this far into the next edge.
        static let stopDist: Float = 1.0
        /// Waiting this long for an intersection lets a car go regardless.
        static let lockWaitMax: Float = 8
        /// Standing still this long (for any reason) makes a car ignore other cars for a moment.
        static let stuckMax: Float = 12
        static let ghostTime: Float = 3
        static let turnSpeed: Float = 1.5
        static let accel: Float = 1.0
        static let brake: Float = 3.5
        // Trains
        static let trainAccel: Float = 1.0
        static let trainBrake: Float = 2.2
        /// Trains stop this far before the start of a block they could not get.
        static let signalGap: Float = 0.5
        static let repickAfter: Float = 15
        static let removeAfter: Float = 40
        // Level crossings
        static let crossingNear: Float = 1.7
        static let crossingWarn: Float = 9
        static let gateOpen: Float = 80 * .pi / 180
        static let gateTime: Float = 0.6
        // Boats
        static let boatProbeInterval: Float = 0.2
        // Steam
        static let puffLife: Float = 1.5
        static let puffInterval: Float = 0.3
    }

    struct RegionKey: Hashable { let x: Int; let z: Int }
    struct Corner: Hashable { let i: Int; let j: Int }

    /// A signalling block: a whole link, or a whole junction.
    enum Block: Hashable {
        case link(RailLink)
        case node(Int, Int)
    }

    // MARK: Vehicle state (internal so tests can inspect it)

    final class RailVehicle: Vehicle {
        let node: SCNNode
        /// Distance of this vehicle's centre behind the loco's centre, along the route.
        let offset: Float
        let length: Float
        let steam: Bool
        var puffTimer: Float
        var pos = V3(0, 0, 0)
        var yaw: Float = 0
        var dir = V2(1, 0)
        var gone = false
        var position: V3 { pos }
        var heading: V2 { dir }
        var size: Float { length / 2 }
        init(node: SCNNode, offset: Float, length: Float, steam: Bool, puffTimer: Float) {
            self.node = node; self.offset = offset; self.length = length
            self.steam = steam; self.puffTimer = puffTimer
        }
    }

    /// One stretch of a train's route: a link, or the track through a junction.
    struct Piece {
        let path: Path
        let block: Block
        /// Route odometer value where this piece begins.
        var start: Float
        let link: RailLink?
        let crossing: Crossing?
        let station: Bool
        var served = false
        var end: Float { start + path.length }
    }

    final class Train {
        var pieces: [Piece]
        /// Route distance of the loco's centre.
        var odo: Float
        var speed: Float = 0
        let cruise: Float
        let vehicles: [RailVehicle]
        /// Loco centre to front buffer, and loco centre to the rear buffer of the last vehicle.
        let frontAhead: Float
        let rearBehind: Float
        let passenger: Bool
        var exit: Arm?
        var wait: Float = 0
        var dwell: Float = 0
        /// Where the front must stop because the block ahead is not ours (route distance).
        var signalStop: Float = .greatestFiniteMagnitude
        /// Once a train decides to wait short of a level crossing, it sticks to that decision
        /// until it gets the blocks ahead (route distance of the front's stop point).
        var holdBefore: Float? = nil
        var holdPieces = 0
        var headPos = V2(0, 0)
        var travelled: Float = 0
        var remove = false
        var length: Float { frontAhead + rearBehind }
        init(pieces: [Piece], odo: Float, cruise: Float, vehicles: [RailVehicle],
             frontAhead: Float, rearBehind: Float, passenger: Bool) {
            self.pieces = pieces; self.odo = odo; self.cruise = cruise; self.vehicles = vehicles
            self.frontAhead = frontAhead; self.rearBehind = rearBehind; self.passenger = passenger
        }
    }

    final class Car: Vehicle {
        let node: SCNNode
        let halfLen: Float
        let cruise: Float
        var speed: Float = 0
        // On an edge: `u` is the distance travelled along it in the travel direction.
        var edge: EdgeKey
        var path: Path
        var fwd: Bool
        var u: Float
        // The planned (or current) turn through the next intersection.
        var planned = false
        var turning = false
        var corner = Corner(i: 0, j: 0)
        var nextEdge: EdgeKey
        var nextPath: Path
        var nextFwd = true
        var b0 = V2(0, 0), b1 = V2(0, 0), b2 = V2(0, 0)
        var exitDir = V2(1, 0)
        var bt: Float = 0
        var blen: Float = 1
        var holdsLock = false
        // Level crossing on the current edge.
        var crossHold = false
        var crossWait: Float = 0
        /// Waiting for a closed level crossing, or queued behind a car that is. Such waits
        /// don't count towards the "stuck" failsafe (which would make the car drive through others).
        var legitWait = false
        var legitNext = false
        // Failsafes.
        var wait: Float = 0
        var stuck: Float = 0
        var ghost: Float = 0
        var bad = false
        // Derived each frame.
        var pos = V2(0, 0)
        var heading = V2(1, 0)
        var travelled: Float = 0
        var gone = false
        var position: V3 { V3(pos.x, Layout.roadY, pos.y) }
        var size: Float { halfLen }

        init(node: SCNNode, halfLen: Float, cruise: Float, edge: EdgeKey, path: Path, fwd: Bool, u: Float) {
            self.node = node; self.halfLen = halfLen; self.cruise = cruise
            self.edge = edge; self.path = path; self.fwd = fwd; self.u = u
            self.nextEdge = edge; self.nextPath = path
        }
    }

    final class Boat: Vehicle {
        let node: SCNNode
        let kind: BoatKind
        var pos: V2
        /// Direction of travel as an angle from +x towards +z.
        var course: Float
        let speed: Float
        let probe: Float
        var turnDir: Float = 0
        /// Open water ahead, ahead on the left and ahead on the right, as last probed.
        var free = (ahead: true, left: true, right: true)
        var probeTimer: Float = 0
        var puffTimer: Float
        let phase: (Double, Double, Double, Double, Double)
        var travelled: Float = 0
        var gone = false
        var position: V3 { V3(pos.x, World.waterY, pos.y) }
        var heading: V2 { V2(cos(course), sin(course)) }
        var size: Float { kind.length / 2 }
        init(node: SCNNode, kind: BoatKind, pos: V2, course: Float, speed: Float, puffTimer: Float,
             phase: (Double, Double, Double, Double, Double)) {
            self.node = node; self.kind = kind; self.pos = pos; self.course = course; self.speed = speed
            self.probe = kind.length > 1.8 ? 3.2 : 2.5; self.puffTimer = puffTimer; self.phase = phase
        }
    }

    final class Gate {
        let holder: SCNNode
        let arm: SCNNode
        let lamp: SCNNode
        let road: EdgeKey
        var angle: Float = K.gateOpen
        init(holder: SCNNode, arm: SCNNode, lamp: SCNNode, road: EdgeKey) {
            self.holder = holder; self.arm = arm; self.lamp = lamp; self.road = road
        }
    }

    private final class Puff {
        let node: SCNNode
        let origin: V3
        let drift: V2
        let size: Float
        var age: Float = 0
        init(node: SCNNode, origin: V3, drift: V2, size: Float) {
            self.node = node; self.origin = origin; self.drift = drift; self.size = size
        }
    }

    private enum RailKind {
        case steam(Int), diesel(Int), bullet(Int, tail: Bool), coach(Int), bulletCoach(Int), freight(Int, Int), caboose
        var isSteam: Bool { if case .steam = self { return true }; return false }
        var length: Float {
            switch self {
            case .steam, .diesel, .bullet: return Layout.locoLength
            default: return Layout.carLength
            }
        }
    }

    // MARK: State

    private let root: SCNNode
    private let puffGeometry: SCNGeometry
    private let gatePostGeometry: SCNGeometry
    private let gateArmGeometry: SCNGeometry
    private let gateLampGeometry: SCNGeometry
    private var rng = RNG(hash2(7, 11, World.seed &+ 999))
    private var time: Double = 0

    private(set) var trains: [Train] = []
    private(set) var blocks: [Block: ObjectIdentifier] = [:]
    /// Trains waiting for a junction whose exit link is free (last frame / this frame).
    private var junctionRequests: [Block: (id: ObjectIdentifier, wait: Float)] = [:]
    private var junctionNextRequests: [Block: (id: ObjectIdentifier, wait: Float)] = [:]
    private(set) var cars: [Car] = []
    private(set) var boats: [Boat] = []
    let sky: Sky
    private(set) var gates: [RegionKey: [Gate]] = [:]
    private var puffs: [Puff] = []
    private var locks: [Corner: ObjectIdentifier] = [:]
    private var paths: [EdgeKey: Path] = [:]
    private var linkPaths: [RailLink: Path] = [:]
    private var linkCrossings: [RailLink: Crossing?] = [:]
    private var edgeCrossings: [EdgeKey: Crossing?] = [:]
    /// Road edges of level crossings that are closed this frame.
    private(set) var closedCrossings = Set<EdgeKey>()
    /// Loaded regions, with their road edges and boat spawn points for topping traffic back up.
    private var loaded = Set<RegionKey>()
    private var regionEdges: [RegionKey: [EdgeKey]] = [:]
    private var regionSpawns: [RegionKey: [V2]] = [:]
    private var regionRides: [RegionKey: [ModelRide]] = [:]
    private var respawnTimer: Float = 1
    /// Tests only: keep every train's nodes up to date even when far from the camera.
    var placeAll = false
    private var housekeepingTimer: Float = 10

    // Statistics (for tests).
    private(set) var stationStops = 0
    private(set) var junctionStraight = 0
    private(set) var junctionTurn = 0
    private(set) var trainRepicks = 0
    private(set) var trainRemovals = 0
    private(set) var trainCrossingConflicts = 0
    private(set) var maxCrossingWait: Float = 0
    var puffCount: Int { puffs.count }
    var lockCount: Int { locks.count }
    var blockCount: Int { blocks.count }
    var pathCacheCount: Int { paths.count + linkPaths.count }
    var gateCount: Int { gates.values.reduce(0) { $0 + $1.count } }

    init(root: SCNNode) {
        self.root = root
        sky = Sky(root: root)
        let sphere = SCNSphere(radius: 0.14)
        sphere.segmentCount = 8
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = CGColor(gray: 1, alpha: 1)
        m.writesToDepthBuffer = false
        sphere.materials = [m]
        puffGeometry = sphere

        // Level crossing gate, local space: post at the origin, +x points across the lane
        // towards the road centre, +z is the direction approaching cars travel.
        let post = MeshBuilder()
        post.block(0, 0, 0, 0.16, 0.05, 0.16, rgb(0x5A5A62))
        post.block(0, 0.05, 0, 0.07, 0.5, 0.07, rgb(0xE8E6E0))
        post.block(0, 0.42, -0.06, 0.12, 0.11, 0.05, rgb(0x2E2E36))     // lamp housing, facing cars
        gatePostGeometry = post.geometry()

        let arm = MeshBuilder()
        for i in 0..<5 {
            let x0 = 0.05 + Float(i) * 0.2
            arm.box(V3(x0 + 0.1, 0, 0), V3(0.2, 0.055, 0.045), i % 2 == 0 ? rgb(0xD9372B) : rgb(0xF6F4EE))
        }
        arm.box(V3(-0.1, 0, 0), V3(0.14, 0.09, 0.07), rgb(0x34343C))      // counterweight
        gateArmGeometry = arm.geometry()

        let lamp = MeshBuilder()
        lamp.box(V3(0, 0, 0), V3(0.07, 0.07, 0.02), rgb(0xFF3020))
        let lg = lamp.geometry()
        let lm = SCNMaterial()
        lm.lightingModel = .constant
        lm.diffuse.contents = CGColor(gray: 1, alpha: 1)
        lg.materials = [lm]
        gateLampGeometry = lg
    }

    // MARK: Regions

    func addRegion(_ data: RegionData) {
        let key = RegionKey(x: data.rx, z: data.rz)
        removeGates(key)
        loaded.insert(key)
        regionEdges[key] = data.roadEdges
        regionSpawns[key] = data.boatSpawns
        regionRides[key] = data.rides
        for x in data.crossings { makeGates(key, x) }

        var tg = RNG(hash2(data.rx, data.rz, World.seed &+ 401))
        if tg.chance(0.75) {
            _ = trySpawnTrain(RailLink(vertical: false, k: data.rx, m: data.rz), &tg, focus: nil, minDist: 0)
        }
        let north = RailLink(vertical: true, k: data.rx, m: data.rz)
        if tg.chance(0.25) && World.hasLink(north) {
            _ = trySpawnTrain(north, &tg, focus: nil, minDist: 0)
        }

        var g = RNG(hash2(data.rx, data.rz, World.seed &+ 302))
        for e in data.roadEdges where edgeExists(e) {
            let n = 2 + g.int(2)
            for _ in 0..<n {
                if cars.count >= K.maxCars { break }
                for _ in 0..<4 where trySpawnCar(e, &g, focus: nil, minDist: 0, maxDist: 0) { break }
            }
        }

        var b = RNG(hash2(data.rx, data.rz, World.seed &+ 303))
        for p in data.boatSpawns {
            if boats.count >= K.maxBoats { break }
            _ = trySpawnBoat(p, &b)
        }
    }

    func removeRegion(rx: Int, rz: Int) {
        let key = RegionKey(x: rx, z: rz)
        removeGates(key)
        loaded.remove(key)
        regionEdges[key] = nil
        regionSpawns[key] = nil
        regionRides.removeValue(forKey: key)?.forEach { $0.gone = true }
    }

    // MARK: Frame

    func update(dt dtIn: Float, focus: V2, viewRadius vrIn: Float) {
        guard dtIn.isFinite else { return }
        let dt = min(max(dtIn, 0), 0.05)
        let vr = vrIn.isFinite ? max(vrIn, 1) : 60
        let focusOK = focus.x.isFinite && focus.y.isFinite
        time += Double(dt)

        updateTrains(dt, focus, vr, focusOK)
        updateCrossings()
        updateCars(dt)
        updateBoats(dt, focus, vr)
        updateGates(dt)
        updatePuffs(dt)
        if focusOK { sky.update(dt, focus: focus, viewRadius: vr) }

        if focusOK { cull(focus, vr) }
        respawnTimer -= dt
        if respawnTimer <= 0 {
            respawnTimer = 1
            if focusOK { topUp(focus, vr) }
        }
        housekeepingTimer -= dt
        if housekeepingTimer <= 0 {
            housekeepingTimer = 10
            housekeeping()
        }
    }

    // MARK: Picking

    /// The vehicle nearest to a tap, or nil. `at` and `slop` (how far a small finger may miss)
    /// are in units of half the screen height; see `CameraPose.project`. Vehicles on the ground
    /// further than `reach` from the camera's focus are too far off to be seen or are not being
    /// drawn. Higher ones can be seen from further away.
    func vehicle(at tap: V2, slop: Float, reach: Float, seenFrom pose: CameraPose) -> Vehicle? {
        var best: Vehicle?
        var bestMiss = slop
        func consider(_ v: Vehicle, atLeast: Float = 0) {
            let p = v.position
            // High things appear further up the screen than the ground below them, by 1.41 times
            // their height in the overview.
            guard simd_distance(V2(p.x, p.z), V2(pose.focus.x, pose.focus.z)) < max(reach + 1.5 * max(p.y, 0), atLeast),
                  let s = pose.project(p + V3(0, 0.3, 0)) else { return }
            let miss = simd_distance(s.at, tap) - v.size * s.scale
            if miss < bestMiss { bestMiss = miss; best = v }
        }
        for t in trains {
            for v in t.vehicles where !World.railCovered(v.pos.x, v.pos.z) { consider(v) }
        }
        for c in cars { consider(c) }
        for b in boats { consider(b) }
        for f in sky.flyers { consider(f, atLeast: ChaseCamera.flyerReach) }
        for rides in regionRides.values { for r in rides { consider(r) } }
        return best
    }

    // MARK: - Railway lookups

    private func linkPath(_ l: RailLink) -> Path {
        if let p = linkPaths[l] { return p }
        let p = World.linkPath(l)
        linkPaths[l] = p
        return p
    }

    private func crossingOf(_ l: RailLink) -> Crossing? {
        if let c = linkCrossings[l] { return c }
        let c = World.crossing(of: l)
        linkCrossings[l] = c
        return c
    }

    private func crossingOn(_ e: EdgeKey) -> Crossing? {
        if let c = edgeCrossings[e] { return c }
        let c = World.crossing(on: e)
        edgeCrossings[e] = c
        return c
    }

    @inline(__always) private func isFree(_ b: Block, _ id: ObjectIdentifier?) -> Bool {
        guard let h = blocks[b] else { return true }
        return h == id
    }

    private func release(_ b: Block, _ id: ObjectIdentifier) {
        if blocks[b] == id { blocks[b] = nil }
    }

    // MARK: - Trains

    private func composeTrain(_ g: inout RNG) -> (spec: [RailKind], passenger: Bool) {
        var out: [RailKind] = []
        if g.chance(0.16) {
            let paint = g.int(60)
            out.append(.bullet(paint, tail: false))
            for _ in 0..<(3 + g.int(3)) { out.append(.bulletCoach(paint)) }
            out.append(.bullet(paint, tail: true))
            return (out, true)
        }
        if g.chance(0.52) {
            out.append(g.chance(0.75) ? .diesel(g.int(60)) : .steam(g.int(60)))
            let n = 6 + g.int(6)
            var cars: [RailKind] = []
            while cars.count < n {
                let kind = g.int(Vehicles.freightKinds), variant = g.int(60)
                let run = g.chance(0.35) ? 2 + g.int(2) : 1
                for _ in 0..<run where cars.count < n { cars.append(.freight(kind, variant)) }
            }
            out += cars
            out.append(.caboose)
            return (out, false)
        }
        out.append(g.chance(0.75) ? .steam(g.int(60)) : .diesel(g.int(60)))
        let variant = g.int(60)
        for _ in 0..<(3 + g.int(3)) { out.append(.coach(variant)) }
        return (out, true)
    }

    private func trainLength(_ spec: [RailKind]) -> Float {
        spec.reduce(0) { $0 + $1.length } + Layout.coupling * Float(max(spec.count - 1, 0))
    }

    private func railNode(_ kind: RailKind) -> SCNNode {
        switch kind {
        case .steam(let v): return Vehicles.steamLoco(v)
        case .diesel(let v): return Vehicles.dieselLoco(v)
        case .bullet(let v, let tail): return Vehicles.bulletLoco(v, tail: tail)
        case .coach(let v): return Vehicles.coach(v)
        case .bulletCoach(let v): return Vehicles.bulletCoach(v)
        case .freight(let k, let v): return Vehicles.freightCar(k, v)
        case .caboose: return Vehicles.caboose()
        }
    }

    /// Puts a new train wholly on link `l`, near its start. With a focus, every part of it
    /// must be farther than `minDist` from the focus.
    private func trySpawnTrain(_ l: RailLink, _ g: inout RNG, focus: V2?, minDist: Float) -> Bool {
        guard trains.count < K.maxTrains, World.hasLink(l), isFree(.link(l), nil) else { return false }
        // Don't steal a link from a train that is about to use it.
        let tail = World.linkTail(l)
        guard isFree(.node(tail.k, tail.m), nil), junctionRequests[.node(tail.k, tail.m)] == nil else { return false }
        for t in trains where t.exit != nil {
            if let last = t.pieces.last?.link {
                let h = World.linkHead(last)
                if h.k == tail.k && h.m == tail.m { return false }
            }
        }
        let path = linkPath(l)
        let L = path.length
        guard L.isFinite, L > 8, path.pts.count >= 2 else { return false }
        // Room on the link, keeping clear of its level crossing (a train must not appear on it).
        var lo: Float = 1.0, hi: Float = L - 1.5
        if let x = crossingOf(l) {
            let co = x.railS
            if co - 2.5 - lo >= hi - (co + 2.0) { hi = min(hi, co - 2.5) } else { lo = max(lo, co + 2.0) }
        }
        let rearAt = lo
        var (spec, passenger) = composeTrain(&g)
        let cruise = g.range(2.4, 3.6)
        while spec.count > 1 && trainLength(spec) > hi - lo { spec.remove(at: max(1, spec.count - 2)) }
        let len = trainLength(spec)
        guard len <= hi - lo else { return false }
        if let f = focus {
            var s = rearAt
            while s <= rearAt + len + 0.01 {
                if !(simd_distance(path.sample(s).p, f) > minDist) { return false }
                s += 1.5
            }
        }
        // Never drop a train onto a car that is on the level crossing.
        if let x = crossingOf(l) {
            for c in cars where simd_distance(c.pos, x.p) < 3 { return false }
        }

        let frontAhead = spec[0].length / 2
        var vehicles: [RailVehicle] = []
        var off: Float = 0, prevLen: Float = 0
        for (i, kind) in spec.enumerated() {
            let vl = kind.length
            if i > 0 { off += prevLen / 2 + Layout.coupling + vl / 2 }
            prevLen = vl
            let node = railNode(kind)
            let v = RailVehicle(node: node, offset: off, length: vl, steam: kind.isSteam,
                                puffTimer: g.range(0, K.puffInterval))
            vehicles.append(v)
        }
        let rearBehind = off + prevLen / 2
        let piece = Piece(path: path, block: .link(l), start: 0, link: l,
                          crossing: crossingOf(l), station: false)
        let t = Train(pieces: [piece], odo: rearAt + rearBehind, cruise: cruise, vehicles: vehicles,
                      frontAhead: frontAhead, rearBehind: rearBehind, passenger: passenger)
        blocks[.link(l)] = ObjectIdentifier(t)
        for v in vehicles { root.addChildNode(v.node) }
        t.headPos = routePoint(t, t.odo)
        place(t)
        trains.append(t)
        return true
    }

    private func removeTrain(at i: Int) {
        let t = trains[i]
        let id = ObjectIdentifier(t)
        for p in t.pieces { release(p.block, id) }
        for v in t.vehicles {
            v.gone = true
            v.node.removeFromParentNode()
        }
        trains.swapAt(i, trains.count - 1)
        trains.removeLast()
    }

    /// Point on a train's route at route distance `d`.
    private func routePoint(_ t: Train, _ d: Float) -> V2 {
        var i = 0
        while i < t.pieces.count - 1 && d > t.pieces[i].end { i += 1 }
        let p = t.pieces[i]
        return p.path.sample(d - p.start).p
    }

    /// Puts every vehicle of a train on the rails: midpoint between its two bogies,
    /// facing from the rear bogie to the front one.
    private func place(_ t: Train) {
        for v in t.vehicles {
            let c = t.odo - v.offset
            let pf = routePoint(t, c + 0.35), pr = routePoint(t, c - 0.35)
            var d = pf - pr
            let l = simd_length(d)
            d = l > 1e-5 ? d / l : v.dir
            let m = (pf + pr) * 0.5
            guard m.x.isFinite, m.y.isFinite, d.x.isFinite, d.y.isFinite else { continue }
            v.pos = V3(m.x, Layout.railTopY, m.y)
            v.yaw = atan2(d.x, d.y)
            v.dir = d
            v.node.simdPosition = v.pos
            v.node.simdEulerAngles = V3(0, v.yaw, 0)
        }
    }

    private func chooseExit(_ k: Int, _ m: Int, from a: Arm) -> Arm? {
        let ex = World.exits(k, m, from: a)
        guard !ex.isEmpty else { return nil }
        // A mild preference for carrying straight on.
        var total: Float = 0
        for b in ex { total += b == a.opposite ? 1.6 : 1 }
        var r = rng.f() * total
        for b in ex {
            r -= b == a.opposite ? 1.6 : 1
            if r <= 0 { return b }
        }
        return ex.last
    }

    /// Reserves the next junction and the link after it, together, so a train never has to
    /// stop inside a junction. Does nothing while either block is taken: a train only ever
    /// enters blocks it owns, however long it has waited, so two trains can never touch.
    ///
    /// Waiting forever is not possible either. Every junction has an exit along its endless
    /// east-west line, trains fit wholly on a link, and `repick` switches a waiting train to
    /// any free exit. The leading train of a line always has free track, so queues drain.
    private func extend(_ t: Train) {
        guard let last = t.pieces.last, let l = last.link else { return }
        let h = World.linkHead(l)
        if t.exit == nil { t.exit = chooseExit(h.k, h.m, from: h.arm) }
        guard let b = t.exit else { return }
        let id = ObjectIdentifier(t)
        let nb = Block.node(h.k, h.m)
        let nl = World.armLink(h.k, h.m, b)
        let lb = Block.link(nl)
        guard isFree(lb, id) else { return }
        // First come, first served among trains whose way out is clear: whoever has waited
        // longest for this junction goes before trains that only just turned up.
        if let r = junctionRequests[nb], r.id != id, r.wait > t.wait { return }
        guard isFree(nb, id) else {
            if t.wait > 0, junctionNextRequests[nb].map({ $0.wait < t.wait }) ?? true {
                junctionNextRequests[nb] = (id, t.wait)
            }
            return
        }
        blocks[nb] = id
        blocks[lb] = id
        let cp = World.connectorPath(h.k, h.m, from: h.arm, to: b)
        let station = !World.armExists(h.k, h.m, .south) && !World.armExists(h.k, h.m, .north)
        let jp = Piece(path: cp, block: nb, start: last.end, link: nil, crossing: nil, station: station)
        let lp = Piece(path: linkPath(nl), block: lb, start: jp.end, link: nl,
                       crossing: crossingOf(nl), station: false)
        t.pieces.append(jp)
        t.pieces.append(lp)
        if b == h.arm.opposite { junctionStraight += 1 } else { junctionTurn += 1 }
        t.exit = nil
    }

    /// While waiting a long time, switch to another exit whose blocks are free.
    private func repick(_ t: Train) -> Bool {
        guard let last = t.pieces.last, let l = last.link else { return false }
        let h = World.linkHead(l)
        let id = ObjectIdentifier(t)
        guard isFree(.node(h.k, h.m), id) else { return false }
        if let cur = t.exit, isFree(.link(World.armLink(h.k, h.m, cur)), id) { return false }
        for b in World.exits(h.k, h.m, from: h.arm) where b != t.exit {
            if isFree(.link(World.armLink(h.k, h.m, b)), id) {
                t.exit = b
                return true
            }
        }
        return false
    }

    /// Is any car's body within 1.0 of the rails at this crossing?
    private func crossingFouled(_ x: Crossing) -> Bool {
        for c in cars where !c.turning && c.edge == x.road {
            let cu = c.fwd ? x.roadS : c.path.length - x.roadS
            if c.u + c.halfLen > cu - 1.0 && c.u - c.halfLen < cu + 1.0 { return true }
        }
        return false
    }

    @inline(__always) private static func brakeCurve(_ d: Float) -> Float {
        sqrt(2 * K.trainBrake * 0.85 * max(d, 0))
    }

    private func updateTrains(_ dt: Float, _ focus: V2, _ vr: Float, _ focusOK: Bool) {
        junctionRequests = junctionNextRequests
        junctionNextRequests.removeAll(keepingCapacity: true)
        var i = 0
        while i < trains.count {
            let t = trains[i]
            stepTrain(t, dt, focus, vr, focusOK)
            let far = focusOK && !(simd_distance(t.headPos, focus) - t.length <= vr + K.trainDespawnMargin)
            if t.remove || far { removeTrain(at: i) } else { i += 1 }
        }
    }

    private func stepTrain(_ t: Train, _ dt: Float, _ focus: V2, _ vr: Float, _ focusOK: Bool) {
        guard !t.pieces.isEmpty else { t.remove = true; return }
        let id = ObjectIdentifier(t)
        let stopDist = t.speed * t.speed / (2 * K.trainBrake * 0.85)
        var front = t.odo + t.frontAhead

        // 1. Reserve ahead. Look further ahead if coming to rest at the end of our blocks
        //    would leave the train standing across a level crossing.
        let lastEnd0 = t.pieces[t.pieces.count - 1].end
        var decide = lastEnd0 - (stopDist + 3)
        if let co = straddledCrossing(t, restFront: lastEnd0 - K.signalGap) {
            decide = min(decide, co - 2.0 - stopDist - 1.5)
        }
        if front > decide { extend(t) }

        // 2. Speed limits.
        var target = t.cruise
        let lastEnd = t.pieces[t.pieces.count - 1].end
        var stop = lastEnd - K.signalGap
        if t.pieces.count != t.holdPieces { t.holdBefore = nil }      // got new blocks: decide afresh
        if let h = t.holdBefore {
            stop = min(stop, h)
        } else if let co = straddledCrossing(t, restFront: stop), front + stopDist <= co - 2.0 + 0.05,
                  // Rather block the road than the junction behind us: that could gridlock.
                  // (Step 4 lets go of the junction once the tail is 0.1 past it.)
                  co - 2.0 - t.length >= t.pieces[t.pieces.count - 1].start + 0.2 {
            stop = co - 2.0
            t.holdBefore = stop
            t.holdPieces = t.pieces.count
        }
        t.signalStop = stop
        target = min(target, Self.brakeCurve(stop - front))
        var limitFront = stop

        // Safety net: never run onto a level crossing that a car is still on.
        for p in t.pieces {
            guard let x = p.crossing else { continue }
            let co = p.start + x.railS
            let ahead = co - front
            if ahead > -0.3 && ahead < 14 && crossingFouled(x) {
                let s = co - 1.6
                if s >= front - 0.02 {
                    target = min(target, Self.brakeCurve(s - front))
                    limitFront = min(limitFront, s)
                } else {
                    trainCrossingConflicts += 1
                }
            }
        }

        // Passenger trains call at stations: middle of the train at the junction centre.
        var stationIdx: Int? = nil
        var stationOdo: Float = 0
        if t.passenger {
            for k in t.pieces.indices where t.pieces[k].station && !t.pieces[k].served {
                let so = t.pieces[k].start + t.pieces[k].path.length / 2 - (t.frontAhead - t.rearBehind) / 2
                if so >= t.odo - 0.05 {
                    stationIdx = k; stationOdo = so
                    target = min(target, Self.brakeCurve(so - t.odo))
                    break
                }
                t.pieces[k].served = true
            }
        }

        // 3. Move.
        if t.dwell > 0 {
            t.dwell -= dt
            t.speed = 0
        } else if target > t.speed {
            t.speed = min(target, t.speed + K.trainAccel * dt)
        } else {
            t.speed = max(target, t.speed - K.trainBrake * dt)
        }
        if !t.speed.isFinite || t.speed < 0 { t.speed = 0 }
        let oldOdo = t.odo
        var newOdo = t.odo + t.speed * dt
        let maxOdo = max(oldOdo, limitFront - t.frontAhead)
        if newOdo > maxOdo { newOdo = maxOdo; t.speed = 0 }
        if let k = stationIdx, newOdo >= stationOdo - 0.03 {
            newOdo = max(oldOdo, min(newOdo, stationOdo))
            t.speed = 0
            t.dwell = rng.range(4, 6)
            t.pieces[k].served = true
            stationStops += 1
        }
        t.odo = newOdo.isFinite ? newOdo : oldOdo
        t.travelled += t.odo - oldOdo
        front = t.odo + t.frontAhead

        // 4. Give back blocks the tail has left, and keep the odometer small.
        let rear = t.odo - t.rearBehind
        var dropped = false
        while t.pieces.count > 1 && t.pieces[0].end < rear - 0.1 {
            let p = t.pieces.removeFirst()
            release(p.block, id)
            dropped = true
        }
        if dropped {
            let shift = t.pieces[0].start
            for k in t.pieces.indices { t.pieces[k].start -= shift }
            t.odo -= shift
            if let h = t.holdBefore { t.holdBefore = h - shift }
            t.holdPieces = t.pieces.count
        }

        // 5. Long waits: try another way out, or quietly disappear when nobody is looking.
        if t.speed < 0.05 && t.dwell <= 0 { t.wait += dt } else { t.wait = 0 }
        let signalHeld = t.signalStop - front < 0.3      // standing at the end of our blocks (or short of a crossing)
        if t.wait > K.repickAfter && signalHeld && repick(t) { trainRepicks += 1 }
        if t.wait > K.removeAfter && focusOK && !anyPartWithin(t, focus, vr) {
            t.remove = true
            trainRemovals += 1
            return
        }

        // 6. Nodes and steam.
        t.headPos = routePoint(t, t.odo)
        guard placeAll || (focusOK && simd_distance(t.headPos, focus) - t.length < vr + 25) else { return }
        place(t)
        for v in t.vehicles where v.steam {
            v.puffTimer -= dt
            if v.puffTimer <= 0 {
                v.puffTimer = max(v.puffTimer + K.puffInterval * rng.range(0.85, 1.15), 0.05)
                if simd_distance(V2(v.pos.x, v.pos.z), focus) < vr && !World.railCovered(v.pos.x, v.pos.z) {
                    emitPuff(v.pos, v.dir, from: Layout.chimney, size: 1)
                }
            }
        }
    }

    /// A level crossing on the route that the train would stand across if its front came
    /// to rest at `restFront`.
    private func straddledCrossing(_ t: Train, restFront: Float) -> Float? {
        let restRear = restFront - t.length
        for p in t.pieces {
            guard let x = p.crossing else { continue }
            let co = p.start + x.railS
            if co > restRear - K.crossingNear && co < restFront + K.crossingNear { return co }
        }
        return nil
    }

    private func anyPartWithin(_ t: Train, _ focus: V2, _ r: Float) -> Bool {
        for v in t.vehicles where simd_distance(V2(v.pos.x, v.pos.z), focus) <= r { return true }
        return simd_distance(t.headPos, focus) - t.length <= r
    }

    // MARK: Level crossings

    private func updateCrossings() {
        closedCrossings.removeAll(keepingCapacity: true)
        for t in trains {
            let front = t.odo + t.frontAhead, rear = t.odo - t.rearBehind
            for p in t.pieces {
                guard let x = p.crossing else { continue }
                let co = p.start + x.railS
                let near = co > rear - K.crossingNear && co < front + K.crossingNear
                // A train that will stop before the crossing (at a signal) isn't approaching it.
                let approaching = co >= front && co - front < K.crossingWarn && t.signalStop > co - 1.0
                if near || approaching { closedCrossings.insert(x.road) }
            }
        }
    }

    private func makeGates(_ key: RegionKey, _ x: Crossing) {
        guard x.p.x.isFinite, x.p.y.isFinite, x.roadDir.x.isFinite, x.roadDir.y.isFinite else { return }
        var list = gates[key] ?? []
        for sgn: Float in [1, -1] {
            let a = x.roadDir * sgn                     // direction cars approach from this side
            let right = V2(-a.y, a.x)
            let p = x.p - a * Layout.crossingStop + right * 0.72
            let toCentre = -right
            let holder = SCNNode(geometry: gatePostGeometry)
            holder.name = "crossingGate"
            holder.simdPosition = V3(p.x, Layout.roadY, p.y)
            holder.simdEulerAngles = V3(0, atan2(-toCentre.y, toCentre.x), 0)
            let arm = SCNNode(geometry: gateArmGeometry)
            arm.simdPosition = V3(0, 0.42, 0.06)
            arm.simdEulerAngles = V3(0, 0, K.gateOpen)
            holder.addChildNode(arm)
            let lamp = SCNNode(geometry: gateLampGeometry)
            lamp.simdPosition = V3(0, 0.475, -0.09)
            lamp.castsShadow = false
            lamp.isHidden = true
            holder.addChildNode(lamp)
            root.addChildNode(holder)
            list.append(Gate(holder: holder, arm: arm, lamp: lamp, road: x.road))
        }
        gates[key] = list
    }

    private func removeGates(_ key: RegionKey) {
        guard let list = gates.removeValue(forKey: key) else { return }
        for g in list { g.holder.removeFromParentNode() }
    }

    private func updateGates(_ dt: Float) {
        let blinkOn = Int(time * 3) % 2 == 0
        let step = K.gateOpen / K.gateTime * dt
        for (_, list) in gates {
            for g in list {
                let closed = closedCrossings.contains(g.road)
                let target: Float = closed ? 0 : K.gateOpen
                if g.angle != target {
                    g.angle = g.angle < target ? min(target, g.angle + step) : max(target, g.angle - step)
                    g.arm.simdEulerAngles = V3(0, 0, g.angle)
                }
                let hidden = !(closed && blinkOn)
                if g.lamp.isHidden != hidden { g.lamp.isHidden = hidden }
            }
        }
    }

    // MARK: Steam

    /// A puff of steam from `from`, given in the space of a vehicle at `at` that faces `dir`.
    private func emitPuff(_ at: V3, _ dir: V2, from c: V3, size: Float) {
        guard puffs.count < K.maxPuffs else { return }
        let p = V3(at.x + c.x * dir.y + c.z * dir.x, at.y + c.y, at.z - c.x * dir.x + c.z * dir.y)
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return }
        let node = SCNNode(geometry: puffGeometry)
        node.castsShadow = false
        node.simdPosition = p
        node.simdScale = V3(repeating: 0.45 * size)
        node.opacity = 0
        root.addChildNode(node)
        // Drift back along the track a little, plus a touch of randomness.
        let drift = -dir * 0.35 + V2(rng.range(-0.15, 0.15), rng.range(-0.15, 0.15))
        puffs.append(Puff(node: node, origin: p, drift: drift, size: size))
    }

    private func updatePuffs(_ dt: Float) {
        guard !puffs.isEmpty else { return }
        var i = 0
        while i < puffs.count {
            let p = puffs[i]
            p.age += dt
            let f = p.age / K.puffLife
            if f >= 1 || !f.isFinite {
                p.node.removeFromParentNode()
                puffs.swapAt(i, puffs.count - 1)
                puffs.removeLast()
                continue
            }
            let rise = 1.2 * (1 - (1 - f) * (1 - f))
            p.node.simdPosition = p.origin + V3(p.drift.x * f, rise, p.drift.y * f)
            p.node.simdScale = V3(repeating: 0.45 * p.size * (1 + 2 * f))
            let fadeIn = min(1, p.age / 0.12)
            p.node.opacity = CGFloat(fadeIn * pow(1 - f, 1.3) * 0.95)
            i += 1
        }
    }

    // MARK: - Cars

    private func edgeExists(_ e: EdgeKey) -> Bool {
        e.vertical ? World.hasV(e.k, e.m) : World.hasH(e.k, e.m)
    }

    private func edgePath(_ e: EdgeKey) -> Path {
        if let p = paths[e] { return p }
        let p = World.roadPath(vertical: e.vertical, e.k, e.m)
        paths[e] = p
        return p
    }

    private static func edgeMid(_ e: EdgeKey) -> V2 {
        e.vertical ? V2(Float(e.k) * World.Rf, (Float(e.m) + 0.5) * World.Rf)
                   : V2((Float(e.k) + 0.5) * World.Rf, Float(e.m) * World.Rf)
    }

    /// Lane point and travel direction at distance `u` along an edge in the travel direction.
    private static func lanePoint(_ path: Path, _ fwd: Bool, _ u: Float) -> (p: V2, d: V2) {
        let s = fwd ? u : path.length - u
        let c = path.sample(s).p
        var d = path.dir(s)
        if !fwd { d = -d }
        return (c + V2(-d.y, d.x) * Layout.lane, d)
    }

    private static func endCorner(_ e: EdgeKey, _ fwd: Bool) -> Corner {
        if !fwd { return Corner(i: e.k, j: e.m) }
        return e.vertical ? Corner(i: e.k, j: e.m + 1) : Corner(i: e.k + 1, j: e.m)
    }

    /// Edges leaving corner `c` other than `e`, with the direction that leads away from `c`.
    private func exits(_ c: Corner, excluding e: EdgeKey) -> [(EdgeKey, Bool)] {
        var r: [(EdgeKey, Bool)] = []
        let cands: [(EdgeKey, Bool)] = [
            (EdgeKey(vertical: true, k: c.i, m: c.j), true),
            (EdgeKey(vertical: false, k: c.i, m: c.j), true),
            (EdgeKey(vertical: true, k: c.i, m: c.j - 1), false),
            (EdgeKey(vertical: false, k: c.i - 1, m: c.j), false),
        ]
        for (k, f) in cands where k != e && edgeExists(k) { r.append((k, f)) }
        return r
    }

    /// Spawns one car somewhere on edge `e`. With a focus, only between minDist and maxDist from it.
    private func trySpawnCar(_ e: EdgeKey, _ g: inout RNG, focus: V2?, minDist: Float, maxDist: Float) -> Bool {
        guard cars.count < K.maxCars else { return false }
        let path = edgePath(e)
        let L = path.length
        guard L.isFinite, L > 3 * K.stopDist + 4 else { return false }
        let fwd = g.chance(0.5)
        let u = g.range(2, L - 3)
        if let x = crossingOn(e) {
            let cu = fwd ? x.roadS : L - x.roadS
            if abs(u - cu) < 4 { return false }          // not on or right at a level crossing
        }
        let lp = Self.lanePoint(path, fwd, u)
        guard lp.p.x.isFinite, lp.p.y.isFinite, lp.d.x.isFinite, lp.d.y.isFinite else { return false }
        if let f = focus {
            let d = simd_distance(lp.p, f)
            if d < minDist || d > maxDist { return false }
        }
        for o in cars where simd_distance(o.pos, lp.p) < 2.2 { return false }
        let kind = g.pick(RoadKind.traffic), variant = g.int(60)
        let node = Vehicles.roadVehicle(kind, variant)
        let car = Car(node: node, halfLen: kind.length / 2, cruise: g.range(1.6, 2.6),
                      edge: e, path: path, fwd: fwd, u: u)
        car.speed = car.cruise * 0.5
        car.pos = lp.p
        car.heading = lp.d
        applyCar(car)
        root.addChildNode(node)
        cars.append(car)
        return true
    }

    /// Chooses where to go at the next corner and lays out the Bézier through it.
    private func planTurn(_ c: Car) {
        let corner = Self.endCorner(c.edge, c.fwd)
        let ex = exits(corner, excluding: c.edge)
        let (ne, nf) = ex.isEmpty ? (c.edge, !c.fwd) : ex[rng.int(ex.count)]
        let np = ne == c.edge ? c.path : edgePath(ne)
        let a = Self.lanePoint(c.path, c.fwd, c.path.length - K.stopDist)
        let b = Self.lanePoint(np, nf, K.stopDist)
        let d0 = a.d, d2 = b.d
        let cr = d0.x * d2.y - d0.y * d2.x
        var ctrl: V2
        if abs(cr) > 0.25 {
            // Turn: where the two lane lines meet.
            let w = b.p - a.p
            let t = (w.x * d2.y - w.y * d2.x) / cr
            ctrl = a.p + d0 * min(max(t, 0.05), 3)
        } else if simd_dot(d0, d2) > 0 {
            ctrl = (a.p + b.p) * 0.5
        } else {
            ctrl = (a.p + b.p) * 0.5 + d0 * 1.2
        }
        if !ctrl.x.isFinite || !ctrl.y.isFinite { ctrl = (a.p + b.p) * 0.5 }
        c.corner = corner
        c.nextEdge = ne
        c.nextPath = np
        c.nextFwd = nf
        c.b0 = a.p; c.b1 = ctrl; c.b2 = b.p
        c.exitDir = d2
        var len: Float = 0
        var prev = a.p
        for i in 1...10 {
            let q = Self.bezier(c.b0, c.b1, c.b2, Float(i) / 10)
            len += simd_distance(prev, q)
            prev = q
        }
        c.blen = len.isFinite ? max(len, 0.2) : 1
        c.planned = true
    }

    @inline(__always) private static func bezier(_ p0: V2, _ p1: V2, _ p2: V2, _ t: Float) -> V2 {
        let u = 1 - t
        return p0 * (u * u) + p1 * (2 * u * t) + p2 * (t * t)
    }

    @inline(__always) private static func bezierTangent(_ p0: V2, _ p1: V2, _ p2: V2, _ t: Float) -> V2 {
        (p1 - p0) * (2 * (1 - t)) + (p2 - p1) * (2 * t)
    }

    private func lockFree(_ c: Car) -> Bool {
        guard let h = locks[c.corner] else { return true }
        return h == ObjectIdentifier(c)
    }

    /// Is someone parked where we'd come out of the intersection?
    private func exitBlocked(_ c: Car) -> Bool {
        for o in cars where o !== c {
            if simd_distance(o.pos, c.b2) < c.halfLen + o.halfLen + 0.3 && simd_dot(o.heading, c.exitDir) > 0.3 {
                return true
            }
        }
        return false
    }

    private func canEnter(_ c: Car) -> Bool { lockFree(c) && !exitBlocked(c) }

    /// Is there room for car `c` to stop beyond the level crossing (at `cu` along its lane)?
    private func roomBeyond(_ c: Car, _ cu: Float) -> Bool {
        let need = cu + 0.9 + 2 * c.halfLen + 0.35
        for o in cars where o !== c && !o.turning && o.edge == c.edge && o.fwd == c.fwd && o.speed < 0.5 {
            if o.u > cu - 1 && o.u - o.halfLen < need { return false }
        }
        return true
    }

    private func beginTurn(_ c: Car, overshoot: Float) {
        let id = ObjectIdentifier(c)
        if locks[c.corner] == nil || locks[c.corner] == id {
            locks[c.corner] = id
            c.holdsLock = true
        } else {
            c.holdsLock = false
        }
        c.turning = true
        c.planned = false
        c.wait = 0
        c.bt = min(max(overshoot / c.blen, 0), 0.99)
    }

    private func releaseLock(_ c: Car) {
        if c.holdsLock, locks[c.corner] == ObjectIdentifier(c) { locks[c.corner] = nil }
        c.holdsLock = false
    }

    private func finishTurn(_ c: Car) {
        let over = max(c.bt - 1, 0) * c.blen
        releaseLock(c)
        c.turning = false
        c.edge = c.nextEdge
        c.path = c.nextPath
        c.fwd = c.nextFwd
        c.u = K.stopDist + min(over, 0.5)
        c.bt = 0
    }

    /// Lane distance of the crossing on the car's edge, and of its stop line (car centre).
    private func crossingMarks(_ c: Car) -> (cu: Float, stopU: Float)? {
        guard let x = crossingOn(c.edge) else { return nil }
        let cu = c.fwd ? x.roadS : c.path.length - x.roadS
        return (cu, cu - Layout.crossingStop - c.halfLen)
    }

    private func updateCars(_ dt: Float) {
        let n = cars.count
        guard n > 0 else { return }
        var targets = [Float](repeating: 0, count: n)
        var hard = [Bool](repeating: false, count: n)

        // Pass 1: decide how fast everyone wants to go, from last frame's positions.
        for i in 0..<n {
            let c = cars[i]
            var target = c.cruise
            var queuedLegit = false
            if c.ghost <= 0 {
                for j in 0..<n where j != i {
                    let o = cars[j]
                    let rel = o.pos - c.pos
                    let along = simd_dot(rel, c.heading)
                    if along <= 0 || along > 5 { continue }
                    let lat = abs(rel.x * c.heading.y - rel.y * c.heading.x)
                    if lat > 0.4 { continue }
                    if simd_dot(o.heading, c.heading) < -0.2 { continue }   // oncoming
                    let free = along - (c.halfLen + o.halfLen + 0.35)
                    if free <= 0 { hard[i] = true }
                    if free < 1.0 && o.legitWait { queuedLegit = true }
                    target = min(target, max(free, 0) * 1.5)
                }
            }
            c.crossHold = false
            if c.turning {
                target = min(target, K.turnSpeed)
            } else {
                // Level crossing: stop at the line while it is closed, or while there is no
                // room to get clear of the rails on the other side. Failsafes never skip this,
                // only a ghosting car skips the room check (it ignores other cars anyway).
                if let m = crossingMarks(c), c.u <= m.stopU + 0.001 {
                    let dist = m.stopU - c.u
                    let closed = closedCrossings.contains(c.edge)
                    if dist < 6 && (closed || (c.ghost <= 0 && !roomBeyond(c, m.cu))) {
                        c.crossHold = true
                        if closed { queuedLegit = true }
                        target = min(target, dist > 0.01 ? max(0.2, sqrt(5 * dist)) : 0)
                    }
                }
                let dist = c.path.length - K.stopDist - c.u
                if dist < 5 {
                    if !c.planned { planTurn(c) }
                    target = min(target, K.turnSpeed + max(dist, 0) * 0.6)
                    if c.ghost <= 0 && c.wait < K.lockWaitMax && !canEnter(c) {
                        target = min(target, dist > 0.01 ? max(0.2, sqrt(5 * dist)) : 0)
                    }
                }
            }
            targets[i] = target.isFinite ? target : 0
            c.legitNext = queuedLegit
        }
        for c in cars { c.legitWait = c.legitNext }

        // Pass 2: move.
        for i in 0..<n {
            let c = cars[i]
            let before = c.pos
            let target = targets[i]
            if hard[i] {
                c.speed = 0
            } else if target > c.speed {
                c.speed = min(target, c.speed + K.accel * dt)
            } else {
                c.speed = max(target, c.speed - K.brake * dt)
            }
            if !c.speed.isFinite || c.speed < 0 { c.speed = 0 }
            if c.ghost > 0 { c.ghost -= dt }
            let adv = c.speed * dt

            if c.turning {
                c.bt += adv / c.blen
                if c.bt >= 1 || !c.bt.isFinite { finishTurn(c) }
            } else {
                let u0 = c.u
                c.u += adv
                if c.crossHold, let m = crossingMarks(c), c.u > m.stopU, u0 <= m.stopU + 0.001 {
                    c.u = max(u0, m.stopU)
                    c.speed = 0
                }
                let stop = c.path.length - K.stopDist
                if c.u >= stop {
                    if !c.planned { planTurn(c) }
                    let forced = c.ghost > 0 || c.wait >= K.lockWaitMax
                    if forced || canEnter(c) {
                        beginTurn(c, overshoot: c.u - stop)
                    } else {
                        c.u = stop
                        c.speed = 0
                        c.wait += dt
                    }
                }
            }

            if c.crossHold && c.speed < 0.05 {
                c.crossWait += dt
                if c.crossWait > maxCrossingWait { maxCrossingWait = c.crossWait }
            } else if !c.crossHold {
                c.crossWait = 0
            }
            if c.speed < 0.05 && !c.legitWait {
                c.stuck += dt
                if c.stuck > K.stuckMax { c.ghost = K.ghostTime; c.stuck = 0 }
            } else {
                c.stuck = 0
            }
            applyCar(c)
            let moved = simd_distance(before, c.pos)
            if moved.isFinite { c.travelled += moved }
        }
    }

    private func applyCar(_ c: Car) {
        var p: V2, d: V2
        if c.turning {
            let t = min(max(c.bt, 0), 1)
            p = Self.bezier(c.b0, c.b1, c.b2, t)
            d = Self.bezierTangent(c.b0, c.b1, c.b2, t)
            let l = simd_length(d)
            d = l > 1e-5 ? d / l : c.heading
        } else {
            (p, d) = Self.lanePoint(c.path, c.fwd, c.u)
        }
        guard p.x.isFinite, p.y.isFinite, d.x.isFinite, d.y.isFinite else { c.bad = true; return }
        c.pos = p
        c.heading = d
        c.node.simdPosition = V3(p.x, Layout.roadY, p.y)
        c.node.simdEulerAngles = V3(0, atan2(d.x, d.y), 0)
    }

    private func removeCar(at i: Int) {
        let c = cars[i]
        releaseLock(c)
        c.gone = true
        c.node.removeFromParentNode()
        cars.swapAt(i, cars.count - 1)
        cars.removeLast()
    }

    // MARK: - Boats

    @inline(__always) private static func sailable(_ p: V2) -> Bool {
        p.x.isFinite && p.y.isFinite && World.isSailable(p.x, p.y)
    }

    @inline(__always) private static func dirv(_ a: Float) -> V2 { V2(cos(a), sin(a)) }

    private func trySpawnBoat(_ p: V2, _ g: inout RNG) -> Bool {
        guard boats.count < K.maxBoats, Self.sailable(p) else { return false }
        for b in boats where simd_distance(b.pos, p) < 3 { return false }
        let kind = g.pick(BoatKind.traffic)
        let node = Vehicles.boat(kind, g.int(60))
        let phase = (Double(g.range(0, 6.28)), Double(g.range(0, 6.28)), Double(g.range(0, 6.28)),
                     Double(g.range(0, 6.28)), Double(g.range(0, 6.28)))
        let boat = Boat(node: node, kind: kind, pos: p, course: g.range(-.pi, .pi),
                        speed: kind.length > 1.8 ? g.range(0.5, 0.65) : g.range(0.5, 1.1),
                        puffTimer: g.range(0, 4), phase: phase)
        applyBoat(boat)
        root.addChildNode(node)
        boats.append(boat)
        return true
    }

    /// +1 turns towards increasing course, -1 the other way: whichever side has more water.
    private func chooseSide(_ b: Boat) -> Float {
        if b.free.left != b.free.right { return b.free.left ? 1 : -1 }
        var sl = 0, sr = 0
        for a: Float in [0.7, 1.4, 2.1, 2.8] {
            if Self.sailable(b.pos + Self.dirv(b.course + a) * b.probe) { sl += 1 }
            if Self.sailable(b.pos + Self.dirv(b.course - a) * b.probe) { sr += 1 }
        }
        if sl != sr { return sl > sr ? 1 : -1 }
        return rng.chance(0.5) ? 1 : -1
    }

    private func updateBoats(_ dt: Float, _ focus: V2, _ vr: Float) {
        let t = time
        for b in boats {
            // Looking for land is slow (terrain noise) and boats are too: look a few times a second.
            b.probeTimer -= dt
            if b.probeTimer <= 0 {
                b.probeTimer = K.boatProbeInterval
                b.free = (Self.sailable(b.pos + Self.dirv(b.course) * b.probe),
                          Self.sailable(b.pos + Self.dirv(b.course + 0.7) * b.probe),
                          Self.sailable(b.pos + Self.dirv(b.course - 0.7) * b.probe))
            }
            let f = b.free
            if f.ahead && f.left && f.right {
                b.turnDir = 0
                let w = 0.16 * sin(t * 0.23 + b.phase.0) + 0.09 * sin(t * 0.61 + b.phase.1)
                b.course += Float(w) * dt
            } else {
                if b.turnDir == 0 { b.turnDir = chooseSide(b) }
                b.course += b.turnDir * (f.ahead ? 0.45 : 0.9) * dt
            }
            let next = b.pos + Self.dirv(b.course) * (b.speed * (f.ahead ? 1 : 0.35) * dt)
            if f.ahead || Self.sailable(next) {
                b.travelled += simd_distance(next, b.pos)
                b.pos = next
            } else {
                // Never step onto land or under a bridge: stay put and keep turning.
                if b.turnDir == 0 { b.turnDir = chooseSide(b) }
                b.course += b.turnDir * 0.45 * dt
            }
            if !b.course.isFinite { b.course = 0 }
            if b.course > .pi { b.course -= 2 * .pi } else if b.course < -.pi { b.course += 2 * .pi }
            applyBoat(b)
            if let funnel = b.kind.funnel {
                b.puffTimer -= dt
                if b.puffTimer <= 0 {
                    b.puffTimer = funnel.interval * rng.range(0.85, 1.15)
                    if simd_distance(b.pos, focus) < vr { emitPuff(b.position, b.heading, from: funnel.at, size: funnel.size) }
                }
            }
        }
    }

    private func applyBoat(_ b: Boat) {
        let t = time
        let bob = Float(0.035 * sin(t * 1.7 + b.phase.2))
        let pitch = Float(0.03 * sin(t * 1.3 + b.phase.3))
        let roll = Float(0.05 * sin(t * 1.05 + b.phase.4))
        let d = b.heading
        b.node.simdPosition = V3(b.pos.x, World.waterY + bob, b.pos.y)
        b.node.simdEulerAngles = V3(pitch, atan2(d.x, d.y), roll)
    }

    // MARK: - Culling and topping up

    private func cull(_ focus: V2, _ vr: Float) {
        let far = vr + K.despawnMargin
        var i = 0
        while i < cars.count {
            let c = cars[i]
            if c.bad || !(simd_distance(c.pos, focus) <= far) { removeCar(at: i) } else { i += 1 }
        }
        i = 0
        while i < boats.count {
            let b = boats[i]
            if !(simd_distance(b.pos, focus) <= far) {
                b.gone = true
                b.node.removeFromParentNode()
                boats.swapAt(i, boats.count - 1)
                boats.removeLast()
            } else {
                i += 1
            }
        }
    }

    /// Vehicles roam away over time; quietly replace them just out of view.
    private func topUp(_ focus: V2, _ vr: Float) {
        let near = vr + K.despawnMargin - 10
        var edges: [EdgeKey] = []
        for (_, es) in regionEdges {
            for e in es where simd_distance(Self.edgeMid(e), focus) < near + World.Rf / 2 && edgeExists(e) {
                edges.append(e)
            }
        }
        let carTarget = min(K.maxCars, Int(Float(edges.count) * 2.2))
        if cars.count < carTarget && !edges.isEmpty {
            for _ in 0..<8 where trySpawnCar(edges[rng.int(edges.count)], &rng, focus: focus,
                                             minDist: vr + 2, maxDist: near) { break }
        }

        var spawns: [V2] = []
        for (_, ps) in regionSpawns {
            for p in ps where simd_distance(p, focus) < near { spawns.append(p) }
        }
        let boatTarget = min(K.maxBoats, spawns.count)
        if boats.count < boatTarget {
            for _ in 0..<4 {
                let p = spawns[rng.int(spawns.count)]
                if simd_distance(p, focus) > vr + 2, trySpawnBoat(p, &rng) { break }
            }
        }

        let trainTarget = min(K.maxTrains, Int((Float(loaded.count) / 1.3).rounded()))
        if trains.count < trainTarget && !loaded.isEmpty {
            let keys = Array(loaded)
            for _ in 0..<6 {
                let k = keys[rng.int(keys.count)]
                let north = RailLink(vertical: true, k: k.x, m: k.z)
                let l = rng.chance(0.3) && World.hasLink(north) ? north : RailLink(vertical: false, k: k.x, m: k.z)
                if trySpawnTrain(l, &rng, focus: focus, minDist: vr + 6) { break }
            }
        }
    }

    private func housekeeping() {
        if paths.count > 256 {
            var keep: [EdgeKey: Path] = [:]
            for c in cars { keep[c.edge] = c.path; keep[c.nextEdge] = c.nextPath }
            paths = keep
        }
        if linkPaths.count > 256 { linkPaths.removeAll(keepingCapacity: true) }
        if linkCrossings.count > 512 { linkCrossings.removeAll(keepingCapacity: true) }
        if edgeCrossings.count > 512 { edgeCrossings.removeAll(keepingCapacity: true) }
        let live = Set(cars.map { ObjectIdentifier($0) })
        locks = locks.filter { live.contains($0.value) }
        let liveTrains = Set(trains.map { ObjectIdentifier($0) })
        blocks = blocks.filter { liveTrains.contains($0.value) }
    }
}
