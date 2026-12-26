import UIKit
import SceneKit
import simd

/// Hosts the SceneKit view: overview camera with pan / pinch / tap, the chase view behind a
/// tapped vehicle, and streaming of world regions in and out around the camera.
final class GameViewController: UIViewController, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
    private let scnView = SCNView()
    private let stage = Stage()
    private var sim: Simulation!

    // Camera controls. Written by gestures (main thread), read by the render thread.
    private let lock = NSLock()
    private var target = V2(24, 24)
    private var zoom: Float = 13         // half the screen height in world units
    private var velocity = V2(0, 0)
    private var glideTo: V2?
    private var touching = false
    private var viewSize = CGSize(width: 1376, height: 1032)
    private var tap: CGPoint?
    /// True while riding along with a vehicle: drags look around and pinches move closer.
    private var chasing = false
    private var chaseDistance = ChaseCamera.defaultDistance
    private var orbit = V2(0, 0)
    /// Seconds since the last gesture.
    private var untouched: Float = 0
    /// Rides end after this long without a touch: an aircraft would otherwise carry the camera
    /// off for hours, to where coordinates get too coarse to draw smoothly.
    private static let longestRide: Float = 600

    // Chase state. Render thread only.
    private var ride: Vehicle?
    private var chase: ChaseCamera?
    /// 0 in the overview, 1 in the chase view.
    private var chaseBlend: Float = 0
    private static let swoopTime: Float = 1.5

    // Frame rate. Traffic is slow enough to look smooth at 30 fps, which halves the work and
    // saves the battery; anything the child's fingers or the camera swoop move gets 60.
    private static let idleFPS = 30
    private static let activeFPS = 60
    private var activeTimer: Float = 0
    private var fps = idleFPS

    private static let minZoom: Float = 5
    private static let maxZoom: Float = 28
    /// Zoomed out beyond this, flowers and other tiny things are too small to see.
    private static let detailZoom: Float = 19
    // Ground directions of screen-right and screen-up for the fixed isometric view.
    private static let right = V2(0.70710678, -0.70710678)
    private static let up = V2(-0.70710678, -0.70710678)
    private static let groundStretch: Float = 1.7320508   // 1 / sin(35.264°)

    // Region streaming.
    private struct Key: Hashable { let x: Int; let z: Int }
    private var loaded: [Key: RegionData] = [:]
    private var pending: Set<Key> = []
    private var inbox: [RegionData] = []
    private let inboxLock = NSLock()
    private let buildQueue = DispatchQueue(label: "traintime.regions", qos: .userInitiated, attributes: .concurrent)
    private var lastTime: TimeInterval = 0
    private var streamTimer: Float = 1
    private var showDetail = true

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Stage.sky

        scnView.frame = view.bounds
        scnView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scnView.scene = stage.scene
        scnView.backgroundColor = Stage.sky
        scnView.antialiasingMode = .multisampling4X
        scnView.preferredFramesPerSecond = fps
        scnView.isMultipleTouchEnabled = true
        scnView.pointOfView = stage.cameraNode
        view.addSubview(scnView)

        sim = Simulation(root: stage.worldRoot)
        target = GameViewController.pickStart()
        preloadAroundStart()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(onPan(_:)))
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(onPinch(_:)))
        pinch.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(onTap(_:)))
        tap.delegate = self
        for g in [pan, pinch, tap] as [UIGestureRecognizer] { scnView.addGestureRecognizer(g) }

        scnView.delegate = self
        scnView.rendersContinuously = true
        scnView.isPlaying = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIApplication.shared.isIdleTimerDisabled = true   // kiosk: never dim or sleep
        MainThreadWatchdog.shared.start()                  // kiosk: restart if input ever freezes
        #if DEBUG
        // Test hook for the watchdog: block the main thread on purpose.
        if ProcessInfo.processInfo.environment["TRAINTIME_HANG_TEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { Thread.sleep(forTimeInterval: 120) }
        }
        #endif
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        lock.lock(); viewSize = view.bounds.size; lock.unlock()
    }

    /// Start somewhere interesting: on the nearest railway junction to the origin that is on land.
    private static func pickStart() -> V2 {
        for ring in 0...4 {
            for rz in -ring...ring {
                for rx in -ring...ring where max(abs(rx), abs(rz)) == ring {
                    let c = World.railNode(rx, rz)
                    if !World.isWater(c.x, c.y) && World.connectors(rx, rz).count >= 2 { return c }
                }
            }
        }
        return V2(24, 24)
    }

    // MARK: Camera maths

    /// World-ground offset of a screen point given relative to the screen centre (points, y down).
    private func groundOffset(_ p: CGPoint, zoom z: Float, viewHeight: CGFloat) -> V2 {
        let upp = 2 * z / Float(max(viewHeight, 1))
        return GameViewController.right * (Float(p.x) * upp)
            - GameViewController.up * (Float(p.y) * upp * GameViewController.groundStretch)
    }

    private func viewRadius(zoom z: Float, size: CGSize) -> Float {
        let aspect = Float(size.width / max(size.height, 1))
        let hx = z * aspect, hz = z * GameViewController.groundStretch
        return (hx * hx + hz * hz).squareRoot() + 4
    }

    // MARK: Gestures

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    @objc private func onPan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: scnView)
        g.setTranslation(.zero, in: scnView)
        lock.lock(); defer { lock.unlock() }
        untouched = 0
        let h = viewSize.height
        if chasing {
            touching = g.state == .began || g.state == .changed
            orbit.x -= Float(t.x / max(viewSize.width, 1)) * .pi
            orbit.y = min(max(orbit.y + Float(t.y / max(h, 1)) * 1.5, -0.4), 1.1)
            return
        }
        switch g.state {
        case .began, .changed:
            touching = true
            glideTo = nil
            velocity = V2(0, 0)
            target -= groundOffset(t, zoom: zoom, viewHeight: h)
        case .ended:
            touching = false
            let v = g.velocity(in: scnView)
            var vel = -groundOffset(v, zoom: zoom, viewHeight: h)
            let speed = simd_length(vel), maxSpeed = zoom * 6
            if speed > maxSpeed { vel *= maxSpeed / speed }
            velocity = vel
        default:
            touching = false
        }
    }

    @objc private func onPinch(_ g: UIPinchGestureRecognizer) {
        guard g.state == .began || g.state == .changed else { return }
        let s = Float(g.scale)
        g.scale = 1
        guard s.isFinite, s > 0.01 else { return }
        let loc = g.location(in: scnView)
        lock.lock(); defer { lock.unlock() }
        untouched = 0
        if chasing {
            chaseDistance = min(max(chaseDistance / s, ChaseCamera.minDistance), ChaseCamera.maxDistance)
            return
        }
        let c = CGPoint(x: loc.x - viewSize.width / 2, y: loc.y - viewSize.height / 2)
        let anchor = target + groundOffset(c, zoom: zoom, viewHeight: viewSize.height)
        zoom = min(max(zoom / s, GameViewController.minZoom), GameViewController.maxZoom)
        target = anchor - groundOffset(c, zoom: zoom, viewHeight: viewSize.height)   // keep the pinched spot under the fingers
        glideTo = nil
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let loc = g.location(in: scnView)
        lock.lock(); tap = loc; untouched = 0; lock.unlock()        // the render thread knows where the vehicles are
    }

    // MARK: Frame update (render thread)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = Float(min(max(time - lastTime, 0), 0.05))
        lastTime = time

        lock.lock()
        let size = viewSize
        if let p = tap {
            tap = nil
            handleTap(p, size)
        }
        untouched = touching ? 0 : untouched + dt
        if let v = ride, v.gone || untouched > GameViewController.longestRide { ride = nil }
        chasing = ride != nil
        if let v = ride {
            target = V2(v.position.x, v.position.z)      // where the overview returns to
            glideTo = nil
            velocity = V2(0, 0)
            if !touching { orbit *= exp(-0.7 * dt) }     // drift back to looking ahead
        } else if !touching {
            if let g = glideTo {
                let d = g - target
                target += d * min(1, dt * 5)
                if simd_length(d) < 0.02 { glideTo = nil }
            } else if simd_length_squared(velocity) > 1e-4 {
                target += velocity * dt
                velocity *= exp(-3.2 * dt)
            }
        }
        let tgt = target, z = zoom, distance = chaseDistance, look = orbit
        let moving = untouched < 0.1 || glideTo != nil || simd_length_squared(velocity) > 1e-4
        lock.unlock()

        let pose = updateCamera(dt, tgt, z, distance, look)
        let focus = V2(pose.focus.x, pose.focus.z)
        let blend = smoothBlend
        let wide = viewRadius(zoom: z, size: size)
        let radius = wide + (ChaseCamera.sight - wide) * blend
        stage.apply(pose, chase: blend, radius: radius)
        updateFrameRate(dt, moving: moving || (chaseBlend > 0 && chaseBlend < 1))

        attachBuiltRegions(focus: focus, radius: radius)
        streamTimer += dt
        if streamTimer > 0.15 {
            streamTimer = 0
            streamRegions(focus: focus, radius: radius)
        }
        let detail = z < GameViewController.detailZoom || chaseBlend > 0
        if detail != showDetail {
            showDetail = detail
            for d in loaded.values { d.detail.isHidden = !detail }
        }
        sim.update(dt: dt, focus: focus, viewRadius: radius)
    }

    /// A tap on a vehicle rides along with it. Any other tap leaves the ride, or glides there.
    /// Called with `lock` held.
    private func handleTap(_ p: CGPoint, _ size: CGSize) {
        let half = Float(max(size.height, 1)) / 2
        let c = CGPoint(x: p.x - size.width / 2, y: p.y - size.height / 2)
        let wide = viewRadius(zoom: zoom, size: size)
        let reach = wide + (ChaseCamera.tapReach - wide) * smoothBlend
        if let v = sim.vehicle(at: V2(Float(c.x), -Float(c.y)) / half, slop: 44 / half, reach: reach, seenFrom: currentPose) {
            if chaseBlend == 0 {
                orbit = V2(0, 0)
                chaseDistance = ChaseCamera.defaultDistance
                chase = ChaseCamera(at: v.position, heading: v.heading)
            } else {
                chase?.switchTo(v.position)
            }
            ride = v
        } else if ride != nil {
            ride = nil
        } else {
            glideTo = target + groundOffset(c, zoom: zoom, viewHeight: size.height)
            velocity = V2(0, 0)
        }
    }

    private var currentPose = CameraPose.overview(V2(0, 0), zoom: 13)
    private var smoothBlend: Float { chaseBlend * chaseBlend * (3 - 2 * chaseBlend) }

    private func updateCamera(_ dt: Float, _ target: V2, _ zoom: Float, _ distance: Float, _ look: V2) -> CameraPose {
        let step = dt / GameViewController.swoopTime
        if let v = ride {
            chase?.update(dt: dt, p: v.position, heading: v.heading, distance: distance, orbit: look)
            chaseBlend = min(1, chaseBlend + step)
        } else if chaseBlend > 0 {
            if chaseBlend == 1 { chase?.unwind() }
            chaseBlend = max(0, chaseBlend - step)
        }
        if ride == nil && chaseBlend == 0 { chase = nil }
        let overview = CameraPose.overview(target, zoom: zoom)
        currentPose = chase.map { CameraPose.mix(overview, $0.pose, smoothBlend) } ?? overview
        return currentPose
    }

    private func updateFrameRate(_ dt: Float, moving: Bool) {
        activeTimer = moving ? 0.5 : max(0, activeTimer - dt)
        let want = activeTimer > 0 ? GameViewController.activeFPS : GameViewController.idleFPS
        guard want != fps else { return }
        fps = want
        DispatchQueue.main.async { [scnView] in scnView.preferredFramesPerSecond = want }
    }

    // MARK: Region streaming

    /// Distance from `p` to the square of region `k` (0 inside).
    private func regionDistance(_ k: Key, _ p: V2) -> Float {
        let x0 = Float(k.x) * World.Rf, z0 = Float(k.z) * World.Rf
        let dx = max(max(x0 - p.x, 0), p.x - (x0 + World.Rf))
        let dz = max(max(z0 - p.y, 0), p.y - (z0 + World.Rf))
        return (dx * dx + dz * dz).squareRoot()
    }

    private func keysNear(_ p: V2, _ reach: Float) -> [Key] {
        let x0 = Int(floor((p.x - reach) / World.Rf)), x1 = Int(floor((p.x + reach) / World.Rf))
        let z0 = Int(floor((p.y - reach) / World.Rf)), z1 = Int(floor((p.y + reach) / World.Rf))
        var out: [Key] = []
        for z in z0...z1 { for x in x0...x1 {
            let k = Key(x: x, z: z)
            if regionDistance(k, p) <= reach { out.append(k) }
        } }
        return out.sorted { regionDistance($0, p) < regionDistance($1, p) }
    }

    /// Build what is on screen at launch before the first frame, so the world is there immediately.
    private func preloadAroundStart() {
        let keys = keysNear(target, viewRadius(zoom: zoom, size: viewSize) + 6)
        var built = [RegionData?](repeating: nil, count: keys.count)
        let l = NSLock()
        DispatchQueue.concurrentPerform(iterations: keys.count) { i in
            let d = RegionBuilder.build(rx: keys[i].x, rz: keys[i].z)
            l.lock(); built[i] = d; l.unlock()
        }
        for k in keys { pending.insert(k) }
        inboxLock.lock(); inbox.append(contentsOf: built.compactMap { $0 }); inboxLock.unlock()
    }

    private func streamRegions(focus: V2, radius: Float) {
        // Unload far regions.
        let dropAt = radius + 70
        for (k, d) in loaded where regionDistance(k, focus) > dropAt {
            d.node.removeFromParentNode()
            sim.removeRegion(rx: k.x, rz: k.z)
            loaded[k] = nil
        }
        // Request missing nearby regions, nearest first.
        for k in keysNear(focus, radius + 18) where loaded[k] == nil && !pending.contains(k) {
            pending.insert(k)
            buildQueue.async { [weak self] in
                let d = RegionBuilder.build(rx: k.x, rz: k.z)
                guard let self else { return }
                self.inboxLock.lock(); self.inbox.append(d); self.inboxLock.unlock()
            }
        }
    }

    private func attachBuiltRegions(focus: V2, radius: Float) {
        inboxLock.lock()
        // First frame: take everything. Afterwards at most two per frame to keep panning smooth.
        let take = loaded.isEmpty ? inbox.count : min(inbox.count, 2)
        let ready = Array(inbox.prefix(take))
        inbox.removeFirst(take)
        inboxLock.unlock()

        for d in ready {
            let k = Key(x: d.rx, z: d.rz)
            pending.remove(k)
            if loaded[k] != nil || regionDistance(k, focus) > radius + 70 { continue }
            d.detail.isHidden = !showDetail
            stage.worldRoot.addChildNode(d.node)
            loaded[k] = d
            sim.addRegion(d)
        }
    }
}
