import simd

/// Small toy models shared by the scenery and by vehicles that carry them: animals, people,
/// dinosaurs. All stand on y = 0 at the origin, face +z and go through the current transform.
extension MeshBuilder {
    // MARK: Building blocks

    /// Runs `body` in a frame moved to `p`, turned by `yaw` and scaled, relative to the current one.
    func placed(_ p: V3, yaw: Float = 0, scale: Float = 1, _ body: () -> Void) {
        let saved = xf
        setXf(at: p, yaw: yaw, scale: scale)
        xf = saved * xf
        body()
        xf = saved
    }

    /// Ball centred at `c`; `ry` stretches it vertically.
    func ball(_ c: V3, _ r: Float, _ color: V3, ry: Float? = nil, segs: Int = 8) {
        let h = ry ?? r
        lathe(V3(c.x, c.y - h, c.z), [(0, 0), (0.71 * r, 0.29 * h), (r, h), (0.71 * r, 1.71 * h), (0, 2 * h)], segs, color)
    }

    /// Upright closed cylinder standing on `c`; `r1` is the top radius.
    func drum(_ c: V3, _ r: Float, _ h: Float, _ color: V3, r1: Float? = nil, segs: Int = 8) {
        let t = r1 ?? r
        lathe(c, [(r, 0), (t, h), (t, h), (0, h)], segs, color)
    }

    func cone(_ c: V3, _ r: Float, _ h: Float, _ color: V3, segs: Int = 8) { lathe(c, [(r, 0), (0, h)], segs, color) }

    /// Thin square beam between two points.
    func beam(_ a: V3, _ b: V3, _ w: Float, _ color: V3) {
        let d = b - a
        let l = simd_length(d)
        guard l > 1e-4 else { return }
        let f = d / l
        let ref = abs(f.y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0)
        let s = simd_normalize(simd_cross(ref, f)) * (w / 2), t = simd_normalize(simd_cross(f, s)) * (w / 2)
        for (u, v) in [(s, t), (t, -s), (-s, -t), (-t, s)] {
            face([a + u + v, a + u - v, b + u - v, b + u + v], color, out: u)
        }
    }

    /// Two-sided flat shape.
    func sheet(_ p: [V3], _ color: V3) {
        let n = simd_cross(p[1] - p[0], p[2] - p[0])
        face(p, color, out: n)
        face(p, color, out: -n)
    }

    private func legs(_ w: Float, _ front: Float, _ back: Float, _ h: Float, _ t: Float, _ c: V3) {
        for x in [-w, w] { for z in [front, back] { block(x, 0, z, t, h, t, c) } }
    }

    private func eyes(_ x: Float, _ y: Float, _ z: Float, _ s: Float = 0.018) {
        for sx in [-x, x] { block(sx, y, z, s, s, s, Toy.ink) }
    }

    // MARK: Farm

    func cow(_ spots: V3 = Toy.ink) {
        legs(0.06, 0.13, -0.13, 0.13, 0.04, Toy.white)
        block(0, 0.12, 0, 0.18, 0.17, 0.38, Toy.white)
        block(0.05, 0.16, 0.05, 0.09, 0.135, 0.13, spots)
        block(-0.055, 0.18, -0.1, 0.08, 0.115, 0.12, spots)
        block(0, 0.22, 0.24, 0.12, 0.13, 0.13, Toy.white, top: spots)
        block(0, 0.21, 0.31, 0.11, 0.07, 0.04, Toy.pink)
        for x: Float in [-0.075, 0.075] { block(x, 0.3, 0.22, 0.05, 0.03, 0.02, spots) }
        eyes(0.045, 0.3, 0.3)
        beam(V3(0, 0.28, -0.19), V3(0, 0.12, -0.23), 0.015, spots)
    }

    func sheep(_ wool: V3 = Toy.white) {
        legs(0.045, 0.07, -0.07, 0.09, 0.03, Toy.ink)
        ball(V3(0, 0.16, 0), 0.115, wool, ry: 0.095, segs: 7)
        ball(V3(0, 0.17, -0.07), 0.09, wool, segs: 6)
        block(0, 0.15, 0.13, 0.07, 0.085, 0.07, Toy.ink)
        block(0, 0.225, 0.12, 0.08, 0.03, 0.06, wool)
    }

    func pig() {
        legs(0.045, 0.08, -0.08, 0.06, 0.035, Toy.pink * 0.85)
        ball(V3(0, 0.12, 0), 0.1, Toy.pink, ry: 0.085, segs: 7)
        block(0, 0.09, 0.09, 0.1, 0.09, 0.08, Toy.pink)
        block(0, 0.105, 0.135, 0.055, 0.04, 0.02, Toy.pink * 0.75)
        eyes(0.03, 0.15, 0.13, 0.014)
    }

    func horse(_ coat: V3, _ mane: V3) {
        legs(0.055, 0.13, -0.13, 0.18, 0.035, coat * 0.8)
        block(0, 0.17, 0, 0.14, 0.14, 0.34, coat)
        beam(V3(0, 0.26, 0.13), V3(0, 0.42, 0.21), 0.09, coat)
        block(0, 0.38, 0.27, 0.08, 0.08, 0.17, coat)
        beam(V3(0, 0.3, 0.09), V3(0, 0.47, 0.17), 0.04, mane)
        beam(V3(0, 0.29, -0.17), V3(0, 0.12, -0.22), 0.04, mane)
    }

    func chicken() {
        ball(V3(0, 0.055, 0), 0.04, Toy.white, segs: 6)
        block(0, 0.08, 0.03, 0.03, 0.05, 0.03, Toy.white, top: Toy.red)
        block(0, 0.1, 0.05, 0.012, 0.012, 0.02, Toy.orange)
    }

    func duck(_ body: V3 = Toy.yellow) {
        ball(V3(0, 0.03, 0), 0.06, body, ry: 0.045, segs: 7)
        ball(V3(0, 0.1, 0.04), 0.035, body, segs: 6)
        block(0, 0.088, 0.08, 0.03, 0.014, 0.03, Toy.orange)
    }

    // MARK: Woods, snow and safari

    func bunny(_ fur: V3) {
        ball(V3(0, 0.05, 0), 0.045, fur, segs: 6)
        ball(V3(0, 0.105, 0.035), 0.03, fur, segs: 6)
        for x: Float in [-0.014, 0.014] { block(x, 0.125, 0.025, 0.013, 0.06, 0.013, fur) }
        ball(V3(0, 0.05, -0.05), 0.017, Toy.white, segs: 5)
    }

    func deer() {
        let c = rgb(0xB9804E)
        legs(0.04, 0.09, -0.09, 0.17, 0.025, c * 0.8)
        block(0, 0.16, 0, 0.11, 0.11, 0.26, c)
        beam(V3(0, 0.24, 0.1), V3(0, 0.36, 0.16), 0.06, c)
        block(0, 0.34, 0.2, 0.06, 0.06, 0.12, c)
        for x: Float in [-1, 1] {
            beam(V3(x * 0.02, 0.4, 0.17), V3(x * 0.09, 0.52, 0.15), 0.014, Toy.wood)
            beam(V3(x * 0.055, 0.46, 0.16), V3(x * 0.05, 0.53, 0.2), 0.012, Toy.wood)
        }
    }

    func bear(_ fur: V3) {
        legs(0.07, 0.11, -0.11, 0.1, 0.07, fur * 0.85)
        ball(V3(0, 0.19, -0.02), 0.15, fur, ry: 0.13)
        ball(V3(0, 0.28, 0.15), 0.09, fur)
        for x: Float in [-0.06, 0.06] { ball(V3(x, 0.36, 0.13), 0.028, fur * 0.85, segs: 6) }
        block(0, 0.23, 0.23, 0.06, 0.045, 0.04, fur * 1.25)
        eyes(0.035, 0.3, 0.225)
    }

    func penguin() {
        ball(V3(0, 0.1, 0), 0.055, Toy.ink, ry: 0.09, segs: 7)
        ball(V3(0, 0.085, 0.015), 0.045, Toy.white, ry: 0.07, segs: 7)
        ball(V3(0, 0.19, 0), 0.04, Toy.ink, segs: 7)
        block(0, 0.175, 0.045, 0.02, 0.015, 0.03, Toy.orange)
        for x: Float in [-0.025, 0.025] { block(x, 0, 0.02, 0.035, 0.012, 0.05, Toy.orange) }
    }

    func elephant() {
        let c = rgb(0x9FA9B8)
        legs(0.1, 0.14, -0.14, 0.18, 0.09, c * 0.85)
        ball(V3(0, 0.33, -0.02), 0.22, c, ry: 0.19)
        ball(V3(0, 0.42, 0.24), 0.13, c)
        for x: Float in [-1, 1] {
            sheet([V3(x * 0.09, 0.52, 0.2), V3(x * 0.27, 0.55, 0.14), V3(x * 0.28, 0.36, 0.13), V3(x * 0.1, 0.33, 0.2)], c * 1.15)
            beam(V3(x * 0.05, 0.34, 0.33), V3(x * 0.055, 0.28, 0.43), 0.022, Toy.white)
        }
        beam(V3(0, 0.4, 0.34), V3(0, 0.18, 0.43), 0.06, c)
        beam(V3(0, 0.2, 0.42), V3(0, 0.13, 0.5), 0.045, c)
        eyes(0.07, 0.46, 0.34)
    }

    func giraffe() {
        let c = rgb(0xF0C060), s = rgb(0xA8683A)
        legs(0.06, 0.12, -0.12, 0.32, 0.04, c)
        block(0, 0.3, 0, 0.16, 0.17, 0.34, c)
        for (x, z) in [(0.03, 0.08), (-0.04, -0.03), (0.04, -0.12)] as [(Float, Float)] { block(x, 0.33, z, 0.115, 0.145, 0.07, s) }
        beam(V3(0, 0.42, 0.13), V3(0, 0.88, 0.25), 0.075, c)
        for t: Float in [0.3, 0.6, 0.85] {
            let p = V3(0, 0.42 + 0.46 * t, 0.13 + 0.12 * t)
            box(p, V3(0.085, 0.05, 0.085), s)
        }
        block(0, 0.86, 0.31, 0.08, 0.08, 0.17, c)
        for x: Float in [-0.025, 0.025] { block(x, 0.93, 0.25, 0.014, 0.06, 0.014, s) }
        eyes(0.042, 0.9, 0.3)
    }

    func lion() {
        let c = rgb(0xE8B45C)
        legs(0.055, 0.1, -0.12, 0.11, 0.045, c)
        block(0, 0.1, -0.01, 0.14, 0.12, 0.3, c)
        ball(V3(0, 0.24, 0.13), 0.115, rgb(0xB56A30))
        block(0, 0.19, 0.2, 0.11, 0.1, 0.09, c)
        eyes(0.03, 0.25, 0.245)
        beam(V3(0, 0.2, -0.16), V3(0, 0.27, -0.29), 0.02, c)
    }

    func zebra() {
        horse(Toy.white, Toy.ink)
        for z: Float in [-0.12, -0.03, 0.06] { block(0, 0.175, z, 0.146, 0.14, 0.025, Toy.ink) }
    }

    func hippo() {
        let c = rgb(0x9A8AA8)
        legs(0.09, 0.12, -0.14, 0.08, 0.07, c * 0.85)
        ball(V3(0, 0.18, -0.03), 0.17, c, ry: 0.13)
        block(0, 0.12, 0.17, 0.17, 0.12, 0.17, c)
        eyes(0.06, 0.24, 0.2, 0.022)
    }

    // MARK: Dinosaurs

    /// Long-necked giant.
    func brontosaurus(_ c: V3) {
        for x: Float in [-0.17, 0.17] { for z: Float in [-0.28, 0.24] { drum(V3(x, 0, z), 0.09, 0.36, c * 0.85, segs: 6) } }
        ball(V3(0, 0.52, -0.02), 0.34, c, ry: 0.27, segs: 10)
        beam(V3(0, 0.6, 0.2), V3(0, 1.05, 0.55), 0.2, c)
        beam(V3(0, 0.98, 0.5), V3(0, 1.5, 0.72), 0.15, c)
        ball(V3(0, 1.54, 0.8), 0.13, c, ry: 0.1)
        eyes(0.09, 1.57, 0.86, 0.035)
        beam(V3(0, 0.55, -0.22), V3(0, 0.3, -0.72), 0.2, c)
        beam(V3(0, 0.33, -0.66), V3(0, 0.12, -1.15), 0.1, c)
        for z: Float in [-0.15, 0.08] { ball(V3(0.2, 0.68, z), 0.07, c * 1.25, segs: 6) }
    }

    func tyrannosaurus(_ c: V3) {
        let belly = c * 1.3
        for x: Float in [-0.14, 0.14] {
            block(x, 0, 0.06, 0.13, 0.07, 0.24, c * 0.85)
            beam(V3(x, 0.05, 0), V3(x, 0.42, -0.04), 0.13, c * 0.85)
        }
        ball(V3(0, 0.6, 0), 0.24, c, ry: 0.3, segs: 9)
        ball(V3(0, 0.58, 0.06), 0.2, belly, ry: 0.24, segs: 9)
        block(0, 0.86, 0.12, 0.26, 0.22, 0.32, c)                                   // head
        block(0, 0.92, 0.32, 0.22, 0.13, 0.22, c)                                   // snout
        block(0, 0.82, 0.3, 0.2, 0.06, 0.22, c * 0.85)                              // jaw
        for i in 0..<4 { block(-0.08 + Float(i) * 0.053, 0.875, 0.425, 0.03, 0.045, 0.014, Toy.white) }
        eyes(0.12, 1.02, 0.24, 0.045)
        for x: Float in [-0.17, 0.17] { beam(V3(x, 0.66, 0.16), V3(x * 0.9, 0.58, 0.31), 0.05, c) }
        beam(V3(0, 0.5, -0.14), V3(0, 0.3, -0.55), 0.2, c)
        beam(V3(0, 0.33, -0.5), V3(0, 0.22, -0.92), 0.1, c)
    }

    func triceratops(_ c: V3) {
        for x: Float in [-0.14, 0.14] { for z: Float in [-0.22, 0.18] { drum(V3(x, 0, z), 0.07, 0.2, c * 0.85, segs: 6) } }
        ball(V3(0, 0.34, -0.04), 0.27, c, ry: 0.2, segs: 9)
        sheet([V3(-0.27, 0.42, 0.22), V3(-0.2, 0.68, 0.16), V3(0, 0.75, 0.14), V3(0.2, 0.68, 0.16), V3(0.27, 0.42, 0.22), V3(0, 0.28, 0.26)], c * 1.3)
        ball(V3(0, 0.38, 0.36), 0.15, c, ry: 0.13)
        for x: Float in [-0.08, 0.08] { beam(V3(x, 0.46, 0.38), V3(x * 1.4, 0.6, 0.62), 0.035, Toy.white) }
        beam(V3(0, 0.4, 0.49), V3(0, 0.47, 0.57), 0.035, Toy.white)
        eyes(0.11, 0.42, 0.44, 0.03)
        beam(V3(0, 0.32, -0.25), V3(0, 0.12, -0.62), 0.12, c)
    }

    func stegosaurus(_ c: V3, _ plates: V3) {
        for x: Float in [-0.13, 0.13] { for z: Float in [-0.22, 0.2] { drum(V3(x, 0, z), 0.065, 0.2, c * 0.85, segs: 6) } }
        ball(V3(0, 0.36, -0.02), 0.27, c, ry: 0.23, segs: 9)
        ball(V3(0, 0.24, 0.38), 0.1, c, ry: 0.08)
        beam(V3(0, 0.32, 0.18), V3(0, 0.25, 0.36), 0.12, c)
        beam(V3(0, 0.34, -0.22), V3(0, 0.18, -0.68), 0.12, c)
        for (z, y, h) in [(0.2, 0.5, 0.14), (0.06, 0.57, 0.2), (-0.1, 0.57, 0.2), (-0.26, 0.48, 0.15), (-0.42, 0.33, 0.1)] as [(Float, Float, Float)] {
            sheet([V3(0, y - 0.03, z + 0.07), V3(0, y + h, z), V3(0, y - 0.03, z - 0.07)], plates)
        }
        eyes(0.07, 0.27, 0.44, 0.025)
    }

    // MARK: People

    func person(_ shirt: V3, _ legsColor: V3, hat: V3? = nil, skin: V3 = Toy.skin[0]) {
        block(0, 0, 0, 0.07, 0.11, 0.05, legsColor)
        block(0, 0.11, 0, 0.09, 0.11, 0.06, shirt)
        for x: Float in [-0.057, 0.057] { block(x, 0.12, 0, 0.022, 0.095, 0.03, shirt * 0.85) }
        ball(V3(0, 0.265, 0), 0.042, skin, segs: 7)
        if let h = hat { drum(V3(0, 0.275, 0), 0.05, 0.035, h, r1: 0.03, segs: 7) }
    }

    func snowman() {
        ball(V3(0, 0.1, 0), 0.12, Toy.white)
        ball(V3(0, 0.27, 0), 0.085, Toy.white)
        ball(V3(0, 0.4, 0), 0.06, Toy.white)
        block(0, 0.395, 0.075, 0.018, 0.018, 0.06, Toy.orange)
        eyes(0.024, 0.415, 0.055, 0.014)
        drum(V3(0, 0.31, 0), 0.07, 0.03, Toy.red)
        drum(V3(0, 0.44, 0), 0.07, 0.012, Toy.ink)
        drum(V3(0, 0.45, 0), 0.045, 0.07, Toy.ink)
        for x: Float in [-1, 1] { beam(V3(x * 0.07, 0.28, 0), V3(x * 0.2, 0.36, 0), 0.014, Toy.wood) }
    }

    // MARK: Odds and ends

    func flag(_ p: V3, _ h: Float, _ c: V3) {
        block(p.x, p.y, p.z, 0.022, h, 0.022, Toy.white)
        sheet([V3(p.x, p.y + h, p.z), V3(p.x + 0.2, p.y + h - 0.06, p.z), V3(p.x, p.y + h - 0.13, p.z)], c)
    }

    /// Cone with coloured stripes from the bottom up, for tents and balloons' little sisters.
    func stripedCone(_ c: V3, _ r: Float, _ h: Float, _ a: V3, _ b: V3, segs: Int = 12) {
        for i in 0..<segs {
            let t0 = Float(i) / Float(segs) * 2 * .pi, t1 = Float(i + 1) / Float(segs) * 2 * .pi
            let p0 = V3(c.x + r * cos(t0), c.y, c.z + r * sin(t0)), p1 = V3(c.x + r * cos(t1), c.y, c.z + r * sin(t1))
            face([p0, p1, V3(c.x, c.y + h, c.z)], i % 2 == 0 ? a : b, out: (p0 + p1) / 2 - c + V3(0, r, 0))
        }
    }

    /// Upright tube with vertical coloured stripes.
    func stripedDrum(_ c: V3, _ r: Float, _ h: Float, _ a: V3, _ b: V3, segs: Int = 12) {
        for i in 0..<segs {
            let t0 = Float(i) / Float(segs) * 2 * .pi, t1 = Float(i + 1) / Float(segs) * 2 * .pi
            let p0 = V3(c.x + r * cos(t0), c.y, c.z + r * sin(t0)), p1 = V3(c.x + r * cos(t1), c.y, c.z + r * sin(t1))
            face([p0, p1, p1 + V3(0, h, 0), p0 + V3(0, h, 0)], i % 2 == 0 ? a : b, out: (p0 + p1) / 2 - c)
        }
    }
}

/// Colours used by the toy models.
enum Toy {
    static let ink = rgb(0x34343C)
    static let white = rgb(0xF7F4EC)
    static let red = rgb(0xE0483C)
    static let orange = rgb(0xF08A3A)
    static let yellow = rgb(0xF6C83E)
    static let green = rgb(0x4AA36A)
    static let blue = rgb(0x3F7FD6)
    static let purple = rgb(0x9A78D0)
    static let pink = rgb(0xF4A6B8)
    static let mint = rgb(0x7FD3B0)
    static let grey = rgb(0x9AA0A8)
    static let glass = rgb(0x33405A)
    static let wood = rgb(0x9A6B43)
    static let steel = rgb(0xB9BDC4)
    static let digger = rgb(0xF5B52E)
    static let bright: [V3] = [red, orange, yellow, green, blue, purple, pink, mint]
    static let skin: [V3] = [rgb(0xF2C9A5), rgb(0xC98F63), rgb(0x8A5A3C)]
}
