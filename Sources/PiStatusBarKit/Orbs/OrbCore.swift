// Thinking Orbs by Yogesh, MIT License: licenses/thinking-orbs.txt.
// Cut down from github.com/yogesharc/thinking-orbs at 55fd5907cdd6c6d5198c45cb749fcf4b7ba03b5e
// (packages/swift/Sources/ThinkingOrbs/OrbCore.swift) to the looks this app shows; those draw the same frames as there.
// Copied because the package needs macOS 14.
import Foundation

/// The looks this app shows: Thinking Orbs' states, with Working's gyro and Using's tap.
enum Look: String {
    case idle, working, workingGyro, reasoning, searching, background, compacting, waiting, usingTap

    /// Time for one full turn, in ms.
    var period: Double {
        switch self {
        case .working, .workingGyro: 3000
        case .idle, .reasoning: 6500
        case .compacting: 10000
        default: 13000
        }
    }
}

typealias V3 = SIMD3<Double>

private let TAU = Double.pi * 2
private let GOLDEN = Double.pi * (3 - 5.0.squareRoot())
private func ease(_ x: Double) -> Double { (1 - cos(.pi * x)) / 2 }
private func sq(_ x: Double) -> Double { x * x }
private func hash(_ n: Double) -> Double {
    let s = sin(n * 127.1) * 43758.5453
    return s - floor(s)
}
private func dist2(_ a: V3, _ b: V3) -> Double { sq(a.x - b.x) + sq(a.y - b.y) + sq(a.z - b.z) }
private func len(_ v: V3) -> Double { (v * v).sum().squareRoot() }

/// The k points nearest pts[i], nearest first: one pass keeping a short sorted list.
private func nearest(_ pts: [V3], _ i: Int, _ k: Int) -> [Int] {
    var idx: [Int] = [], d: [Double] = []
    for j in pts.indices where j != i {
        let e = dist2(pts[i], pts[j])
        if idx.count == k {
            if e >= d[k - 1] { continue }
            idx.removeLast()
            d.removeLast()
        }
        var at = idx.count
        while at > 0 && d[at - 1] > e { at -= 1 }
        idx.insert(j, at: at)
        d.insert(e, at: at)
    }
    return idx
}

/// One clock (ms) per look and speed, so every orb of it stays in phase. A frame's gap is capped at
/// 100ms, so an app coming back from the background, or a look nobody had on screen, carries on instead of jumping.
var clocks: [String: (t: Double, last: Double)] = [:]
func tick(_ look: String, _ now: Double, _ speed: Double) -> Double {
    var c = clocks[look] ?? (0, now)
    if now > c.last {
        c.t += min(now - c.last, 100) * speed
        c.last = now
    }
    clocks[look] = c
    return c.t
}

/// Working's ring axis in view space: tipped 30° toward you, then rolled 10° so its right end rides higher.
private let RING_AXIS: V3 = {
    let tip = (30 * Double.pi) / 180, roll = (10 * Double.pi) / 180
    return V3(-sin(roll) * cos(tip), cos(roll) * cos(tip), sin(tip))
}()
private let TWIST = 1.4

// Searching: a lens hops between spots on the front of the sphere, gliding for the first MOVE of each hop.
private let LENS_MS = 1800.0, MOVE = 0.4, LENS = 0.6
private func spot(_ k: Double) -> V3 {
    let phi = k * 2.45 + hash(k) * 1.5, theta = ((15 + 30 * hash(k + 0.5)) * Double.pi) / 180
    return V3(sin(theta) * cos(phi), sin(theta) * sin(phi), cos(theta))
}
private func slide(_ a: V3, _ b: V3, _ e: Double) -> V3 {
    let v = a + (b - a) * e
    return v / len(v)
}
private func lensAt(_ t: Double) -> V3 {
    let k = floor(t / LENS_MS), u = t / LENS_MS - k
    return slide(spot(k), spot(k + 1), u < MOVE ? (1 - cos((u / MOVE) * .pi)) / 2 : 1)
}

// Using: a cursor in view space that glides between spots on the front and clicks on them.
private let PTR = 0.45, PRESS = 0.5, RIPPLE_MS = 600.0
private func mark(_ k: Double) -> V3 { spot(k + 57) }
private func bump(_ ang: Double, _ w: Double) -> Double { ang < w ? sq(1 - sq(ang / w)) : 0 }
private struct Tap { var at: V3, click: V3, since: Double }
private let TAP = 1400.0
private func tapAt(_ t: Double) -> Tap {
    let k = floor(t / TAP), u = t / TAP - k
    return Tap(at: slide(mark(k), mark(k + 1), u < 0.35 ? ease(u / 0.35) : 1), click: mark(u < 0.5 ? k : k + 1), since: (u < 0.5 ? u + 0.5 : u - 0.5) * TAP)
}
private func pressOf(_ s: Double) -> Double { s < 60 ? s / 60 : sq(max(0, 1 - (s - 60) / 240)) }

/// Reasoning's walk: a hop every HOP ms to one of the REACH nearest dots, the last TAIL lit and fading.
private let HOP = 220.0, TAIL = 5, REACH = 24, WALK = 16

/// Where the dots sit: on a unit sphere, a Fibonacci spiral.
private func distribute(_ count: Int) -> [V3] {
    (0..<count).map { i in
        let y = 1 - (2 * (Double(i) + 0.5)) / Double(count), r = (1 - y * y).squareRoot(), th = Double(i) * GOLDEN
        return V3(r * cos(th), y, r * sin(th))
    }
}

/// One orb's dots and the little state its walk carries from frame to frame.
final class OrbEngine {
    private let look: Look, size: Double
    private let pts: [V3], rs: Double
    private let near: [[Int]]
    private var walk: [Int] = [], hops = 0

    init(_ look: Look, size: Double) {
        (self.look, self.size) = (look, size)
        let dens = look == .background ? 1.0 : 4 // Background has a quarter of the dots.
        rs = pow(size / 64, 0.6) * (0.72 * (4 / dens).squareRoot())
        let pts = distribute(max(8, Int((size * dens).rounded())))
        self.pts = pts
        near = look == .reasoning ? pts.indices.map { nearest(pts, $0, REACH) } : []
    }

    /// Draws the frame at `t` ms, handing `dot` each dot's centre in points, radius and opacity.
    func draw(_ t: Double, _ dot: (_ x: Double, _ y: Double, _ r: Double, _ a: Double) -> Void) {
        let c = size / 2, R = c * 0.8
        let period = look.period, yaw = (t / period) * TAU
        let gyro: Double? = look == .workingGyro ? (t / 5000) * TAU : nil
        let pitch = ((20 + (gyro.map { 10 * cos($0) } ?? 0)) * Double.pi) / 180
        let roll = gyro.map { ((12 * sin($0)) * Double.pi) / 180 } ?? 0, sr = sin(roll), cr = cos(roll)
        let sy = sin(yaw), cy = cos(yaw), st = sin(pitch), ct = cos(pitch)
        func facing(_ k: Int) -> Double { pts[k].y * st + (-pts[k].x * sy + pts[k].z * cy) * ct }

        var lit: [Int: Double] = [:]
        if look == .reasoning {
            let s = t / HOP, n = Int(floor(s)), f = s - floor(s)
            // The walk starts at the dot facing you most.
            if walk.isEmpty { walk.append(pts.indices.reduce(0) { facing($1) > facing($0) ? $1 : $0 }) }
            hops = max(hops, n - WALK)
            while hops < n {
                // Hop to the neighbour that faces you most, with a little chance mixed in so it wanders.
                let recent = walk.suffix(8), from = walk[walk.count - 1]
                var best = -1, score = -Double.infinity
                for (j, k) in near[from].enumerated() {
                    let sc = facing(k) + 0.35 * hash(Double(hops * 31 + j))
                    if !recent.contains(k) && sc > score {
                        score = sc
                        best = k
                    }
                }
                walk.append(best < 0 ? near[from][0] : best)
                if walk.count > WALK { walk.removeFirst() }
                hops += 1
            }
            for j in stride(from: TAIL - 1, through: 0, by: -1) where walk.count - 1 - j >= 0 {
                let k = walk[walk.count - 1 - j]
                lit[k] = max(lit[k] ?? 0, j == 0 ? ease(min(1, f * 2)) : 1 - (Double(j - 1) + f) / Double(TAIL))
            }
        }
        // Waiting: a comet's head laps every 2s on screen, spiralling from 70° north to 70° south every 6s.
        let head = (t / 2000) * TAU + yaw, ahead = TAU / 2000 + TAU / period
        func headLat(_ tt: Double) -> Double { ((70 * Double.pi) / 180) * (1 - 2 * (fmod(tt, 6000) / 6000)) }
        let glow = min(1, 3 * sin(Double.pi * (fmod(t, 6000) / 6000)))
        let lens = look == .searching ? lensAt(t) : nil
        let tw = look == .workingGyro ? 0.5 * sin((t / 2600) * TAU) : 0
        var sweep: (at: Double, hold: Double)? = nil
        if look == .compacting {
            let u = fmod(t, 2800) / 2800, s = (u - 0.7) / 0.3
            let release = s < 0.45 ? 1 - 1.25 * ease(s / 0.45) : s < 0.7 ? -0.25 * sq(1 - (s - 0.45) / 0.25) : 0
            sweep = (-1.15 + 2.3 * min(1, u / 0.7), u < 0.7 ? 1 : release)
        }

        let tap = look == .usingTap ? tapAt(t) : nil

        for (i, p) in pts.enumerated() {
            let x = p.x, y = p.y, z = p.z
            // Twist turns each dot by an angle that grows with its height: top and bottom opposite ways.
            let turn = yaw + TWIST * tw * y
            let (ly, lc) = tw != 0 ? (sin(turn), cos(turn)) : (sy, cy)
            let z1 = -x * ly + z * lc
            var vx = x * lc + z * ly, vy = y * ct - z1 * st
            let vz = y * st + z1 * ct
            let d = (vz + 1) / 2
            var r = (0.5 + 1.4 * d) * rs
            var a = max(0, (d - 0.3) / 0.7)
            if let lens {
                let ang = acos(min(1, (vx * lens.x + vy * lens.y + vz * lens.z) / len(V3(vx, vy, vz))))
                let w = ang < LENS ? sq(1 - sq(ang / LENS)) : 0
                a *= 1 - 0.55 * (1 - w)
                if size <= 24 { r *= 1 + 0.5 * w }
                if w != 0 {
                    vx *= 1 + 0.12 * w
                    vy *= 1 + 0.12 * w
                    vx += (vx - lens.x) * 0.35 * w
                    vy += (vy - lens.y) * 0.35 * w
                    r *= 1 + 0.9 * w
                    a += (1 - a) * w
                }
            }
            if let sweep {
                let q = vx, w = min(1, max(0, (sweep.at - q) / 0.2)) * sweep.hold
                let k = 1.5
                vx *= 1 - 0.2 * k * w
                vy *= 1 - 0.2 * k * w
                r *= 1 - 0.3 * k * w
            }
            if look == .working {
                // Every 1.7s a ring of light runs down the sphere over 1.2s; what it's passed pulls in, then lets go.
                let u = fmod(t, 1700), at = 1.3 - 2.6 * ease(min(1, u / 1200))
                let q = vx * RING_AXIS.x + vy * RING_AXIS.y + vz * RING_AXIS.z
                let g = u < 1200 ? exp(-sq((q - at) / 0.2)) : 0
                r *= 1 + 0.6 * g
                a += (1 - a) * g
                let w = min(1, max(0, (q - at) / 0.2)) * (u < 1200 ? 1 : 1 - min(1, 1.6 * ((u - 1200) / 800)))
                vx *= 1 - 0.08 * w
                vy *= 1 - 0.08 * w
                r *= 1 - 0.15 * w
            }
            if look == .reasoning {
                let spark = lit[i] ?? 0
                a *= 0.5
                if spark != 0 {
                    r *= 1 + 0.8 * spark
                    a += (1 - a) * spark
                }
            }
            if look == .waiting {
                // A sharp head and a long fading tail, its width measured along the surface.
                let n = len(p)
                let lat = asin(y / (n != 0 ? n : 1)), lon = atan2(z, x)
                let off = atan2(sin(lon - head), cos(lon - head)), along = off * cos(lat)
                let g = exp(-sq((lat - headLat(t + off / ahead)) / 0.28)) * exp(-sq(along / (off * ahead > 0 ? 0.12 : 1)))
                let w = glow * pow(g, 0.6)
                a = a * 0.5 + (1 - a * 0.5) * w
                r *= 1 + 1.1 * w
            }
            if let tap {
                let n0 = len(V3(vx, vy, vz)), n = n0 != 0 ? n0 : 1
                func off(_ p: V3) -> Double { acos(min(1, max(-1, (vx * p.x + vy * p.y + vz * p.z) / n))) }
                a *= 0.5
                // A click dents what's under it for 300ms, and a ring runs out from it, fading.
                let s = tap.since, ptr = bump(off(tap.at), PTR), ak = off(tap.click)
                let press = pressOf(s), pw = press * bump(ak, PRESS)
                let run = min(1, s / RIPPLE_MS)
                let ring = exp(-sq((ak - (0.15 + 1.3 * (1 - sq(1 - run)))) / 0.18)) * sq(1 - run)
                vx *= 1 - 0.14 * pw
                vy *= 1 - 0.14 * pw
                r *= (1 - 0.35 * pw) * (1 + 0.7 * max(ring, ptr * (1 - press)))
                a += (1 - a) * max(ptr, ring)
            }
            if roll != 0 { (vx, vy) = (vx * cr - vy * sr, vx * sr + vy * cr) }
            dot(c + vx * R, c - vy * R, r, a)
        }
    }
}
