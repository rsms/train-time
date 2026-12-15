import SceneKit
import simd

/// Moves every vehicle in the world: trains that roam the one-way railway network under
/// block signalling, cars that roam the road lattice (stopping at level crossings), and
/// boats that wander the open water.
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
        static let forceAfter: Float = 60
        // Level crossings
        static let crossingNear: Float = 1.7
        static let crossingWarn: Float = 9
        static let gateOpen: Float = 80 * .pi / 180
        static let gateTime: Float = 0.6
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

    final class RailVehicle {
        let holder: SCNNode
        /// Distance of this vehicle's centre behind the loco's centre, along the route.
        let offset: Float
        let length: Float
        let steam: Bool
        var puffTimer: Float
        var burst = 0
        var burstTimer: Float = 0
        var pos = V3(0, 0, 0)
        var yaw: Float = 0
        var dir = V2(1, 0)
        init(holder: SCNNode, offset: Float, length: Float, steam: Bool, puffTimer: Float) {
            self.holder = holder; self.offset = offset; self.length = length
            self.steam = steam; self.puffTimer = puffTimer
        }
    }

    /// One stretch of a train's route: a link, or the track through a junction.
    struct Piece {
        let path: Path
        let block: Block
        /// Route odometer value where this piece begins.
        var start: Float
        /// False only when the block was taken by force (the >60 s failsafe).
        let owned: Bool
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

    final class Car {
        let holder: SCNNode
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

        init(holder: SCNNode, halfLen: Float, cruise: Float, edge: EdgeKey, path: Path, fwd: Bool, u: Float) {
            self.holder = holder; self.halfLen = halfLen; self.cruise = cruise
            self.edge = edge; self.path = path; self.fwd = fwd; self.u = u
            self.nextEdge = edge; self.nextPath = path
        }
    }

    final class Boat {
        let holder: SCNNode
        var pos: V2
        var heading: Float
        let speed: Float
        let probe: Float
        var turnDir: Float = 0
        let phase: (Double, Double, Double, Double, Double)
        var travelled: Float = 0
        init(holder: SCNNode, pos: V2, heading: Float, speed: Float, probe: Float,
             phase: (Double, Double, Double, Double, Double)) {
            self.holder = holder; self.pos = pos; self.heading = heading; self.speed = speed
            self.probe = probe; self.phase = phase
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
        case steam(Int), diesel(Int), coach(Int), freight(Int, Int), caboose
        var isSteam: Bool { if case .steam = self { return true }; return false }
        var length: Float {
            switch self {
            case .steam, .diesel: return Layout.locoLength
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
    private var steamByHolder: [ObjectIdentifier: RailVehicle] = [:]
    private(set) var cars: [Car] = []
    private(set) var boats: [Boat] = []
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
    private(set) var trainForced = 0
    private(set) var trainCrossingConflicts = 0
    private(set) var maxCrossingWait: Float = 0
    var puffCount: Int { puffs.count }
    var lockCount: Int { locks.count }
    var blockCount: Int { blocks.count }
    var pathCacheCount: Int { paths.count + linkPaths.count }
    var gateCount: Int { gates.values.reduce(0) { $0 + $1.count } }

    init(root: SCNNode) {
        self.root = root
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
        updateBoats(dt)
        updateGates(dt)
        updatePuffs(dt)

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

    // MARK: Poke

    func poke(_ node: SCNNode) {
        hop(node)
        let ids = [ObjectIdentifier(node)] + (node.parent.map { [ObjectIdentifier($0)] } ?? [])
        for id in ids {
            if let v = steamByHolder[id] {
                v.burst = 5 + rng.int(2)
                v.burstTimer = 0
                break
            }
        }
    }

    private func hop(_ n: SCNNode) {
        if n.action(forKey: "hop") != nil { return }
        let basePos = n.simdPosition, baseScale = n.simdScale, baseRot = n.simdOrientation
        let dur: Float = 0.42
        let wiggle: Float = rng.chance(0.5) ? 0.12 : -0.12
        let act = SCNAction.customAction(duration: TimeInterval(dur)) { node, elapsed in
            let t = min(max(Float(elapsed) / dur, 0), 1)
            var h: Float = 0, sy: Float = 1, roll: Float = 0
            if t < 0.15 {                       // crouch
                sy = 1 - 0.18 * sin(.pi * t / 0.15)
            } else if t < 0.85 {                // jump arc, stretched going up and coming down
                let b = (t - 0.15) / 0.7
                h = 0.4 * 4 * b * (1 - b)
                let s2 = sin(2 * .pi * b)
                sy = 1 + 0.14 * s2 * s2
                roll = wiggle * sin(2 * .pi * b) * (1 - b)
            } else {                            // landing squash
                sy = 1 - 0.15 * sin(.pi * (t - 0.85) / 0.15)
            }
            let sx = 1 / sqrt(sy)
            node.simdPosition = basePos + V3(0, h, 0)
            node.simdScale = baseScale * V3(sx, sy, sx)
            node.simdOrientation = baseRot * simd_quatf(angle: roll, axis: V3(0, 0, 1))
        }
        let reset = SCNAction.run { node in
            node.simdPosition = basePos; node.simdScale = baseScale; node.simdOrientation = baseRot
        }
        n.runAction(.sequence([act, reset]), forKey: "hop")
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

    /// Takes the block if it is free (or already ours). Returns whether we own it.
    private func take(_ b: Block, _ id: ObjectIdentifier) -> Bool {
        if let h = blocks[b] { return h == id }
        blocks[b] = id
        return true
    }

    private func release(_ b: Block, _ id: ObjectIdentifier) {
        if blocks[b] == id { blocks[b] = nil }
    }

    // MARK: - Trains

    private func composeTrain(_ g: inout RNG) -> (spec: [RailKind], passenger: Bool) {
        var out: [RailKind] = []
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
        case .coach(let v): return Vehicles.coach(v)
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
            let v = RailVehicle(holder: node, offset: off, length: vl, steam: kind.isSteam,
                                puffTimer: g.range(0, K.puffInterval))
            vehicles.append(v)
        }
        let rearBehind = off + prevLen / 2
        let piece = Piece(path: path, block: .link(l), start: 0, owned: true, link: l,
                          crossing: crossingOf(l), station: false)
        let t = Train(pieces: [piece], odo: rearAt + rearBehind, cruise: cruise, vehicles: vehicles,
                      frontAhead: frontAhead, rearBehind: rearBehind, passenger: passenger)
        blocks[.link(l)] = ObjectIdentifier(t)
        for v in vehicles {
            root.addChildNode(v.holder)
            if v.steam { steamByHolder[ObjectIdentifier(v.holder)] = v }
        }
        t.headPos = routePoint(t, t.odo)
        place(t)
        trains.append(t)
        return true
    }

    private func removeTrain(at i: Int) {
        let t = trains[i]
        let id = ObjectIdentifier(t)
        for p in t.pieces where p.owned { release(p.block, id) }
        for v in t.vehicles {
            steamByHolder[ObjectIdentifier(v.holder)] = nil
            v.holder.removeAllActions()
            v.holder.removeFromParentNode()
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
            v.holder.simdPosition = v.pos
            v.holder.simdEulerAngles = V3(0, v.yaw, 0)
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
    /// stop inside a junction. Returns false if either block is taken (unless forced).
    @discardableResult
    private func extend(_ t: Train, force: Bool) -> Bool {
        guard let last = t.pieces.last, let l = last.link else { return false }
        let h = World.linkHead(l)
        if t.exit == nil { t.exit = chooseExit(h.k, h.m, from: h.arm) }
        guard let b = t.exit else { return false }
        let id = ObjectIdentifier(t)
        let nb = Block.node(h.k, h.m)
        let nl = World.armLink(h.k, h.m, b)
        let lb = Block.link(nl)
        if !force {
            let linkFree = isFree(lb, id)
            // First come, first served: a train that has been waiting for this junction (with
            // its way out already clear) goes before trains that only just turned up.
            if let r = junctionRequests[nb], r.id != id, r.wait > t.wait { return false }
            if !(isFree(nb, id) && linkFree) {
                if t.wait > 0, junctionNextRequests[nb].map({ $0.wait < t.wait }) ?? true {
                    junctionNextRequests[nb] = (id, t.wait)
                }
                return false
            }
        }
        let ownN = take(nb, id), ownL = take(lb, id)
        let cp = World.connectorPath(h.k, h.m, from: h.arm, to: b)
        let station = !World.armExists(h.k, h.m, .south) && !World.armExists(h.k, h.m, .north)
        let jp = Piece(path: cp, block: nb, start: last.end, owned: ownN, link: nil, crossing: nil, station: station)
        let lp = Piece(path: linkPath(nl), block: lb, start: jp.end, owned: ownL, link: nl,
                       crossing: crossingOf(nl), station: false)
        t.pieces.append(jp)
        t.pieces.append(lp)
        if b == h.arm.opposite { junctionStraight += 1 } else { junctionTurn += 1 }
        t.exit = nil
        return true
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
        if front > decide { extend(t, force: false) }

        // 2. Speed limits.
        var target = t.cruise
        let lastEnd = t.pieces[t.pieces.count - 1].end
        var stop = lastEnd - K.signalGap
        if t.pieces.count != t.holdPieces { t.holdBefore = nil }      // got new blocks: decide afresh
        if let h = t.holdBefore {
            stop = min(stop, h)
        } else if let co = straddledCrossing(t, restFront: stop), front + stopDist <= co - 2.0 + 0.05 {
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
            if p.owned { release(p.block, id) }
            dropped = true
        }
        if dropped {
            let shift = t.pieces[0].start
            for k in t.pieces.indices { t.pieces[k].start -= shift }
            t.odo -= shift
            if let h = t.holdBefore { t.holdBefore = h - shift }
            t.holdPieces = t.pieces.count
        }

        // 5. Failsafes against gridlock.
        if t.speed < 0.05 && t.dwell <= 0 { t.wait += dt } else { t.wait = 0 }
        let signalHeld = t.signalStop - front < 0.3      // standing at the end of our blocks (or short of a crossing)
        if t.wait > K.repickAfter && signalHeld && repick(t) { trainRepicks += 1 }
        if t.wait > K.removeAfter && focusOK && !anyPartWithin(t, focus, vr) {
            t.remove = true
            trainRemovals += 1
            return
        }
        if t.wait > K.forceAfter && signalHeld {
            if extend(t, force: true) { trainForced += 1 }
            t.wait = 0
        }

        // 6. Nodes and steam.
        t.headPos = routePoint(t, t.odo)
        guard placeAll || (focusOK && simd_distance(t.headPos, focus) - t.length < vr + 25) else {
            for v in t.vehicles { v.burst = 0 }
            return
        }
        place(t)
        for v in t.vehicles where v.steam {
            v.puffTimer -= dt
            if v.puffTimer <= 0 {
                v.puffTimer = max(v.puffTimer + K.puffInterval * rng.range(0.85, 1.15), 0.05)
                if simd_distance(V2(v.pos.x, v.pos.z), focus) < vr { emitPuff(v, size: 1) }
            }
            if v.burst > 0 {
                v.burstTimer -= dt
                if v.burstTimer <= 0 {
                    v.burstTimer = 0.07
                    v.burst -= 1
                    emitPuff(v, size: 1.35)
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

    private func emitPuff(_ v: RailVehicle, size: Float) {
        guard puffs.count < K.maxPuffs else { return }
        let c = Layout.chimney
        let cs = cos(v.yaw), sn = sin(v.yaw)
        let p = V3(v.pos.x + c.x * cs + c.z * sn, v.pos.y + c.y, v.pos.z - c.x * sn + c.z * cs)
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { return }
        if World.railCovered(p.x, p.z) { return }       // inside a tunnel
        let node = SCNNode(geometry: puffGeometry)
        node.castsShadow = false
        node.simdPosition = p
        node.simdScale = V3(repeating: 0.45 * size)
        node.opacity = 0
        root.addChildNode(node)
        // Drift back along the track a little, plus a touch of randomness.
        let drift = -v.dir * 0.35 + V2(rng.range(-0.15, 0.15), rng.range(-0.15, 0.15))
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

    private func pickRoadKind(_ g: inout RNG) -> Int {
        let r = g.f()
        let k = r < 0.32 ? 0 : r < 0.64 ? 1 : r < 0.76 ? 2 : r < 0.88 ? 3 : 4
        return min(k, max(Vehicles.roadKinds - 1, 0))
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
        let kind = pickRoadKind(&g), variant = g.int(60)
        var len = Vehicles.roadLength(kind)
        if !len.isFinite || len <= 0 { len = 1 }
        let node = Vehicles.roadVehicle(kind, variant)
        let car = Car(holder: node, halfLen: min(max(len, 0.4), 4) / 2, cruise: g.range(1.6, 2.6),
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
        c.holder.simdPosition = V3(p.x, Layout.roadY, p.y)
        c.holder.simdEulerAngles = V3(0, atan2(d.x, d.y), 0)
    }

    private func removeCar(at i: Int) {
        let c = cars[i]
        releaseLock(c)
        c.holder.removeAllActions()
        c.holder.removeFromParentNode()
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
        let r = g.f()
        var kind = r < 0.35 ? 0 : r < 0.62 ? 1 : r < 0.72 ? 2 : 3
        kind = min(kind, max(Vehicles.boatKinds - 1, 0))
        let variant = g.int(60)
        let cargo = kind == 2
        let node = Vehicles.boat(kind, variant)
        let phase = (Double(g.range(0, 6.28)), Double(g.range(0, 6.28)), Double(g.range(0, 6.28)),
                     Double(g.range(0, 6.28)), Double(g.range(0, 6.28)))
        let boat = Boat(holder: node, pos: p, heading: g.range(-.pi, .pi),
                        speed: cargo ? g.range(0.5, 0.65) : g.range(0.5, 1.1),
                        probe: cargo ? 3.2 : 2.5, phase: phase)
        applyBoat(boat)
        root.addChildNode(node)
        boats.append(boat)
        return true
    }

    /// +1 turns towards increasing heading angle, -1 the other way: whichever side has more water.
    private func chooseSide(_ b: Boat, _ freeL: Bool, _ freeR: Bool) -> Float {
        if freeL != freeR { return freeL ? 1 : -1 }
        var sl = 0, sr = 0
        for a: Float in [0.7, 1.4, 2.1, 2.8] {
            if Self.sailable(b.pos + Self.dirv(b.heading + a) * b.probe) { sl += 1 }
            if Self.sailable(b.pos + Self.dirv(b.heading - a) * b.probe) { sr += 1 }
        }
        if sl != sr { return sl > sr ? 1 : -1 }
        return rng.chance(0.5) ? 1 : -1
    }

    private func updateBoats(_ dt: Float) {
        let t = time
        for b in boats {
            let h = b.heading
            let freeF = Self.sailable(b.pos + Self.dirv(h) * b.probe)
            let freeL = Self.sailable(b.pos + Self.dirv(h + 0.7) * b.probe)
            let freeR = Self.sailable(b.pos + Self.dirv(h - 0.7) * b.probe)
            if freeF && freeL && freeR {
                b.turnDir = 0
                let w = 0.16 * sin(t * 0.23 + b.phase.0) + 0.09 * sin(t * 0.61 + b.phase.1)
                b.heading += Float(w) * dt
            } else {
                if b.turnDir == 0 { b.turnDir = chooseSide(b, freeL, freeR) }
                b.heading += b.turnDir * (freeF ? 0.45 : 0.9) * dt
            }
            let spd = b.speed * (freeF ? 1 : 0.35)
            let next = b.pos + Self.dirv(b.heading) * spd * dt
            if Self.sailable(next) {
                b.travelled += simd_distance(next, b.pos)
                b.pos = next
            } else {
                // Never step onto land or under a bridge: stay put and keep turning.
                if b.turnDir == 0 { b.turnDir = chooseSide(b, freeL, freeR) }
                b.heading += b.turnDir * 0.45 * dt
            }
            if !b.heading.isFinite { b.heading = 0 }
            if b.heading > .pi { b.heading -= 2 * .pi } else if b.heading < -.pi { b.heading += 2 * .pi }
            applyBoat(b)
        }
    }

    private func applyBoat(_ b: Boat) {
        let t = time
        let bob = Float(0.035 * sin(t * 1.7 + b.phase.2))
        let pitch = Float(0.03 * sin(t * 1.3 + b.phase.3))
        let roll = Float(0.05 * sin(t * 1.05 + b.phase.4))
        let d = Self.dirv(b.heading)
        b.holder.simdPosition = V3(b.pos.x, World.waterY + bob, b.pos.y)
        b.holder.simdEulerAngles = V3(pitch, atan2(d.x, d.y), roll)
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
                b.holder.removeAllActions()
                b.holder.removeFromParentNode()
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
