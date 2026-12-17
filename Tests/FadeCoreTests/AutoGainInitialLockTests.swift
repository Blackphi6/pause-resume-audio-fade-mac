import XCTest
@testable import FadeCore

/// 初期判断モードを、アプリと同じ配線（先読み 350ms の FadeProcessor → AutoGain）で測る
final class AutoGainInitialLockTests: XCTestCase {
    private let fs = 48_000.0
    private let frames = 480  // 10ms

    private struct Run {
        var gain: [Double] = []   // 10ms ごとの gainDB
        var peak: Float = 0
        var ratioError = 0.0      // 出力の実倍率と gainDB の差の最大(dB)。上限抑えが働くと開く
        func at(_ seconds: Double) -> Double { gain[Int((seconds * 100).rounded()) - 1] }
        func range(_ from: Double, _ to: Double) -> (min: Double, max: Double) {
            let part = gain[Int((from * 100).rounded())..<min(Int((to * 100).rounded()), gain.count)]
            return (part.min()!, part.max()!)
        }
    }

    /// (LUFS, 秒) の並びを 1kHz ステレオ正弦波で流す。nil は完全な無音
    private func run(_ segments: [(lufs: Double?, seconds: Double)], tilt: Bool = false, hz: Double = 1000) -> Run {
        var settings = FadeSettings()
        settings.lookaheadMs = 350
        let fade = FadeProcessor(sampleRate: fs, channels: 2, settings: settings)
        let auto = AutoGain(sampleRate: fs, delay: AutoGain.holdSeconds(latency: Double(fade.latencyFrames) / fs),
                            tilt: tilt, initialLock: true)
        var result = Run(), t = 0
        for segment in segments {
            let amplitude = segment.lufs.map { pow(10, $0 / 20) } ?? 0
            for _ in 0..<Int((segment.seconds * 100).rounded()) {
                var input = [Float](repeating: 0, count: frames * 2)
                for f in 0..<frames {
                    let v = Float(amplitude * sin(2 * .pi * hz * Double(t) / fs))
                    input[f * 2] = v
                    input[f * 2 + 1] = v
                    t += 1
                }
                var delayed = [Float](repeating: 0, count: frames * 2)
                fade.process(input: input, output: &delayed, frameCount: frames)
                var output = delayed
                output.withUnsafeMutableBufferPointer { auto.process(input: input, output: $0.baseAddress!, frameCount: frames) }
                let before = delayed.map(abs).max()!, after = output.map(abs).max()!
                // ゲインが動いていないブロックだけ、実倍率と比べる
                if !tilt, before > 0.001, let previous = result.gain.last, abs(auto.gainDB - previous) < 0.001 {
                    result.ratioError = max(result.ratioError, abs(20 * log10(Double(after / before)) - auto.gainDB))
                }
                result.peak = max(result.peak, after)
                result.gain.append(auto.gainDB)
            }
        }
        return result
    }

    private func lufs(_ level: Double) -> Double {
        let meter = LoudnessMeter(sampleRate: fs)
        let amplitude = pow(10, level / 20)
        for t in 0..<Int(fs * 3) {
            let v = Float(amplitude * sin(2 * .pi * 1000 * Double(t) / fs))
            meter.add(v, v)
        }
        return meter.lufs!
    }

    /// 音の開始（onset 秒）から、ゲインが goal ±1dB に入るまでの秒数
    private func reach(_ run: Run, _ goal: Double, onset: Double) -> Double {
        let start = Int((onset * 100).rounded())
        let index = run.gain.indices.first { $0 >= start && abs(run.gain[$0] - goal) <= 1 }
        return index.map { Double($0 - start + 1) / 100 } ?? .infinity
    }

    private func report(_ name: String, _ run: Run, goal: Double, onset: Double) {
        let after = run.range(onset + 1.5, Double(run.gain.count) / 100)
        print(String(format: "初期判断 %@: 0.5s=%+.3f 1.0s=%+.3f 1.5s=%+.3f 到達=%.2fs 以後=%+.3f〜%+.3f ピーク=%.3f 倍率差=%.3f",
                     name, run.at(onset + 0.5), run.at(onset + 1.0), run.at(onset + 1.5), reach(run, goal, onset: onset),
                     after.min, after.max, run.peak, run.ratioError))
    }

    func testSceneLevelsAreAsNamed() {
        for level in [-45.0, -38, -28, -23, -18, -13] {
            XCTAssertEqual(lufs(level), level, accuracy: 0.2)
        }
    }

    func testSceneAConstantThenHolds() {
        let r = run([(nil, 1), (-28, 5), (-38, 10), (-28, 5), (-18, 10), (-28, 5)])
        report("場面A", r, goal: 10, onset: 1)
        XCTAssertLessThanOrEqual(reach(r, 10, onset: 1), 1.5)
        let after = r.range(2.5, 36)
        XCTAssertEqual(after.min, after.max, accuracy: 0.5)
        XCTAssertEqual(after.max, 10, accuracy: 1)
        XCTAssertLessThan(r.peak, 0.89)
        XCTAssertLessThan(r.ratioError, 0.1)
    }

    func testSceneBQuietIntroIsIgnored() {
        let r = run([(nil, 1), (-45, 3), (-23, 10)])
        report("場面B(起点は本編)", r, goal: 5, onset: 4)
        XCTAssertEqual(r.range(0, 4).max, 0)
        XCTAssertLessThanOrEqual(reach(r, 5, onset: 4), 1.5)
        XCTAssertEqual(r.gain.last!, 5, accuracy: 1)
    }

    func testSceneCLoudSource() {
        let r = run([(nil, 1), (-13, 10)])
        report("場面C", r, goal: -5, onset: 1)
        XCTAssertLessThanOrEqual(reach(r, -5, onset: 1), 1.5)
        let after = r.range(2.5, 11)
        XCTAssertEqual(after.min, after.max, accuracy: 0.5)
        XCTAssertEqual(after.max, -5, accuracy: 1)
    }

    func testShortSilenceKeepsGain() {
        let r = run([(-28, 3), (nil, 1), (-13, 3)])
        XCTAssertEqual(r.range(2, 7).min, 10, accuracy: 1)
        XCTAssertEqual(r.range(2, 7).max, 10, accuracy: 1)
    }

    /// 固定中の守りは上限抑えだけ。持ち上げた後の大きい音でも -1 dBFS を超えない
    func testPeakProtectionStaysActiveAfterLock() {
        let r = run([(-28, 3), (-3, 2)])
        print(String(format: "初期判断 固定後の大音量: G=%+.3f ピーク=%.3f", r.gain.last!, r.peak))
        XCTAssertLessThanOrEqual(r.peak, 0.892)
        XCTAssertEqual(r.gain.last!, 10, accuracy: 0.5)
    }

    func testLongSilenceJudgesAgain() {
        let r = run([(-28, 3), (nil, 3), (-13, 3), (nil, 3), (-28, 3)])
        print(String(format: "初期判断 再開: 無音3s後=%+.3f 次の音=%+.3f 次の無音3s後=%+.3f 次の音=%+.3f",
                     r.at(6), r.at(9), r.at(12), r.at(15)))
        XCTAssertEqual(r.at(6), 0)
        XCTAssertEqual(r.at(9), -5, accuracy: 1)
        XCTAssertEqual(r.at(12), r.at(9))   // 下げは無音中も保つ
        XCTAssertEqual(r.at(15), 10, accuracy: 1)
    }

    /// 傾斜と併用: 決めた G を帯域に配分する（上げるとき低域は G、高域は G/4）
    func testWorksWithTilt() {
        for (hz, share) in [(125.0, 1.0), (8000.0, 0.25)] {
            let plain = run([(-28, 5)], hz: hz), tilted = run([(-28, 5)], tilt: true, hz: hz)
            let g = plain.gain.last!
            XCTAssertEqual(tilted.gain.last!, g, accuracy: 0.001)
            let applied = lastGainDB(tilt: true, hz: hz)
            print(String(format: "初期判断 傾斜併用 %.0fHz: G=%+.3f 実測=%+.3f", hz, g, applied))
            XCTAssertEqual(applied, g * share, accuracy: 1)
        }
    }

    /// 遅延なしの配線で、定常音の最後の 10ms の実倍率(dB)
    private func lastGainDB(tilt: Bool, hz: Double) -> Double {
        let auto = AutoGain(sampleRate: fs, tilt: tilt, initialLock: true)
        let amplitude = pow(10, -28.0 / 20)
        var ratio = 0.0, t = 0
        for _ in 0..<500 {
            var input = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                let v = Float(amplitude * sin(2 * .pi * hz * Double(t) / fs))
                input[f * 2] = v
                input[f * 2 + 1] = v
                t += 1
            }
            var output = input
            output.withUnsafeMutableBufferPointer { auto.process(input: input, output: $0.baseAddress!, frameCount: frames) }
            ratio = Double(output.map(abs).max()! / input.map(abs).max()!)
        }
        return 20 * log10(ratio)
    }
}
