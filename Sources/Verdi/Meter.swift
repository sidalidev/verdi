import Accelerate
import Foundation

/// Turns a scope into bars (log-spaced, 40 Hz to 16 kHz) and the strongest pitch.
final class Analyzer {
    static let bands = 28
    private let n = Scope.size
    private let fft: vDSP.FFT<DSPSplitComplex>
    private let window: [Float]
    private var samples: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var magnitudes: [Float]

    init() {
        fft = vDSP.FFT(log2n: vDSP_Length(log2(Double(Scope.size))), radix: .radix2, ofType: DSPSplitComplex.self)!
        window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: Scope.size, isHalfWindow: false)
        samples = [Float](repeating: 0, count: Scope.size)
        real = [Float](repeating: 0, count: Scope.size / 2)
        imag = [Float](repeating: 0, count: Scope.size / 2)
        magnitudes = [Float](repeating: 0, count: Scope.size / 2)
    }

    struct Reading {
        var bars: [Float]      // 0...1
        var pitch: Double?     // Hz, when one note clearly stands out
        var level: Float       // 0...1
    }

    func read(_ scope: Scope, sampleRate: Double) -> Reading {
        scope.snapshot(into: &samples)
        let rms = vDSP.rootMeanSquare(samples)
        vDSP.multiply(samples, window, result: &samples)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                samples.withUnsafeBytes { raw in
                    vDSP.convert(interleavedComplexVector: Array(raw.bindMemory(to: DSPComplex.self)), toSplitComplexVector: &split)
                }
                fft.forward(input: split, output: &split)
                vDSP.absolute(split, result: &magnitudes)
            }
        }
        magnitudes[0] = 0
        let binHz = sampleRate / Double(n)

        // Bars: the loudest bin in each log-spaced band, in decibels.
        var bars = [Float](repeating: 0, count: Self.bands)
        let low = log(40.0), high = log(16_000.0)
        for b in 0..<Self.bands {
            let f0 = exp(low + (high - low) * Double(b) / Double(Self.bands))
            let f1 = exp(low + (high - low) * Double(b + 1) / Double(Self.bands))
            let i0 = max(1, Int(f0 / binHz)), i1 = min(magnitudes.count - 1, max(i0 + 1, Int(f1 / binHz)))
            var peak: Float = 0
            for i in i0..<i1 { peak = max(peak, magnitudes[i]) }
            let db = 20 * log10(max(peak / Float(n / 4), 1e-6))
            bars[b] = min(1, max(0, (db + 60) / 60))
        }

        // Strongest pitch between 80 Hz and 2 kHz, refined between bins.
        var pitch: Double?
        let lo = Int(80 / binHz), hi = min(magnitudes.count - 2, Int(2000 / binHz))
        if rms > 0.003, lo < hi {
            var best = lo
            for i in lo...hi where magnitudes[i] > magnitudes[best] { best = i }
            let a = log(Double(magnitudes[best - 1]) + 1e-9), m = log(Double(magnitudes[best]) + 1e-9), c = log(Double(magnitudes[best + 1]) + 1e-9)
            let offset = 0.5 * (a - c) / (a - 2 * m + c)
            pitch = (Double(best) + (offset.isFinite ? offset : 0)) * binHz
        }
        return Reading(bars: bars, pitch: pitch, level: min(1, rms * 4))
    }
}
