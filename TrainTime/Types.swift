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
    /// Part of `node`: things too small to see from high up. Hidden when zoomed far out.
    let detail = SCNNode()
    /// Level crossings of the railway links this region owns (its east link and its north link).
    var crossings: [Crossing] = []
    /// Vehicles that belong to the scenery.
    var rides: [ModelRide] = []
    /// Open-water points where boats may start.
    var boatSpawns: [V2] = []
    /// Existing road edges owned by this region: its west edge V(rx,rz) and south edge H(rx,rz).
    var roadEdges: [EdgeKey] = []

    init(rx: Int, rz: Int) {
        self.rx = rx; self.rz = rz
        node.addChildNode(detail)
    }
}

/// Anything that moves and can be ridden along with in the chase view.
protocol Vehicle: AnyObject {
    var position: V3 { get }
    /// Unit ground direction (x, z) of travel.
    var heading: V2 { get }
    /// Rough radius, for tapping.
    var size: Float { get }
    /// True once the vehicle has been taken out of the world.
    var gone: Bool { get }
}

/// A vehicle that is part of the scenery: parked, or going round on a ride of its own.
final class ModelRide: Vehicle {
    private let node: SCNNode
    let size: Float
    var gone = false
    init(node: SCNNode, size: Float) { self.node = node; self.size = size }

    // The presentation node is where SceneKit's actions have moved the model to.
    var position: V3 { node.presentation.simdWorldPosition }
    var heading: V2 {
        let f = node.presentation.simdWorldTransform.columns.2      // local +z
        let d = V2(f.x, f.z), l = simd_length(d)
        return l > 1e-4 ? d / l : V2(0, 1)
    }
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
}
