import XCTest
@testable import FadeCore

/// 静かな前置きから本編の大音量へ切れ目なく入る曲（実測した 50ms ごとの大きさ）で、急な大音量にならないことを確認する
final class AutoGainIntroTests: XCTestCase {
    /// プレーヤー音量を掛ける前の RMS(dBFS)。冒頭 11 秒ぶん
    private let measured = """
    -62 -54 -57 -54 -54 -53 -59 -57 -58 -60 -62 -59 -57 -60 -58 -54 -53 -51 -49 -53 -52 -35 -46 -46 -47 -43 -43 -45 -46 -53 -46 -33 -31 -26 -25 -32 -40 -43 -47 -48
    -50 -48 -31 -33 -46 -50 -53 -58 -50 -52 -61 -55 -27 -24 -27 -33 -20 -23 -24 -29 -38 -45 -46 -50 -50 -52 -54 -51 -47 -48 -52 -55 -54 -53 -52 -58 -53 -56 -53 -50
    -51 -54 -53 -54 -54 -49 -49 -50 -45 -50 -50 -48 -48 -51 -51 -54 -54 -53 -57 -55 -57 -58 -57 -59 -53 -40 -47 -48 -50 -49 -50 -48 -49 -49 -46 -51 -49 -41 -44 -47
    -49 -53 -55 -58 -39 -24 -28 -42 -45 -48 -39 -44 -37 -44 -47 -52 -41 -25 -29 -37 -40 -47 -50 -49 -48 -54 -62 -54 -35 -30 -39 -46 -54 -47 -32 -30 -44 -44 -53 -45
    -39 -30 -37 -46 -48 -44 -29 -33 -30 -23 -14 -11 -4 -6 -10 -11 -5 -12 -4 -9 -7 -5 -10 -9 -5 -13 -5 -6 -8 -5 -7 -12 -9 -11 -17 -5 -4 -9 -12 -14
    -18 -6 -11 -7 -4 -6 -9 -11 -16 -6 -5 -12 -6 -5 -14 -8 -8 -15 -5 -6 -6 -5 -5 -8 -6 -11 -8 -5 -7 -10 -6 -10 -5 -8 -12 -5 -5 -10 -6 -14
    """

    func testQuietIntroThenLoudMusicNeverBurstsOut() {
        let fs = 48_000.0
        // 実測値からプレーヤーの音量(-7.4dB)を引き、正弦波のピークに直す(+3dB)
        let source = measured.split(whereSeparator: \.isWhitespace).map { Double($0)! - 7.4 + 3 }
        let auto = AutoGain(sampleRate: fs, delay: 0.45)
        let frames = 480
        let silence = [Float](repeating: 0, count: frames * 2)
        var buffered = [[Float]](repeating: silence, count: 35)
        var loudest = -200.0
        var t = 0
        for dbfs in source.flatMap({ Array(repeating: $0, count: 5) }) {
            var input = silence
            for f in 0..<frames {
                let v = Float(pow(10, dbfs / 20) * sin(2 * .pi * 1000 * Double(t) / fs))
                input[f * 2] = v
                input[f * 2 + 1] = v
                t += 1
            }
            buffered.append(input)
            var output = buffered.removeFirst()
            output.withUnsafeMutableBufferPointer { out in
                auto.process(input: input, output: out.baseAddress!, frameCount: frames)
            }
            loudest = max(loudest, 20 * log10(Double(output.map(abs).max()!) + 1e-12))
        }
        // 基準(-18)を 6dB より大きく超える瞬間がない（測定誤差と区間内の傾斜で 1.5dB の余裕）
        XCTAssertLessThan(loudest, -10.5)
    }
}
