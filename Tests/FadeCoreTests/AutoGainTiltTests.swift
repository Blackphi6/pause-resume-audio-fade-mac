import XCTest
@testable import FadeCore

/// ラウドネス傾斜の帯域別ゲインを、アプリと同じ配線（先読み 350ms の FadeProcessor → AutoGain）で測る
final class AutoGainTiltTests: XCTestCase {
    private let fs = 48_000.0
    private let bands: [Double] = [125, 250, 500, 1000, 2000, 4000, 8000]

    /// 設計の傾斜: 250Hz 以下は低域のゲイン、4kHz 以上は高域のゲイン、その間は対数周波数で直線
    private func design(_ hz: Double, _ gainDB: Double) -> Double {
        let ends = AutoGain.tiltGains(gainDB)
        let t = min(1, max(0, log2(hz / 250) / 4))
        return ends.low + (ends.high - ends.low) * t
    }

    /// 7 帯域の定常音を同時に流し、最後の 1 秒の帯域別ゲイン(dB)・全体ゲイン G・入出力の LUFS を返す
    private func measure(toneDB: Double, tilt: Bool) -> (bands: [Double], g: Double, inLUFS: Double, outLUFS: Double) {
        var settings = FadeSettings()
        settings.lookaheadMs = 350
        let fade = FadeProcessor(sampleRate: fs, channels: 2, settings: settings)
        let auto = AutoGain(sampleRate: fs, delay: AutoGain.holdSeconds(latency: Double(fade.latencyFrames) / fs),
                            tilt: tilt)
        let outMeter = LoudnessMeter(sampleRate: fs)
        let amplitude = pow(10, toneDB / 20)
        let frames = 480, total = 2000, window = 100   // 20 秒流して最後の 1 秒を測る（全帯域が整数周期）
        var inSum = [(Double, Double)](repeating: (0, 0), count: bands.count), outSum = inSum
        var peak: Float = 0, minG = Double.infinity, maxG = -Double.infinity
        for block in 0..<total {
            var input = [Float](repeating: 0, count: frames * 2)
            for f in 0..<frames {
                let time = Double(block * frames + f) / fs
                var v = 0.0
                for (i, hz) in bands.enumerated() { v += amplitude * sin(2 * .pi * hz * time + Double(i * i)) }
                input[f * 2] = Float(v)
                input[f * 2 + 1] = Float(v)
            }
            var delayed = [Float](repeating: 0, count: frames * 2)
            fade.process(input: input, output: &delayed, frameCount: frames)
            var output = delayed
            output.withUnsafeMutableBufferPointer { auto.process(input: input, output: $0.baseAddress!, frameCount: frames) }
            for f in 0..<frames { outMeter.add(output[f * 2], output[f * 2 + 1]) }
            guard block >= total - window else { continue }
            minG = min(minG, auto.gainDB)
            maxG = max(maxG, auto.gainDB)
            peak = max(peak, output.map(abs).max()!)
            for f in 0..<frames {
                let time = Double(block * frames + f) / fs
                for (i, hz) in bands.enumerated() {
                    let s = sin(2 * .pi * hz * time), c = cos(2 * .pi * hz * time)
                    inSum[i] = (inSum[i].0 + Double(delayed[f * 2]) * s, inSum[i].1 + Double(delayed[f * 2]) * c)
                    outSum[i] = (outSum[i].0 + Double(output[f * 2]) * s, outSum[i].1 + Double(output[f * 2]) * c)
                }
            }
        }
        XCTAssertLessThan(peak, 0.89, "上限抑えが働くと帯域の測定にならない")
        XCTAssertEqual(minG, maxG, accuracy: 0.05, "ゲインが定常になっていない")
        let gains = bands.indices.map {
            20 * log10(hypot(outSum[$0].0, outSum[$0].1) / hypot(inSum[$0].0, inSum[$0].1))
        }
        return (gains, auto.gainDB, auto.inputLUFS!, outMeter.lufs!)
    }

    func testTiltGains() {
        XCTAssertEqual(AutoGain.tiltGains(10).low, 10)
        XCTAssertEqual(AutoGain.tiltGains(10).high, 2.5)
        XCTAssertEqual(AutoGain.tiltGains(-10).low, -2.5)
        XCTAssertEqual(AutoGain.tiltGains(-10).high, -10)
        XCTAssertEqual(AutoGain.tiltGains(0).low, 0)
        XCTAssertEqual(AutoGain.tiltGains(0).high, 0)
    }

    /// 傾斜ありは設計との差が ±1dB、なし（既定）は全帯域が同じゲイン ±0.1dB
    func testBandGains() {
        for (name, toneDB, expected) in [("上げ", -37.74, 10.0), ("下げ", -17.74, -10.0)] {
            for tilt in [false, true] {
                let m = measure(toneDB: toneDB, tilt: tilt)
                print(String(format: "傾斜計測 %@ %@ G=%+.2f 入力=%.2fLUFS 出力=%.2fLUFS",
                             name, tilt ? "オン" : "オフ", m.g, m.inLUFS, m.outLUFS))
                XCTAssertEqual(m.g, expected, accuracy: 1)
                for (hz, gain) in zip(bands, m.bands) {
                    let want = tilt ? design(hz, m.g) : m.g
                    print(String(format: "傾斜計測 %5.0fHz 実測=%+.3f 設計=%+.3f 差=%+.3f", hz, gain, want, gain - want))
                    XCTAssertEqual(gain, want, accuracy: tilt ? 1 : 0.1, "\(name) \(hz)Hz")
                }
            }
        }
    }
}
