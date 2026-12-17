import Foundation

/// 実験: 再生の出だしだけでゲインを決めて固定する。
/// 音が出てから、小さすぎない 50ms ブロックを 1 秒ぶん集めて判断する。2 秒以上の無音を挟んだら判断し直す。
/// オーディオスレッドから呼ぶため、メモリ確保をしない。
struct InitialGain {
    private let target: Double                  // そろえる先の LUFS
    private let range: ClosedRange<Double>
    private let floorLUFS = -40.0       // これ以下は静かなイントロとみなし、判断材料にしない
    private let neededBlocks = 20       // 50ms × 20 = 1 秒
    private let restartSilence = 2.0
    private let rampSeconds = 0.25      // 判断の 1 秒と合わせて、音の開始から 1.5 秒以内に届かせる

    private var seen = 0
    private var power = 0.0, count = 0
    private var goal = 0.0, rate = 0.0  // rate は dB/秒
    private var db = 0.0

    init(target: Double, range: ClosedRange<Double>) {
        self.target = target
        self.range = range
    }

    /// meter に 1 フレーム足すたびに呼ぶ。新しい 50ms ブロックができた時だけ働く
    mutating func observe(_ meter: LoudnessMeter) {
        guard meter.blocks != seen else { return }
        seen = meter.blocks
        if meter.silentSeconds >= restartSilence - 0.025 {
            power = 0
            count = 0
            // 次の判断まで持ち上げない（下げは保つ）。出力も無音なので段差は聞こえない
            db = min(db, 0)
            goal = db
            return
        }
        guard count < neededBlocks, meter.silentSeconds == 0, meter.latest > floorLUFS else { return }
        power += pow(10, meter.latest / 10)
        count += 1
        guard count == neededBlocks else { return }
        let loudness = 10 * log10(power / Double(count))
        goal = min(max(target - loudness, range.lowerBound), range.upperBound)
        rate = abs(goal - db) / rampSeconds
    }

    mutating func advance(seconds: Double) -> Double {
        let step = rate * seconds
        db += min(max(goal - db, -step), step)
        return db
    }
}
