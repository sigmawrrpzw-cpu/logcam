import Foundation

/// LogDash-L curve. Must match tools/logdash_curve.py exactly — the .cube LUTs are generated from that file.
/// Rec.709 video value -> approx linear -> log, placed between `black` and `white`.
enum LogCurve {
    static let k: Float = 40        // log strength
    static let black: Float = 0.035 // LogDash code for 0
    static let white: Float = 0.97  // LogDash code for the iPhone's clip point
    private static let ln1k = log1p(k)

    private static func clamp(_ x: Float) -> Float { min(max(x, 0), 1) }

    static func rec709ToLinear(_ v: Float) -> Float {
        let v = clamp(v)
        return v < 0.081 ? v / 4.5 : pow((v + 0.099) / 1.099, 1 / 0.45)
    }

    static func linearToRec709(_ l: Float) -> Float {
        let l = clamp(l)
        return l < 0.018 ? 4.5 * l : 1.099 * pow(l, 0.45) - 0.099
    }

    /// Rec.709 -> LogDash (what the app records)
    static func encode(_ v: Float) -> Float {
        black + (white - black) * log1p(k * rec709ToLinear(v)) / ln1k
    }

    /// LogDash -> Rec.709 (what LogDash_to_Rec709.cube does)
    static func decode(_ y: Float) -> Float {
        let n = (y - black) / (white - black)
        return linearToRec709(expm1(n * ln1k) / k)
    }

    /// RGBA float32 cube for CIColorCube; red changes fastest, like a .cube file.
    static func cubeData(size: Int, _ f: (Float) -> Float) -> Data {
        let table = (0..<size).map { f(Float($0) / Float(size - 1)) }
        var data = [Float](repeating: 0, count: size * size * size * 4)
        var i = 0
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    data[i] = table[r]; data[i + 1] = table[g]; data[i + 2] = table[b]; data[i + 3] = 1
                    i += 4
                }
            }
        }
        return data.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}
