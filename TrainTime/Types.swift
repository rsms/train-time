import SceneKit
import simd

/// Identifies one road segment on the region lattice (see World: V(k,m) / H(k,m)).
struct EdgeKey: Hashable {
    let vertical: Bool
    let k: Int
    let m: Int
}

/// Everything generated for one region. Built off the main thread by RegionBuilder,
/// then handed to the scene (node) and the simulation (paths and spawn points).
final class RegionData {
    let rx: Int
    let rz: Int
    /// Static scenery in world coordinates (the node itself stays at the origin).
    let node = SCNNode()
    /// Level crossings of the railway links this region owns (its east link and its north link).
    var crossings: [Crossing] = []
    /// Open-water points where boats may start.
    var boatSpawns: [V2] = []
    /// Existing road edges owned by this region: its west edge V(rx,rz) and south edge H(rx,rz).
    var roadEdges: [EdgeKey] = []

    init(rx: Int, rz: Int) { self.rx = rx; self.rz = rz }
}

/// Shared measurements so scenery, vehicles and simulation agree with each other.
enum Layout {
    // Roads
    static let roadWidth: Float = 1.1
    /// Top of the road surface; road vehicles have their y = 0 here.
    static var roadY: Float { World.infraY + 0.03 }
    /// Sideways distance from road centreline to the middle of a lane (drive on the right).
    static let lane: Float = 0.27

    // Rails
    static let ballastWidth: Float = 1.0
    static var ballastY: Float { World.infraY + 0.05 }
    /// Top of the rails; rail vehicles have their y = 0 here.
    static var railTopY: Float { World.infraY + 0.13 }
    /// Half the track gauge: rails and wheels sit at x = ±gauge.
    static let gauge: Float = 0.2
    /// Overall lengths (buffer to buffer) and the gap between coupled vehicles.
    static let locoLength: Float = 1.6
    static let carLength: Float = 1.25
    static let coupling: Float = 0.1
    /// Level crossings: cars stop, and the gates stand, this far from the rail centreline along the road.
    static let crossingStop: Float = 1.3
    /// Where steam comes out, in steam-locomotive local space (forward is +z).
    static let chimney = V3(0, 0.86, 0.5)

    /// Name of the geometry-carrying child node of every vehicle (used for tap hit-testing).
    static let vehicleNodeName = "vehicle"
}
