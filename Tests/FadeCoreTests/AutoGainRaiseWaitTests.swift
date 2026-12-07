import XCTest
@testable import FadeCore

/// 大きい音のあとは、上げるのはゆっくり、下げるのはすぐことを確認する
final class AutoGainRaiseWaitTests: XCTestCase {
    private let fs = 48_000.0

    /// 1kHz 正弦波を 10ms ずつ流す
    private func feed(_ auto: AutoGain, _ dbfs: Double, seconds: Double) {
        let frames = 480
        let amplitude = pow(10, dbfs / 20)
        var t = 0
        for _ in 0..<Int((seconds * 100).rounded()) {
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
        }
    }

    func testRiseIsGradual() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -10, seconds: 5)
        feed(auto, -200, seconds: 14)
        feed(auto, -40, seconds: 3)   // 3dB/秒なので、0 から 9dB 前後しか上がらない
        XCTAssertGreaterThan(auto.gainDB, 0)
        XCTAssertLessThan(auto.gainDB, 12)
        feed(auto, -40, seconds: 12)
        XCTAssertEqual(auto.gainDB, 22, accuracy: 0.7)
    }

    func testFirstMeasurementIsAppliedAtOnce() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -40, seconds: 1.5)   // 聞き始めの上限 +12 dB まで一気に
        XCTAssertGreaterThan(auto.gainDB, 12)
    }

    func testLoudSoundIsLoweredWithoutWaiting() {
        let auto = AutoGain(sampleRate: fs)
        feed(auto, -40, seconds: 15)
        feed(auto, -10, seconds: 0.4)
        XCTAssertEqual(auto.gainDB, -8, accuracy: 1)
    }
}
