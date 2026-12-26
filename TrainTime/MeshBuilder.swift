import Metal
import SceneKit
import simd

/// sRGB hex → linear RGB (SceneKit renders in linear space; vertex colours are taken as linear).
func rgb(_ hex: UInt32) -> V3 {
    let r = Float((hex >> 16) & 255) / 255, g = Float((hex >> 8) & 255) / 255, b = Float(hex & 255) / 255
    return V3(pow(r, 2.2), pow(g, 2.2), pow(b, 2.2))
}

/// Accumulates coloured triangles and turns them into SCNGeometry (one draw call each).
/// Everything in the game — terrain, tracks, houses, trees, vehicles — is modelled with this.
///
/// Coordinates: y is up. All shapes are emitted through the current transform `xf`
/// (set with `setXf`, clear with `resetXf`). Face winding is fixed automatically
/// from the `out` hint, so callers never have to think about vertex order.
final class MeshBuilder {
    /// Interleaved, 24 bytes: half the memory and vertex bandwidth of separate float sources.
    private struct Vertex {
        let x: Float, y: Float, z: Float
        let normal: SIMD4<Int8>
        let color: SIMD4<UInt16>
    }

    private var verts: [Vertex] = []
    private var idx: [UInt32] = []
    var xf = matrix_identity_float4x4

    var isEmpty: Bool { idx.isEmpty }
    var vertexCount: Int { verts.count }

    /// Place following shapes at `p`, rotated `yaw` radians about y (yaw maps local +z to (sin, 0, cos)), uniformly scaled.
    func setXf(at p: V3, yaw: Float = 0, scale: Float = 1) {
        let c = cos(yaw) * scale, s = sin(yaw) * scale
        xf = simd_float4x4(columns: (SIMD4(c, 0, -s, 0), SIMD4(0, scale, 0, 0), SIMD4(s, 0, c, 0), SIMD4(p.x, p.y, p.z, 1)))
    }

    func resetXf() { xf = matrix_identity_float4x4 }

    @inline(__always) private func tp(_ p: V3) -> V3 {
        let v = xf * SIMD4(p.x, p.y, p.z, 1)
        return V3(v.x, v.y, v.z)
    }

    @inline(__always) private func tn(_ n: V3) -> V3 {
        let v = xf * SIMD4(n.x, n.y, n.z, 0)
        let l = simd_length(v)
        return l > 1e-9 ? V3(v.x, v.y, v.z) / l : V3(0, 1, 0)
    }

    private static func pack(_ c: V3) -> SIMD4<UInt16> {
        let v = simd_clamp(c, V3(0, 0, 0), V3(1, 1, 1)) * 65535
        return SIMD4(UInt16(v.x), UInt16(v.y), UInt16(v.z), 65535)
    }

    @inline(__always) private func add(_ p: V3, _ n: V3, _ c: SIMD4<UInt16>) {
        let q = n * 127
        verts.append(Vertex(x: p.x, y: p.y, z: p.z,
                            normal: SIMD4(Int8(q.x), Int8(q.y), Int8(q.z), 0), color: c))
    }

    /// Flat convex polygon. `out` is any vector pointing roughly away from the solid (local space).
    func face(_ p: [V3], _ color: V3, out: V3) {
        var n = simd_cross(p[1] - p[0], p[2] - p[0])
        let len = simd_length(n)
        if len < 1e-9 { return }
        n /= len
        let flip = simd_dot(n, out) < 0
        if flip { n = -n }
        let base = UInt32(verts.count)
        let wn = tn(n), c4 = Self.pack(color)
        for v in p { add(tp(v), wn, c4) }
        for i in 1..<(p.count - 1) {
            idx.append(base)
            if flip { idx.append(base + UInt32(i + 1)); idx.append(base + UInt32(i)) }
            else { idx.append(base + UInt32(i)); idx.append(base + UInt32(i + 1)) }
        }
    }

    /// Axis-aligned box centred at `c`.
    func box(_ c: V3, _ s: V3, _ color: V3, top: V3? = nil, bottom: Bool = true) {
        let h = s / 2
        let x0 = c.x - h.x, x1 = c.x + h.x, y0 = c.y - h.y, y1 = c.y + h.y, z0 = c.z - h.z, z1 = c.z + h.z
        face([V3(x0, y1, z0), V3(x0, y1, z1), V3(x1, y1, z1), V3(x1, y1, z0)], top ?? color, out: V3(0, 1, 0))
        if bottom { face([V3(x0, y0, z0), V3(x1, y0, z0), V3(x1, y0, z1), V3(x0, y0, z1)], color, out: V3(0, -1, 0)) }
        face([V3(x0, y0, z0), V3(x0, y0, z1), V3(x0, y1, z1), V3(x0, y1, z0)], color, out: V3(-1, 0, 0))
        face([V3(x1, y0, z0), V3(x1, y0, z1), V3(x1, y1, z1), V3(x1, y1, z0)], color, out: V3(1, 0, 0))
        face([V3(x0, y0, z0), V3(x1, y0, z0), V3(x1, y1, z0), V3(x0, y1, z0)], color, out: V3(0, 0, -1))
        face([V3(x0, y0, z1), V3(x1, y0, z1), V3(x1, y1, z1), V3(x0, y1, z1)], color, out: V3(0, 0, 1))
    }

    /// Box whose bottom centre is at (x, y, z): w along x, h up, d along z.
    /// It has no underside, which the cameras never see on anything standing on the ground.
    func block(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float, _ color: V3, top: V3? = nil) {
        box(V3(x, y + h / 2, z), V3(w, h, d), color, top: top, bottom: false)
    }

    /// Gable roof sitting on y, ridge along z. `end` colours the two triangular gable walls.
    func gable(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float, _ color: V3, end: V3) {
        let a = V3(x - w / 2, y, z - d / 2), b = V3(x + w / 2, y, z - d / 2)
        let c = V3(x + w / 2, y, z + d / 2), e = V3(x - w / 2, y, z + d / 2)
        let r0 = V3(x, y + h, z - d / 2), r1 = V3(x, y + h, z + d / 2)
        face([a, e, r1, r0], color, out: V3(-1, 1, 0))
        face([b, c, r1, r0], color, out: V3(1, 1, 0))
        face([a, b, r0], end, out: V3(0, 0, -1))
        face([e, c, r1], end, out: V3(0, 0, 1))
    }

    /// Four-sided pyramid sitting on y.
    func pyramid(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float, _ color: V3) {
        let a = V3(x - w / 2, y, z - d / 2), b = V3(x + w / 2, y, z - d / 2)
        let c = V3(x + w / 2, y, z + d / 2), e = V3(x - w / 2, y, z + d / 2), t = V3(x, y + h, z)
        face([a, b, t], color, out: V3(0, 1, -1))
        face([b, c, t], color, out: V3(1, 1, 0))
        face([c, e, t], color, out: V3(0, 1, 1))
        face([e, a, t], color, out: V3(-1, 1, 0))
    }

    /// Smooth surface of revolution. `profile` is [(radius, height)] listed from the start of the
    /// axis to its end, measured from `c`. axis 1 = up (+y), 2 = along +z, 0 = along +x.
    /// Cylinder: [(r,0),(r,h),(0,h)]. Cone: [(r,0),(0,h)]. Ball: a half-circle of points.
    func lathe(_ c: V3, _ profile: [(Float, Float)], _ segs: Int, _ color: V3, axis: Int = 1) {
        let saved = xf
        var rot = matrix_identity_float4x4
        if axis == 2 {
            rot = simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, -1, 0, 0), SIMD4(0, 0, 0, 1)))
        } else if axis == 0 {
            rot = simd_float4x4(columns: (SIMD4(0, -1, 0, 0), SIMD4(1, 0, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)))
        }
        var tr = matrix_identity_float4x4
        tr.columns.3 = SIMD4(c.x, c.y, c.z, 1)
        xf = saved * tr * rot
        defer { xf = saved }

        let n = profile.count
        let base = UInt32(verts.count)
        let c4 = Self.pack(color)
        for i in 0..<n {
            let a = profile[max(i - 1, 0)], b = profile[min(i + 1, n - 1)]
            var nr = b.1 - a.1, ny = -(b.0 - a.0)
            let l = max(sqrt(nr * nr + ny * ny), 1e-5)
            nr /= l; ny /= l
            for j in 0...segs {
                let t = Float(j) / Float(segs) * 2 * .pi
                let cs = cos(t), sn = sin(t)
                add(tp(V3(profile[i].0 * cs, profile[i].1, profile[i].0 * sn)), tn(V3(nr * cs, ny, nr * sn)), c4)
            }
        }
        let w = UInt32(segs + 1)
        for i in 0..<(n - 1) {
            for j in 0..<segs {
                let p0 = base + UInt32(i) * w + UInt32(j), p1 = p0 + 1, p2 = p0 + w, p3 = p2 + 1
                idx.append(p0); idx.append(p2); idx.append(p1)
                idx.append(p1); idx.append(p2); idx.append(p3)
            }
        }
    }

    /// Extrude a convex outline (x, z) from y0 up to y1. `bottomScale` < 1 tapers the bottom (boat hulls).
    func extrude(_ o: [V2], _ y0: Float, _ y1: Float, _ color: V3, top: V3? = nil, bottomScale: Float = 1) {
        var c = V2(0, 0)
        for p in o { c += p }
        c /= Float(o.count)
        face(o.map { V3($0.x, y1, $0.y) }, top ?? color, out: V3(0, 1, 0))
        for i in 0..<o.count {
            let a = o[i], b = o[(i + 1) % o.count]
            let a0 = c + (a - c) * bottomScale, b0 = c + (b - c) * bottomScale
            let mid = (a + b) / 2 - c
            face([V3(a0.x, y0, a0.y), V3(b0.x, y0, b0.y), V3(b.x, y1, b.y), V3(a.x, y1, a.y)], color, out: V3(mid.x, 0, mid.y))
        }
    }

    /// Flat strip following `path` from arc length s0 to s1 (world x/z; ignores yaw, use with identity xf).
    /// `offset` shifts it sideways (positive = to the right of travel). `thick` > 0 adds side skirts below.
    func ribbon(_ path: Path, _ s0: Float, _ s1: Float, width: Float, offset: Float = 0, y: Float, thick: Float = 0, _ color: V3, stepLen: Float = 0.5) {
        let n = max(1, Int(ceil((s1 - s0) / stepLen)))
        var pl = V3(0, 0, 0), pr = V3(0, 0, 0)
        for i in 0...n {
            let s = s0 + (s1 - s0) * Float(i) / Float(n)
            let p = path.sample(s).p
            let d = path.dir(s)
            let nv = V2(-d.y, d.x)
            let l2 = p + nv * (offset - width / 2), r2 = p + nv * (offset + width / 2)
            let l = V3(l2.x, y, l2.y), r = V3(r2.x, y, r2.y)
            if i > 0 {
                face([pl, pr, r, l], color, out: V3(0, 1, 0))
                if thick > 0 {
                    let dn = V3(0, thick, 0)
                    face([pl, l, l - dn, pl - dn], color * 0.8, out: V3(-nv.x, 0, -nv.y))
                    face([pr, r, r - dn, pr - dn], color * 0.8, out: V3(nv.x, 0, nv.y))
                }
            }
            pl = l; pr = r
        }
    }

    /// One shared matte "clay" material; per-vertex colours do the rest.
    static let material: SCNMaterial = {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = UIColor.white
        return m
    }()

    private static let device: MTLDevice = {
        guard let d = MTLCreateSystemDefaultDevice() else { fatalError("Train Time needs Metal") }
        return d
    }()

    func geometry() -> SCNGeometry { Self.geometry(verts, idx) }

    /// Splits the mesh into `n` x `n` squares of ground of side `size` from `origin`, one node
    /// each, so SceneKit can skip what is off screen both in the picture and in the shadow map.
    func chunkNodes(origin: V2, size: Float, n: Int) -> [SCNNode] {
        let verts = verts, idx = idx
        var triangles = [[Int]](repeating: [], count: n * n)
        for t in stride(from: 0, to: idx.count, by: 3) {
            let a = verts[Int(idx[t])], b = verts[Int(idx[t + 1])], c = verts[Int(idx[t + 2])]
            let i = Int(((a.x + b.x + c.x) / 3 - origin.x) / size), j = Int(((a.z + b.z + c.z) / 3 - origin.y) / size)
            triangles[min(max(i, 0), n - 1) + min(max(j, 0), n - 1) * n].append(t)
        }
        var out: [SCNNode] = []
        var remap = [UInt32](repeating: .max, count: verts.count)
        for ts in triangles where !ts.isEmpty {
            var cv: [Vertex] = [], ci: [UInt32] = []
            cv.reserveCapacity(ts.count * 2)
            ci.reserveCapacity(ts.count * 3)
            for t in ts {
                for i in t..<(t + 3) {
                    let v = Int(idx[i])
                    if remap[v] == .max {
                        remap[v] = UInt32(cv.count)
                        cv.append(verts[v])
                    }
                    ci.append(remap[v])
                }
            }
            for t in ts { for i in t..<(t + 3) { remap[Int(idx[i])] = .max } }
            out.append(SCNNode(geometry: Self.geometry(cv, ci)))
        }
        return out
    }

    private static func geometry(_ verts: [Vertex], _ idx: [UInt32]) -> SCNGeometry {
        precondition(!verts.isEmpty && !idx.isEmpty, "empty mesh")
        let stride = MemoryLayout<Vertex>.stride
        guard let buf = device.makeBuffer(bytes: verts, length: verts.count * stride, options: .storageModeShared)
        else { fatalError("out of memory for \(verts.count) vertices") }
        func src(_ sem: SCNGeometrySource.Semantic, _ format: MTLVertexFormat, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(buffer: buf, vertexFormat: format, semantic: sem,
                              vertexCount: verts.count, dataOffset: offset, dataStride: stride)
        }
        let el = verts.count <= Int(UInt16.max)
            ? SCNGeometryElement(indices: idx.map { UInt16($0) }, primitiveType: .triangles)
            : SCNGeometryElement(indices: idx, primitiveType: .triangles)
        let g = SCNGeometry(sources: [src(.vertex, .float3, 0), src(.normal, .char4Normalized, 12),
                                      src(.color, .ushort4Normalized, 16)], elements: [el])
        var lo = V3(repeating: .greatestFiniteMagnitude), hi = -lo
        for v in verts { let p = V3(v.x, v.y, v.z); lo = simd_min(lo, p); hi = simd_max(hi, p) }
        precondition(lo.x.isFinite && lo.y.isFinite && lo.z.isFinite && hi.x.isFinite && hi.y.isFinite && hi.z.isFinite,
                     "non-finite vertex")
        g.boundingBox = (SCNVector3(lo), SCNVector3(hi))     // SceneKit cannot derive it from a Metal buffer
        g.materials = [MeshBuilder.material]
        return g
    }
}
