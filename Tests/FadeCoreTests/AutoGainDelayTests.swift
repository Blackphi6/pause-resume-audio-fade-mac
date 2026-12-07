import XCTest
@testable import FadeCore

/// 出力が 0.35 秒遅れる状態で、実際に鳴る音の大きさを確認する
final class AutoGainDelayTests: XCTestCase {
    private let fs = 48_000.0

    /// (大きさ, 秒) の並びを 10ms ずつ流し、鳴った区間ごとの (元の大きさ, 出力ピーク dBFS) を返す
    private func play(_ parts: [(Double, Double)]) -> [(source: Double, peak: Double)] {
        let auto = AutoGain(sampleRate: fs, delay: 0.45)
        let frames = 480
        var buffered = [(Double, [Float])](repeating: (-200, [Float](repeating: 0, count: frames * 2)), count: 35)
        var t = 0
        return parts.flatMap { dbfs, seconds in
            (0..<Int((seconds * 100).rounded())).map { _ -> (source: Double, peak: Double) in
                let amplitude = pow(10, dbfs / 20)
                var input = [Float](repeating: 0, count: frames * 2)
                for f in 0..<frames {
                    let v = Float(amplitude * sin(2 * .pi * 1000 * Double(t) / fs))
                    input[f * 2] = v
                    input[f * 2 + 1] = v
                    t += 1
                }
                buffered.append((dbfs, input))
                var (source, output) = buffered.removeFirst()
                output.withUnsafeMutableBufferPointer { out in
                    auto.process(input: input, output: out.baseAddress!, frameCount: frames)
                }
                return (source, 20 * log10(Double(output.map(abs).max()!) + 1e-12))
            }
        }
    }

    private func loudest(_ heard: [(source: Double, peak: Double)], _ source: Double) -> Double {
        heard.filter { $0.source == source }.map(\.peak).max()!
    }

    // 上限は基準(-18)+6dB の -12
    func testShortPopInQuietSoundIsNotBoosted() {
        XCTAssertLessThan(loudest(play([(-60, 5), (-20, 0.1), (-60, 1)]), -20), -11)
    }

    func testLoudSoundWithoutGapStartsAlreadyLowered() {
        XCTAssertLessThan(loudest(play([(-60, 5), (-10, 1)]), -10), -11)
    }

    func testQuietSoundIsStillRaised() {
        let heard = play([(-10, 3), (-200, 13), (-60, 20)])
        XCTAssertEqual(heard.last!.peak, -18, accuracy: 1)
    }
}
