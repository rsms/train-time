import UIKit
import SceneKit
import simd

/// Hosts the SceneKit view: isometric camera, pan / pinch / tap, and streaming of
/// world regions in and out around wherever the camera is looking.
final class GameViewController: UIViewController, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
    private let scnView = SCNView()
    private let scene = SCNScene()
    private let rig = SCNNode()          // sits on the ground at the point the camera looks at
    private let cameraNode = SCNNode()
    private let sunNode = SCNNode()
    private let worldRoot = SCNNode()
    private var sim: Simulation!

    // Camera state. Written by gestures (main thread), read by the render thread.
    private let lock = NSLock()
    private var target = V2(24, 24)
    private var zoom: Float = 13         // orthographic scale = half the screen height in world units
    private var velocity = V2(0, 0)
    private var glideTo: V2?
    private var touching = false
    private var viewSize = CGSize(width: 1376, height: 1032)
    private var pokes: [SCNNode] = []

    private static let minZoom: Float = 5
    private static let maxZoom: Float = 28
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

    static let categoryScenery = 4       // static scenery is excluded from tap hit-tests

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    // MARK: Setup

    override func viewDidLoad() {
        super.viewDidLoad()
        let waterColor = UIColor(red: 0.40, green: 0.80, blue: 0.86, alpha: 1)
        view.backgroundColor = waterColor

        scnView.frame = view.bounds
        scnView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scnView.scene = scene
        scnView.backgroundColor = waterColor
        scnView.antialiasingMode = .multisampling4X
        scnView.preferredFramesPerSecond = 60
        scnView.isMultipleTouchEnabled = true
        view.addSubview(scnView)
        scene.background.contents = waterColor

        // Camera: orthographic, true isometric (yaw 45°, pitch -35.264°).
        let cam = SCNCamera()
        cam.usesOrthographicProjection = true
        cam.orthographicScale = Double(zoom)
        cam.zNear = 1
        cam.zFar = 600
        cameraNode.camera = cam
        cameraNode.simdPosition = simd_normalize(V3(1, 1, 1)) * 260
        cameraNode.eulerAngles = SCNVector3(-0.6154797, Float.pi / 4, 0)
        rig.addChildNode(cameraNode)
        scene.rootNode.addChildNode(rig)
        scnView.pointOfView = cameraNode

        // Light: cool ambient + warm sun from the upper left with soft shadows.
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 430
        ambient.color = UIColor(red: 0.90, green: 0.93, blue: 1.0, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        let sun = SCNLight()
        sun.type = .directional
        sun.intensity = 730
        sun.color = UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowColor = UIColor(red: 0.12, green: 0.16, blue: 0.32, alpha: 0.42)
        sun.shadowRadius = 2.5
        sun.shadowSampleCount = 12
        sun.shadowMapSize = CGSize(width: 4096, height: 4096)
        sun.automaticallyAdjustsShadowProjection = false
        sun.orthographicScale = 40
        sun.zNear = 1
        sun.zFar = 500
        sun.shadowBias = 2
        sunNode.light = sun
        let sunDir = simd_normalize(V3(0.25, -1.2, -0.88))
        sunNode.simdPosition = -sunDir * 220
        sunNode.simdOrientation = simd_quatf(from: V3(0, 0, -1), to: sunDir)
        rig.addChildNode(sunNode)

        // Water: one big matte plane that follows the camera.
        let plane = SCNPlane(width: 700, height: 700)
        let wm = SCNMaterial()
        wm.lightingModel = .lambert
        wm.diffuse.contents = UIColor(red: 0.36, green: 0.78, blue: 0.85, alpha: 1)
        plane.materials = [wm]
        let water = SCNNode(geometry: plane)
        water.eulerAngles.x = -.pi / 2
        water.position.y = World.waterY
        water.castsShadow = false
        water.categoryBitMask = GameViewController.categoryScenery
        rig.addChildNode(water)

        scene.rootNode.addChildNode(worldRoot)
        sim = Simulation(root: worldRoot)

        target = GameViewController.pickStart()
        rig.simdPosition = V3(target.x, 0, target.y)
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
        let h = viewSize.height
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
        let c = CGPoint(x: loc.x - viewSize.width / 2, y: loc.y - viewSize.height / 2)
        let anchor = target + groundOffset(c, zoom: zoom, viewHeight: viewSize.height)
        zoom = min(max(zoom / s, GameViewController.minZoom), GameViewController.maxZoom)
        target = anchor - groundOffset(c, zoom: zoom, viewHeight: viewSize.height)   // keep the pinched spot under the fingers
        glideTo = nil
    }

    @objc private func onTap(_ g: UITapGestureRecognizer) {
        let loc = g.location(in: scnView)
        // Little fingers are imprecise: look for a vehicle in a small neighbourhood around the tap.
        let opts: [SCNHitTestOption: Any] = [
            .searchMode: SCNHitTestSearchMode.all.rawValue,   // see through steam puffs
            .categoryBitMask: 1,
        ]
        var offsets = [CGPoint.zero]
        for ring in [16, 32] as [CGFloat] {
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4
                offsets.append(CGPoint(x: cos(a) * ring, y: sin(a) * ring))
            }
        }
        for o in offsets {
            let hits = scnView.hitTest(CGPoint(x: loc.x + o.x, y: loc.y + o.y), options: opts)
            if let n = hits.first(where: { $0.node.name == Layout.vehicleNodeName })?.node {
                lock.lock(); pokes.append(n); lock.unlock()
                return
            }
        }
        // Tapped the landscape: glide over there.
        lock.lock()
        let c = CGPoint(x: loc.x - viewSize.width / 2, y: loc.y - viewSize.height / 2)
        glideTo = target + groundOffset(c, zoom: zoom, viewHeight: viewSize.height)
        velocity = V2(0, 0)
        lock.unlock()
    }

    // MARK: Frame update (render thread)

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        let dt = Float(min(max(time - lastTime, 0), 0.05))
        lastTime = time

        lock.lock()
        if !touching {
            if let g = glideTo {
                let d = g - target
                target += d * min(1, dt * 5)
                if simd_length(d) < 0.02 { glideTo = nil }
            } else if simd_length_squared(velocity) > 1e-4 {
                target += velocity * dt
                velocity *= exp(-3.2 * dt)
            }
        }
        let tgt = target, z = zoom, size = viewSize
        let poked = pokes
        pokes.removeAll()
        lock.unlock()

        rig.simdPosition = V3(tgt.x, 0, tgt.y)
        cameraNode.camera?.orthographicScale = Double(z)
        let radius = viewRadius(zoom: z, size: size)
        sunNode.light?.orthographicScale = Double(radius * 1.15)

        attachBuiltRegions(focus: tgt, radius: radius)
        streamTimer += dt
        if streamTimer > 0.15 {
            streamTimer = 0
            streamRegions(focus: tgt, radius: radius)
        }

        for n in poked { sim.poke(n) }
        sim.update(dt: dt, focus: tgt, viewRadius: radius)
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
            d.node.enumerateHierarchy { n, _ in n.categoryBitMask = GameViewController.categoryScenery }
            worldRoot.addChildNode(d.node)
            loaded[k] = d
            sim.addRegion(d)
        }
    }
}
