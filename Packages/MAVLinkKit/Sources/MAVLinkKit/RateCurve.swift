// Own implementation of the published Acro expo curve y = (1 - e)·x / (1 - e·|x|) (ArduPilot documentation of ACRO_RP_EXPO /
// ACRO_Y_EXPO; a one-line mathematical formula, written here without copying ArduPilot source). Pure functions, no I/O.
// See docs/CLEANROOM_LOG.md (FA-07).

import Foundation

/// P-05: the Rates page used a cubic curve that does not match ArduPilot. The real stick curve is
/// `(1 - e) * x / (1 - e * |x|)`.
public enum RateCurve {
    /// ArduPilot `input_expo`. `x` is the stick deflection (-1...1, clamped), `expo` the ACRO_*_EXPO value.
    /// expo >= 0.95 is treated as linear (ArduPilot limits expo to < 0.95 so the denominator never reaches 0).
    public static func inputExpo(_ x: Double, expo: Double) -> Double {
        let v = min(max(x, -1), 1)
        if !expo.isFinite || expo >= 0.95 { return v }
        let e = max(expo, -1.0) // keeps (1 - e*|x|) positive for any sane negative expo
        return (1 - e) * v / (1 - e * abs(v))
    }

    /// Rate in deg/s at stick deflection `x` (0...1) for a maximum rate `maxRate`.
    public static func rate(_ x: Double, maxRate: Double, expo: Double) -> Double {
        maxRate * inputExpo(x, expo: expo)
    }
}
