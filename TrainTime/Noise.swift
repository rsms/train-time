import Foundation
import simd

typealias V2 = SIMD2<Float>
typealias V3 = SIMD3<Float>

/// Deterministic integer hash: the whole world is a pure function of (position, seed).
@inline(__always) func hash2(_ x: Int, _ y: Int, _ seed: UInt64) -> UInt64 {
    var h = UInt64(bitPattern: Int64(x)) &* 0x9E3779B97F4A7C15
    h = (h ^ (h >> 29)) &+ UInt64(bitPattern: Int64(y)) &* 0xC2B2AE3D27D4EB4F
    h = (h ^ (h >> 31)) &+ seed &* 0x165667B19E3779F9
    h ^= h >> 33; h = h &* 0xFF51AFD7ED558CCD
    h ^= h >> 33; h = h &* 0xC4CEB9FE1A85EC53
    h ^= h >> 33
    return h
}

@inline(__always) func rand01(_ x: Int, _ y: Int, _ seed: UInt64) -> Float {
    Float(hash2(x, y, seed) >> 40) * (1.0 / 16777216.0)
}

/// Smooth value noise in 0...1.
func valueNoise(_ x: Float, _ y: Float, _ seed: UInt64) -> Float {
    let fx = floor(x), fy = floor(y)
    let ix = Int(fx), iy = Int(fy)
    var tx = x - fx, ty = y - fy
    tx = tx * tx * (3 - 2 * tx)
    ty = ty * ty * (3 - 2 * ty)
    let a = rand01(ix, iy, seed), b = rand01(ix + 1, iy, seed)
    let c = rand01(ix, iy + 1, seed), d = rand01(ix + 1, iy + 1, seed)
    let top = a + (b - a) * tx
    let bot = c + (d - c) * tx
    return top + (bot - top) * ty
}

/// Fractal noise in 0...1.
func fbm(_ x: Float, _ y: Float, _ octaves: Int, _ seed: UInt64) -> Float {
    var sum: Float = 0, amp: Float = 0.5, f: Float = 1, norm: Float = 0
    for i in 0..<octaves {
        sum += amp * valueNoise(x * f, y * f, seed &+ UInt64(i) &* 7919)
        norm += amp
        amp *= 0.5
        f *= 2.03
    }
    return sum / norm
}

/// Small seedable random generator (splitmix64).
struct RNG {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> UInt64 {
        s = s &+ 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func f() -> Float { Float(next() >> 40) * (1.0 / 16777216.0) }
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * f() }
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
    mutating func chance(_ p: Float) -> Bool { f() < p }
    mutating func pick<T>(_ a: [T]) -> T { a[int(a.count)] }
}
