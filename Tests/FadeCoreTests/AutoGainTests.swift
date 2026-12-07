import XCTest
@testable import FadeCore

final class AutoGainTests: XCTestCase {
    private let fs = 48_000.0

    /// 1kHz 正弦波を 10ms ずつ流し、最後の 1 秒の出力ピーク(dBFS)を返す
    @discardableResult
    private func feed(_ auto: AutoGain, _ dbfs: Double, seconds: Double) -> Double {
        let amplitude = pow(10, dbfs / 20)
        let frames = 480
        let blocks = Int((seconds * 100).rounded())
        var peak: Float = 0
        var t = 0
        for block in 0..<blocks {
            var input = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                let v = Float(amplitude * sin(2 * .pi * 1000 * Double(t) / fs))
                input[f * 2] = v
                input[f * 2 + 1] = v
                t += 1
            }
            var output = input
            output.withUnsafeMutableBufferPointer { out in
                auto.process(input: input, output: out.baseAddress!, frameCount: frames)
            }
            if block >= blocks - 100 { peak = max(peak, output.map(abs).max()!) }
        }
        return 20 * log10(Double(peak) + 1e-12)
    }

    func testQuietAndLoudSourcesEndAtSameLevel() {
        let quiet = feed(AutoGain(sampleRate: fs), -30, seconds: 10)
        let loud = feed(AutoGain(sampleRate: fs), -10, seconds: 10)
        XCTAssertEqual(quiet, loud, accuracy: 0.7)
        XCTAssertEqual(loud, -18, accuracy: 0.7)
    }

    /// 上げるのはゆっくり、下げるのはすぐ
    func testBoostAndCutAreBothQuickAfterPause() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -10, seconds: 5)
        XCTAssertEqual(auto.gainDB, -8, accuracy: 0.7)
        feed(auto, -200, seconds: 14)
        feed(auto, -30, seconds: 9)
        XCTAssertEqual(auto.gainDB, 12, accuracy: 0.7)
        feed(auto, -200, seconds: 2)
        feed(auto, -10, seconds: 0.5)
        XCTAssertEqual(auto.gainDB, -8, accuracy: 0.7)
    }

    /// 一時停止せずに切り替わると、上げるのはゆっくり、下げるのはすぐ
    func testSwitchWithoutPauseSettlesWithinSeconds() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -10, seconds: 5)
        feed(auto, -40, seconds: 26)   // 12 秒は上げず、そのあと上げる
        XCTAssertEqual(auto.gainDB, 22, accuracy: 0.7)
        feed(auto, -10, seconds: 0.4)
        XCTAssertEqual(auto.gainDB, -8, accuracy: 1)
    }

    /// 大きい音のあとの静かな場面（直近 12 秒の最大から 15LU 以上小さい）は持ち上げない
    func testQuietSceneAfterLoudSoundIsNotBoosted() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -10, seconds: 5)
        feed(auto, -45, seconds: 6)
        XCTAssertLessThanOrEqual(auto.gainDB, 0)
    }

    /// 環境音だけの動画のように、最初から小さい音は持ち上げる
    func testQuietVideoFromTheStartIsBoosted() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -60, seconds: 20)
        XCTAssertGreaterThan(auto.gainDB, 40)
    }

    /// 大きい音から 12 秒以上空けば、とても小さい動画も持ち上げる
    func testVeryQuietVideoLongAfterLoudOneIsBoosted() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -8, seconds: 5)
        feed(auto, -200, seconds: 14)
        for _ in 0..<16 {
            feed(auto, -58, seconds: 0.4)
            feed(auto, -66, seconds: 0.6)
        }
        XCTAssertGreaterThan(auto.gainDB, 36)
    }

    /// 大きく持ち上げた後に一時停止して大きい音が来ても、持ち上げたまま鳴らさない
    func testNoStaleBoostAfterPause() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -60, seconds: 15)
        XCTAssertGreaterThan(auto.gainDB, 36)
        feed(auto, -200, seconds: 2)
        XCTAssertLessThanOrEqual(auto.gainDB, 0)
        feed(auto, -6, seconds: 0.1)
        XCTAssertLessThanOrEqual(auto.gainDB, 0)
    }

    func testLimiterKeepsSuddenLoudSoundUnderCeiling() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -33, seconds: 10)
        XCTAssertLessThanOrEqual(feed(auto, 0, seconds: 0.1), -0.9)
    }

    /// 静かな動画の中の一瞬の物音ではゲインを下げない
    func testSingleClickDoesNotDuck() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -32, seconds: 5)
        feed(auto, -8, seconds: 0.1)
        feed(auto, -32, seconds: 0.2)
        XCTAssertEqual(auto.gainDB, 14, accuracy: 1)
    }

    /// 話し声の抑揚ではゲインが揺れない
    func testSpeechDoesNotPump() {
        let auto = AutoGain(sampleRate: fs)
        var seen: [Double] = []
        for i in 0..<60 {
            feed(auto, i % 2 == 0 ? -14 : -22, seconds: 0.4)
            if i >= 30 { seen.append(auto.gainDB) }
        }
        XCTAssertLessThan(seen.max()! - seen.min()!, 2)
    }

    /// 一時停止前後の短い立ち上がりだけで大きく持ち上げない
    func testShortPauseWithinSameVideoKeepsGainSteady() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -18, seconds: 10)
        feed(auto, -200, seconds: 1.5)
        feed(auto, -45, seconds: 0.1)
        feed(auto, -18, seconds: 1)
        XCTAssertEqual(auto.gainDB, 0, accuracy: 1.5)
    }
}
