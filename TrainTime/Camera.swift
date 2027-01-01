import Foundation
import simd

/// Where the camera is and how it sees. Overview (parallel projection) and chase
/// (perspective) are two poses of the same camera, so one can melt into the other.
struct CameraPose {
    /// The point in the middle of the screen.
    var focus: V3
    /// Compass direction in radians: 0 looks towards -z.
    var yaw: Float
    /// Downward tilt in radians.
    var pitch: Float
    /// World units from the middle to the top of the screen, measured at the focus.
    var halfHeight: Float
    /// Vertical field of view in radians. 0 means parallel projection.
    var fov: Float

    /// Fixed distance of the parallel camera; far enough to stay above everything.
    static let parallelDistance: Float = 260
    /// Narrowest perspective used when melting in or out of parallel projection.
    /// At 2 degrees the two are indistinguishable, so the switch does not show.
    private static let narrowFov: Float = 2 * .pi / 180

    var distance: Float { fov > 0 ? halfHeight / tan(fov / 2) : Self.parallelDistance }
    var forward: V3 { V3(-sin(yaw) * cos(pitch), -sin(pitch), -cos(yaw) * cos(pitch)) }
    var right: V3 { V3(cos(yaw), 0, -sin(yaw)) }
    var up: V3 { simd_cross(right, forward) }
    var position: V3 { focus - forward * distance }
    /// Rotation for a SceneKit camera node.
    var eulerAngles: V3 { V3(-pitch, yaw, 0) }

    /// Offset from the screen centre (x right, y up) in units of half the screen height,
    /// and the magnification there. Nil behind the camera.
    func project(_ p: V3) -> (at: V2, scale: Float)? {
        let d = p - position
        let depth = simd_dot(d, forward)
        guard depth > 0.1 else { return nil }
        let scale = fov > 0 ? 1 / (depth * tan(fov / 2)) : 1 / halfHeight
        return (V2(simd_dot(d, right), simd_dot(d, up)) * scale, scale)
    }

    /// Mix of an overview pose `a` and a chase pose `b`; `t` = 0 gives exactly `a`.
    static func mix(_ a: CameraPose, _ b: CameraPose, _ t: Float) -> CameraPose {
        if t <= 0 { return a }
        if t >= 1 { return b }
        func lerp(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        // Sizes and lens angles change by ratio, which looks like one steady swoop.
        return CameraPose(focus: a.focus + (b.focus - a.focus) * t,
                          yaw: lerp(a.yaw, b.yaw), pitch: lerp(a.pitch, b.pitch),
                          halfHeight: a.halfHeight * pow(b.halfHeight / a.halfHeight, t),
                          fov: narrowFov * pow(b.fov / narrowFov, t))
    }

    // MARK: Overview

    /// True isometric view of the ground at `target`; `zoom` is half the screen height.
    static let isoYaw: Float = .pi / 4
    static func overview(_ target: V2, zoom: Float) -> CameraPose {
        CameraPose(focus: V3(target.x, 0, target.y), yaw: isoYaw, pitch: 0.6154797, halfHeight: zoom, fov: 0)
    }
}

/// Smallest signed angle equivalent to `a`.
func wrapAngle(_ a: Float) -> Float { a.isFinite ? remainder(a, 2 * .pi) : 0 }

/// Rides along behind a vehicle, easing round bends and climbing over hills in the way
/// (including the hill above a train that is in a tunnel).
struct ChaseCamera {
    static let minDistance: Float = 3.2
    static let maxDistance: Float = 18
    static let defaultDistance: Float = 5
    /// How far the chase view sees before the haze hides everything.
    static let sight: Float = 46
    /// Vehicles further than this from the followed one are half lost in the haze.
    static let tapReach: Float = 30
    /// Aircraft stand out against the sky until the haze is about four fifths.
    static let flyerReach: Float = 42
    private static let fov: Float = 50 * .pi / 180
    private static let restPitch: Float = 0.33
    /// As flat as the viewer can drag the view, where no hill is in the way.
    private static let flattestPitch: Float = 0.12
    /// Rides a little to one side, to show the length of the vehicle and not just its back.
    private static let sideYaw: Float = 0.42
    private static let steepestPitch: Float = 1.35
    /// The camera and its line of sight stay this far above the ground.
    private static let clearance: Float = 0.9

    private(set) var pose: CameraPose
    /// Gap to a newly picked vehicle; fades away so the camera flies over to it.
    private var catchUp = V3(0, 0, 0)
    /// Looks a little ahead of the vehicle.
    private var lead: V2
    private static let leadDistance: Float = 0.8
    private var lift: Float = 0
    private var pitch: Float = restPitch
    private var wantLift: Float = 0
    private var wantPitch: Float = restPitch
    /// How flat the viewer can drag the view here without a hill blocking it.
    private var floorPitch: Float = flattestPitch
    private var wantFloorPitch: Float = flattestPitch
    private var probeTimer: Float = 0

    /// Starts behind a vehicle seen from the overview.
    init(at p: V3, heading: V2) {
        let yaw = CameraPose.isoYaw + wrapAngle(Self.yaw(behind: heading) - CameraPose.isoYaw)
        pose = CameraPose(focus: p, yaw: yaw, pitch: Self.restPitch,
                          halfHeight: Self.defaultDistance * tan(Self.fov / 2), fov: Self.fov)
        followed = p
        lead = heading * Self.leadDistance
    }

    private var baseYaw: Float { pose.yaw - lastOrbit.x }
    private var lastOrbit = V2(0, 0)
    private var followed: V3

    private static func yaw(behind heading: V2) -> Float { atan2(-heading.x, -heading.y) + sideYaw }

    /// Moves on to another vehicle at `p`.
    mutating func switchTo(_ p: V3) {
        catchUp += followed - p
        followed = p
    }

    /// Keeps the turn back to the overview under half a circle however often we circled.
    mutating func unwind() {
        pose.yaw = CameraPose.isoYaw + wrapAngle(pose.yaw - CameraPose.isoYaw)
    }

    /// `orbit` is how far the viewer has dragged the camera round (x) and up (y), in radians.
    mutating func update(dt: Float, p: V3, heading: V2, distance: Float, orbit: V2) {
        guard p.x.isFinite, p.y.isFinite, p.z.isFinite, heading.x.isFinite, heading.y.isFinite else { return }
        followed = p
        catchUp *= exp(-3 * dt)
        var yaw = baseYaw
        yaw += wrapAngle(Self.yaw(behind: heading) - yaw) * (1 - exp(-2.4 * dt))
        yaw += orbit.x
        lastOrbit = orbit

        probeTimer -= dt
        if probeTimer <= 0 {
            probeTimer = 0.15
            probe(p, yaw: yaw, distance: distance)
        }
        let ease = 1 - exp(-3 * dt)
        lead += (heading * Self.leadDistance - lead) * ease
        lift += (wantLift - lift) * ease
        pitch += (wantPitch - pitch) * ease
        floorPitch += (wantFloorPitch - floorPitch) * ease

        pose.focus = p + catchUp + V3(lead.x, 0.7 + lift, lead.y)
        pose.yaw = yaw
        pose.pitch = min(max(pitch + orbit.y, floorPitch), Self.steepestPitch)
        pose.halfHeight = distance * tan(Self.fov / 2)
    }

    private static func ground(_ x: Float, _ z: Float) -> Float {
        Float(max(World.tile(floor(x) + 0.5, floor(z) + 0.5).level, 0)) * World.step
    }

    /// Finds a view that no hill blocks, and how much flatter it can get before one does.
    private mutating func probe(_ p: V3, yaw: Float, distance: Float) {
        wantLift = max(0, Self.ground(p.x, p.z) - p.y)
        let eye = V3(p.x + lead.x, p.y + 0.7 + wantLift, p.z + lead.y)      // where the camera looks
        let back = V2(sin(yaw), cos(yaw))
        func isClear(_ pitch: Float) -> Bool {
            for t: Float in [0.35, 0.7, 1] {
                let r = distance * t
                let y = eye.y + r * sin(pitch), h = r * cos(pitch)
                if y < Self.ground(eye.x + back.x * h, eye.z + back.y * h) + Self.clearance * t { return false }
            }
            return true
        }
        wantPitch = Self.restPitch
        while wantPitch < Self.steepestPitch && !isClear(wantPitch) { wantPitch += 0.15 }
        wantPitch = min(wantPitch, Self.steepestPitch)
        wantFloorPitch = wantPitch
        while wantFloorPitch > Self.flattestPitch {
            let flatter = max(wantFloorPitch - 0.07, Self.flattestPitch)
            guard isClear(flatter) else { break }
            wantFloorPitch = flatter
        }
    }
}
