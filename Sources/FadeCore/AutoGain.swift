import Foundation

/// 入力の大きさを測り、出力に掛けるデジタルゲインと上限抑えで聞こえる大きさをそろえる。
/// 出力が delay 秒遅れる前提で、下げるのはすぐ、上げるのはゆっくり。
/// オーディオスレッドから呼ぶため、process 内ではメモリ確保もロックもしない。
public final class AutoGain {
    public private(set) var gainDB = 0.0
    public var inputLUFS: Double? { meter.lufs }

    private let meter: LoudnessMeter
    private let reference = -18.0
    private let maxBoost = 45.0          // -60 LUFS 前後の動画まで持ち上げる
    private let maxCut = -30.0
    private let unconfirmedBoost = 12.0  // 聞き始めの 1 秒はここまで
    private let headroom = 6.0           // 小さいほど急な大音量に強いが、抑揚が平らになる
    private let ceiling: Float = 0.891   // -1 dBFS
    private let release: Float
    private var applied: Float = 1       // 直前のバッファ末尾の倍率
    private var limiter: Float = 1

    // 実験: ラウドネス傾斜。固定の 1 次ローパスで低域と高域に分け、別々のゲインを掛ける
    private let tilt: Bool
    // ponytail: 1 次の分割なので |G| が 12dB を超えるほど設計の傾斜から 1dB 以上ずれる。詰めるなら次数を上げる
    private static let tiltSplitHz = 530.0
    private let split: Float
    private var lowL: Float = 0, lowR: Float = 0
    private var appliedHigh: Float = 1   // 傾斜時の高域の倍率（applied は低域）

    // 実験: 初期判断。nil なら再生中ずっと追う
    private var initial: InitialGain?

    // 直近 holdFrames ぶんの「希望ゲイン」。最小値を使う
    private let holdFrames: Int
    private let capacity = 2048          // 64 フレームのバッファでも 2.7 秒ぶん
    private let history: UnsafeMutablePointer<(gain: Double, frames: Int)>
    private var newest = 0, stored = 0

    // 上げるのはゆっくり、下げるのはすぐ。最初の測定だけはそのまま反映する
    private let riseRate = 3.0           // dB/秒
    // 直近 12 秒に鳴った一番大きい音。そこから 15LU 以上小さい音は、場面の静かな部分とみなして上げない
    private let loudBuckets = 120
    private let loudHistory: UnsafeMutablePointer<Double>
    private let bucketFrames: Int
    private var loudBucket = 0, filledFrames = 0
    private let quietGap = 15.0
    private var primed = false
    private var allowed = 0.0            // 測定から決めたゲイン。上げるときだけ制限する
    private let sampleRate: Double

    /// 下げたゲインを保つ秒数（init の delay に渡す）。出力の遅れ + 0.1 秒より短いと大きい音が下げる前に鳴る。
    /// 拍や音節の間隔より短いと、打撃音のたびに下げては戻り、高域の多いアタックだけが沈んでこもって聞こえる
    public static func holdSeconds(latency: Double) -> Double { max(latency + 0.1, 1.5) }

    /// 全体ゲイン G の帯域配分。上げるときは低域が G で高域が G の 1/4、下げるときは高域が G で低域が G の 1/4
    public static func tiltGains(_ db: Double) -> (low: Double, high: Double) {
        db > 0 ? (db, db * 0.25) : (db * 0.25, db)
    }

    public init(sampleRate: Double, delay: Double = 0, tilt: Bool = false, initialLock: Bool = false) {
        initial = initialLock ? InitialGain(target: reference, range: maxCut...maxBoost) : nil
        self.sampleRate = sampleRate
        self.tilt = tilt
        split = Float(1 - exp(-2 * .pi * AutoGain.tiltSplitHz / sampleRate))
        bucketFrames = Int(sampleRate * 0.1)
        loudHistory = UnsafeMutablePointer.allocate(capacity: loudBuckets)
        loudHistory.initialize(repeating: -.infinity, count: loudBuckets)
        meter = LoudnessMeter(sampleRate: sampleRate)
        release = Float(1 - exp(-1 / (0.2 * sampleRate)))
        holdFrames = Int(sampleRate * delay)
        history = UnsafeMutablePointer.allocate(capacity: capacity)
        history.initialize(repeating: (0, 0), count: capacity)
    }

    deinit {
        history.deallocate()
        loudHistory.deallocate()
    }

    /// ステレオ・インターリーブ。input は測定用（遅延前）、output はその場で書き換える
    public func process(input: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        for f in 0..<frameCount {
            meter.add(input[f * 2], input[f * 2 + 1])
            initial?.observe(meter)
        }
        if initial != nil {
            // 固定したゲインは場面を追わない。ピークは下の上限抑えだけで守る
            gainDB = initial!.advance(seconds: Double(frameCount) / sampleRate)
        } else {
            allowed = ramped(wanted(), frameCount: frameCount)
            // どの 50ms も基準 + headroom を超えて鳴らさない。3 秒の平均が追いつく前の大音量をここで抑える。
            // 上げ幅の制限には含めず、一瞬の物音で下げても戻りは速い
            gainDB = held(min(allowed, max(reference + headroom - meter.latest, maxCut)), frameCount: frameCount)
        }

        let bands = tilt ? AutoGain.tiltGains(gainDB) : (low: gainDB, high: gainDB)
        let target = Float(pow(10, bands.low / 20))
        let targetHigh = Float(pow(10, bands.high / 20))
        let step = (target - applied) / Float(frameCount)
        let highStep = (targetHigh - appliedHigh) / Float(frameCount)
        for f in 0..<frameCount {
            var gain = applied + step * Float(f + 1)
            if tilt {
                // 帯域ごとのゲインを先に掛け、上限抑えは掛けた後のピークで判定する
                let high = appliedHigh + highStep * Float(f + 1)
                let l = output[f * 2], r = output[f * 2 + 1]
                lowL += split * (l - lowL)
                lowR += split * (r - lowR)
                output[f * 2] = gain * lowL + high * (l - lowL)
                output[f * 2 + 1] = gain * lowR + high * (r - lowR)
                gain = 1
            }
            let peak = max(abs(output[f * 2]), abs(output[f * 2 + 1])) * gain
            // ponytail: 先読みなしの瞬時リミッタ。歪みが気になれば先読みを足す
            limiter += (1 - limiter) * release
            if peak * limiter > ceiling { limiter = ceiling / peak }
            output[f * 2] *= gain * limiter
            output[f * 2 + 1] *= gain * limiter
        }
        applied = target
        appliedHigh = targetHigh
    }

    private func wanted() -> Double {
        var gain = meter.lufs.map { min(max(reference - $0, maxCut), maxBoost) } ?? 0
        // 停止中と測り直し中は持ち上げない。次が大きい音でも持ち上げたまま鳴らさないため
        if !meter.settled || meter.silentSeconds >= LoudnessMeter.gapSeconds - 0.025 { gain = min(gain, 0) }
        if !meter.confirmed { gain = min(gain, unconfirmedBoost) }
        return gain
    }

    /// 下げるのはそのまま通し、上げるのは毎秒 riseRate dB まで
    private func ramped(_ gain: Double, frameCount: Int) -> Double {
        filledFrames += frameCount
        while filledFrames >= bucketFrames {
            filledFrames -= bucketFrames
            loudBucket = (loudBucket + 1) % loudBuckets
            loudHistory[loudBucket] = -.infinity
        }
        if let lufs = meter.lufs, meter.settled, meter.silentSeconds == 0 {
            loudHistory[loudBucket] = max(loudHistory[loudBucket], lufs)
            var loudest = -Double.infinity
            for i in 0..<loudBuckets { loudest = max(loudest, loudHistory[i]) }
            if lufs < loudest - quietGap { return min(gain, allowed) }
        }
        let rate = riseRate
        if !primed {
            primed = meter.lufs != nil && meter.settled
            return gain
        }
        return min(gain, allowed + rate * Double(frameCount) / sampleRate)
    }

    private func held(_ gain: Double, frameCount: Int) -> Double {
        newest = (newest + 1) % capacity
        history[newest] = (gain, frameCount)
        stored = min(stored + 1, capacity)

        var lowest = gain
        var age = 0
        var index = newest
        for _ in 1..<max(stored, 1) {
            age += history[index].frames
            if age > holdFrames { break }
            index = (index + capacity - 1) % capacity
            lowest = min(lowest, history[index].gain)
        }
        return lowest
    }
}
