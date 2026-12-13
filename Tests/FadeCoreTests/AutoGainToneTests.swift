import XCTest
@testable import FadeCore

/// アプリと同じ配線（先読み 350ms の FadeProcessor の出力に、遅延前の入力で測った AutoGain を掛ける）で、
/// 低域の持続音と高域の打撃音に掛かるゲインがそろうことを確認する
final class AutoGainToneTests: XCTestCase {
    private let fs = 48_000.0

    /// 80Hz の持続音と、period 秒ごとに減衰する 6kHz の打撃音を流し、後半 10 秒の (高域 - 低域) の実効ゲイン差(dB)を返す
    private func tilt(bassDB: Double, hitDB: Double, period: Double) -> Double {
        var settings = FadeSettings()
        settings.lookaheadMs = 350
        let fade = FadeProcessor(sampleRate: fs, channels: 2, settings: settings)
        let lag = fade.latencyFrames
        let auto = AutoGain(sampleRate: fs, delay: AutoGain.holdSeconds(latency: Double(lag) / fs))
        let frames = 512
        var lows: [Double] = [], highs: [Double] = []
        var lowIn = 0.0, lowOut = 0.0, highIn = 0.0, highOut = 0.0
        for block in 0..<Int(20 * fs) / frames {
            var input = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                let time = Double(block * frames + f) / fs
                let low = pow(10, bassDB / 20) * sin(2 * .pi * 80 * time)
                let high = pow(10, hitDB / 20) * exp(-time.truncatingRemainder(dividingBy: period) / 0.015)
                    * sin(2 * .pi * 6000 * time)
                lows.append(low)
                highs.append(high)
                input[f * 2] = Float(low + high)
                input[f * 2 + 1] = input[f * 2]
            }
            var delayed = [Float](repeating: 0, count: frames * 2)
            fade.process(input: input, output: &delayed, frameCount: frames)
            var output = delayed
            output.withUnsafeMutableBufferPointer { auto.process(input: input, output: $0.baseAddress!, frameCount: frames) }
            guard block * frames >= Int(10 * fs) else { continue }
            for f in 0..<frames where abs(delayed[f * 2]) > 1e-4 {
                let source = block * frames + f - lag
                let gain = Double(output[f * 2] / delayed[f * 2])
                lowIn += lows[source] * lows[source]
                lowOut += gain * gain * lows[source] * lows[source]
                highIn += highs[source] * highs[source]
                highOut += gain * gain * highs[source] * highs[source]
            }
        }
        return 10 * log10(highOut / highIn) - 10 * log10(lowOut / lowIn)
    }

    /// 打撃音のたびにゲインが下がって戻ると、アタックだけが沈んで高域が落ちる（以前は -7dB）
    func testRhythmicHitsKeepTheirHighs() {
        XCTAssertEqual(tilt(bassDB: -34, hitDB: -16, period: 1.0), 0, accuracy: 1)
        XCTAssertEqual(tilt(bassDB: -24, hitDB: -8, period: 1.0), 0, accuracy: 1)
    }
}
