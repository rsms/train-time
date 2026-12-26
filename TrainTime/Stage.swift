import SceneKit
import simd

/// The scene around the world itself: camera, sun, water and haze.
/// Everything here follows the camera; call `apply` once per frame.
final class Stage {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// Regions and vehicles go in here, in world coordinates.
    let worldRoot = SCNNode()
    private let camera = SCNCamera()
    private let sunNode = SCNNode()
    private let sun = SCNLight()
    private let water: SCNNode
    /// Puffy clouds, seen only in the chase view: from above they would hide the world.
    private let clouds: [(node: SCNNode, home: V2)]
    /// Clouds repeat every this many tiles, beyond the haze on either side.
    private static let cloudSpan: Float = 76

    static let sky = UIColor(red: 0.72, green: 0.90, blue: 0.97, alpha: 1)
    private static let sunDir = simd_normalize(V3(0.25, -1.2, -0.88))
    /// Side of the shadow map in texels. The map is redrawn every frame, so size costs battery.
    private static let shadowTexels: Float = 2048

    init() {
        scene.background.contents = Stage.sky
        camera.usesOrthographicProjection = true
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)

        // Light: cool ambient + warm sun from the upper left with soft shadows.
        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 430
        ambient.color = UIColor(red: 0.90, green: 0.93, blue: 1.0, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        sun.type = .directional
        sun.intensity = 730
        sun.color = UIColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
        sun.castsShadow = true
        sun.shadowMode = .forward
        sun.shadowColor = UIColor(red: 0.12, green: 0.16, blue: 0.32, alpha: 0.42)
        sun.shadowRadius = 1.5
        sun.shadowSampleCount = 4
        sun.shadowMapSize = CGSize(width: CGFloat(Stage.shadowTexels), height: CGFloat(Stage.shadowTexels))
        sun.automaticallyAdjustsShadowProjection = false
        sun.zNear = 1
        sun.zFar = 500
        sun.shadowBias = 2
        sunNode.light = sun
        sunNode.simdOrientation = simd_quatf(from: V3(0, 0, -1), to: Stage.sunDir)
        scene.rootNode.addChildNode(sunNode)

        // Water: one big matte plane that follows the camera.
        let plane = SCNPlane(width: 700, height: 700)
        let wm = SCNMaterial()
        wm.lightingModel = .lambert
        wm.diffuse.contents = UIColor(red: 0.36, green: 0.78, blue: 0.85, alpha: 1)
        plane.materials = [wm]
        water = SCNNode(geometry: plane)
        water.eulerAngles.x = -.pi / 2
        water.castsShadow = false
        scene.rootNode.addChildNode(water)

        clouds = Stage.makeClouds()
        for c in clouds { scene.rootNode.addChildNode(c.node) }

        scene.fogColor = Stage.sky
        scene.fogDensityExponent = 1.5
        scene.rootNode.addChildNode(worldRoot)
    }

    private static func makeClouds() -> [(node: SCNNode, home: V2)] {
        let bright = SCNMaterial()          // glows a little, or the undersides turn storm grey
        bright.lightingModel = .lambert
        bright.diffuse.contents = UIColor(white: 0.6, alpha: 1)
        bright.emission.contents = UIColor(white: 0.86, alpha: 1)
        let shapes = (0..<3).map { k -> SCNGeometry in
            let mb = MeshBuilder()
            for i in 0..<(4 + k) {
                let f = Float(i), r = 0.75 + 0.35 * sin(f * 2.3 + Float(k))
                mb.ball(V3(f * 0.95 - 2, 0.25 * r, 0.4 * sin(f * 1.7)), r, V3(1, 1, 1), segs: 10)
            }
            let g = mb.geometry()
            g.materials = [bright]
            return g
        }
        return (0..<16).map { i in
            let n = SCNNode(geometry: shapes[i % shapes.count])
            n.castsShadow = false
            n.isHidden = true
            let cell = cloudSpan / 4
            let home = V2((Float(i % 4) + rand01(i, 1, 5)) * cell, (Float(i / 4) + rand01(i, 2, 5)) * cell)
            n.simdPosition.y = 6 + 4 * rand01(i, 3, 5)
            n.simdEulerAngles.y = rand01(i, 4, 5) * 6.28
            return (n, home)
        }
    }

    /// `chase` is 0 in the overview and 1 in the chase view; `radius` is how far one can see.
    func apply(_ pose: CameraPose, chase: Float, radius: Float) {
        let d = pose.distance
        cameraNode.simdPosition = pose.position
        cameraNode.simdEulerAngles = pose.eulerAngles
        camera.usesOrthographicProjection = pose.fov == 0
        if pose.fov == 0 { camera.orthographicScale = Double(pose.halfHeight) }
        else { camera.fieldOfView = CGFloat(pose.fov * 180 / .pi) }
        // The near plane hugs the camera in the chase view and backs off with distance for precision.
        camera.zNear = Double(max(0.2, d - 100))
        camera.zFar = Double(d + 200)
        water.simdPosition = V3(pose.focus.x, World.waterY, pose.focus.z)

        for c in clouds {
            c.node.isHidden = chase < 0.6
            if c.node.isHidden { continue }
            // The copy of this cloud nearest to the camera.
            let off = c.home - V2(pose.focus.x, pose.focus.z)
            let near = V2(remainder(off.x, Stage.cloudSpan), remainder(off.y, Stage.cloudSpan))
            c.node.simdPosition = V3(pose.focus.x + near.x, c.node.simdPosition.y, pose.focus.z + near.y)
            // Shrinks away rather than block the view of what we follow.
            c.node.simdScale = V3(repeating: max(0.01, smooth01((simd_length(near) - 14) / 10)))
        }

        // Haze hides where the loaded world ends. It stays switched on (out of sight) in the
        // overview: toggling it would make SceneKit rebuild its shaders mid-swoop.
        let beyond = d + (1 - chase) * 300
        scene.fogStartDistance = CGFloat(beyond + ChaseCamera.sight * 0.3)
        scene.fogEndDistance = CGFloat(beyond + ChaseCamera.sight)

        // Shadows: all that is visible in the overview, only the nearer part in the chase view.
        let half = radius * 1.05 + (22 - radius * 1.05) * chase
        let ahead = V3(pose.forward.x, 0, pose.forward.z) * (15 * chase)
        sun.orthographicScale = Double(half)
        // Move the shadow map in whole texels so that shadow edges do not crawl.
        let texel = 2 * half / Stage.shadowTexels
        let sx = sunNode.simdWorldRight, sy = sunNode.simdWorldUp
        let c = V3(pose.focus.x, 0, pose.focus.z) + ahead
        let u = (simd_dot(c, sx) / texel).rounded() * texel, v = (simd_dot(c, sy) / texel).rounded() * texel
        sunNode.simdPosition = sx * u + sy * v + Stage.sunDir * (simd_dot(c, Stage.sunDir) - 220)
    }
}
