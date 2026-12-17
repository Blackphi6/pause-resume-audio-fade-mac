import Foundation

private struct Biquad {
    let b0, b1, b2, a1, a2: Double
    var z1 = 0.0, z2 = 0.0

    mutating func step(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// ITU-R BS.1770 の K 特性フィルタ（高域シェルフ → 低域カット）
private struct KWeight {
    var shelf: Biquad
    var highpass: Biquad

    init(sampleRate fs: Double) {
        var k = tan(.pi * 1681.974450955533 / fs)
        var q = 0.7071752369554196
        let vh = pow(10, 3.999843853973347 / 20)
        let vb = pow(vh, 0.4996667741545416)
        var a0 = 1 + k / q + k * k
        shelf = Biquad(b0: (vh + vb * k / q + k * k) / a0, b1: 2 * (k * k - vh) / a0,
                       b2: (vh - vb * k / q + k * k) / a0,
                       a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        k = tan(.pi * 38.13547087602444 / fs)
        q = 0.5003270373238773
        a0 = 1 + k / q + k * k
        highpass = Biquad(b0: 1, b1: -2, b2: 1,
                          a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
    }

    mutating func step(_ x: Float) -> Double { highpass.step(shelf.step(Double(x))) }
}

/// 直近 3 秒の音からステレオ信号のラウドネス（LUFS）を測る。
/// add はリアルタイムスレッドから呼ぶため、メモリ確保をしない。
public final class LoudnessMeter {
    public private(set) var lufs: Double?    // nil = まだ音がない
    public private(set) var silentSeconds = 0.0
    public private(set) var latest = -200.0  // 直近 50ms の大きさ。急な大音量の判定に使う
    private(set) var blocks = 0              // 測り終えた 50ms ブロックの数
    /// 無音明けに測り直した値がそろったか。false の間の lufs は前の音の値
    public private(set) var settled = false
    /// 無音明けから 1 秒ぶんの音を聞いた。出だしが小さいだけの大きい動画を持ち上げきらないための目安
    public var confirmed: Bool { filled >= confirmBlocks }

    private let silenceGate = -80.0   // 一時停止はほぼ完全な 0。焚き火の動画は -60 前後まで下がる
    private let blockSeconds = 0.05
    private let capacity = 60         // 3 秒
    private let minimum = 6           // 0.3 秒そろうまで値を置き換えない
    private let confirmBlocks = 20    // 1 秒
    public static let gapSeconds = 0.1 // これ以上の無音は再生の停止・切り替えとみなす
    private let blockSize: Int
    private var left: KWeight, right: KWeight
    private var sum = 0.0, count = 0
    private let ring: UnsafeMutablePointer<Double>
    private let sorted: UnsafeMutablePointer<Double>
    private var filled = 0, next = 0

    public init(sampleRate: Double) {
        left = KWeight(sampleRate: sampleRate)
        right = KWeight(sampleRate: sampleRate)
        blockSize = Int(sampleRate * blockSeconds)
        ring = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
        ring.initialize(repeating: 0, count: capacity)
        sorted = UnsafeMutablePointer<Double>.allocate(capacity: capacity)
        sorted.initialize(repeating: 0, count: capacity)
    }

    deinit {
        ring.deallocate()
        sorted.deallocate()
    }

    public func add(_ l: Float, _ r: Float) {
        let kl = left.step(l), kr = right.step(r)
        sum += kl * kl + kr * kr
        count += 1
        if count == blockSize { measure() }
    }

    private func measure() {
        let power = sum / Double(count)
        sum = 0
        count = 0
        latest = -0.691 + 10 * log10(power + 1e-20)
        blocks += 1
        guard latest > silenceGate else {
            silentSeconds += blockSeconds
            return
        }
        // 少しでも途切れたら別の動画かもしれないので、前の音を捨てて測り直す
        if silentSeconds >= LoudnessMeter.gapSeconds - blockSeconds / 2 {
            filled = 0
            next = 0
            settled = false
        }
        silentSeconds = 0
        ring[next] = power
        next = (next + 1) % capacity
        filled = min(filled + 1, capacity)

        if filled >= minimum { settled = true }
        if settled || lufs == nil { lufs = -0.691 + 10 * log10(gatedPower() + 1e-20) }
    }

    /// 一瞬の物音（上位 0.15 秒）を除き、さらに平均より 10dB 以上小さい「間」を除いた平均
    private func gatedPower() -> Double {
        for i in 0..<filled {
            let value = ring[i]
            var j = i
            while j > 0 && sorted[j - 1] > value {
                sorted[j] = sorted[j - 1]
                j -= 1
            }
            sorted[j] = value
        }
        let used = filled - min(3, filled / minimum)
        var total = 0.0
        for i in 0..<used { total += sorted[i] }
        let gate = total / Double(used) * 0.1
        var kept = 0.0, keptCount = 0
        for i in 0..<used where sorted[i] >= gate {
            kept += sorted[i]
            keptCount += 1
        }
        return kept / Double(max(keptCount, 1))
    }
}
