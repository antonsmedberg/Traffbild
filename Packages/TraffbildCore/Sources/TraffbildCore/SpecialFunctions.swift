// Special functions for the tests and odds, ported from web/core.js so the two give
// the same numbers. A namespace keeps erf and erfc apart from the C library's.

import Foundation

public enum Special {
    private static let lanczos = [676.5203681218851, -1259.1392167224028, 771.32342877765313, -176.61502916214059,
                                  12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7]
    private static let tiny = 1e-300

    public static func logGamma(_ x: Double) -> Double {
        if x < 0.5 { return log(.pi / sin(.pi * x)) - logGamma(1 - x) }
        let z = x - 1
        var a = 0.99999999999980993
        for i in 0..<8 { a += lanczos[i] / (z + Double(i) + 1) }
        let t = z + 7.5
        return 0.5 * log(2 * .pi) + (z + 0.5) * log(t) - t + log(a)
    }

    /// Regularized lower incomplete gamma P(a, x): series below a + 1, continued fraction above.
    public static func gammaP(_ a: Double, _ x: Double) -> Double {
        if x <= 0 { return 0 }
        let front = exp(-x + a * log(x) - logGamma(a))
        if x < a + 1 {
            var term = 1 / a
            var sum = term
            var n = 1
            while n < 1000 && term > sum * 1e-16 {
                term *= x / (a + Double(n))
                sum += term
                n += 1
            }
            return min(1, sum * front)
        }
        var b = x + 1 - a
        var c = 1 / tiny
        var d = 1 / b
        var h = d
        for i in 1..<1000 {
            let an = -Double(i) * (Double(i) - a)
            b += 2
            d = an * d + b
            if abs(d) < tiny { d = tiny }
            c = b + an / c
            if abs(c) < tiny { c = tiny }
            d = 1 / d
            h *= d * c
            if abs(d * c - 1) < 1e-16 { break }
        }
        return max(0, 1 - front * h)
    }

    private static func betaFraction(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let qab = a + b
        var c = 1.0
        var d = 1 - qab * x / (a + 1)
        if abs(d) < tiny { d = tiny }
        d = 1 / d
        var h = d
        for m in 1..<1000 {
            let m = Double(m)
            let m2 = 2 * m
            for aa in [m * (b - m) * x / ((a - 1 + m2) * (a + m2)), -(a + m) * (qab + m) * x / ((a + m2) * (a + 1 + m2))] {
                d = 1 + aa * d
                if abs(d) < tiny { d = tiny }
                c = 1 + aa / c
                if abs(c) < tiny { c = tiny }
                d = 1 / d
                h *= d * c
            }
            if abs(d * c - 1) < 1e-16 { break }
        }
        return h
    }

    /// Regularized incomplete beta I_x(a, b) (continued fraction, Numerical Recipes 6.4).
    public static func betaI(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let front = exp(logGamma(a + b) - logGamma(a) - logGamma(b) + a * log(x) + b * log(1 - x))
        return x < (a + 1) / (a + b + 2) ? front * betaFraction(x, a, b) / a : 1 - front * betaFraction(1 - x, b, a) / b
    }

    /// Inverts an increasing CDF on [0, inf) by bisection.
    private static func invert(_ cdf: (Double) -> Double, _ p: Double) -> Double {
        var lo = 0.0
        var hi = 1.0
        while cdf(hi) < p { hi *= 2 }
        var i = 0
        while i < 200 && hi - lo > 1e-13 * hi {
            let mid = (lo + hi) / 2
            if cdf(mid) < p { lo = mid } else { hi = mid }
            i += 1
        }
        return (lo + hi) / 2
    }

    public static func fCdf(_ x: Double, _ d1: Double, _ d2: Double) -> Double {
        x <= 0 ? 0 : betaI(d1 * x / (d1 * x + d2), d1 / 2, d2 / 2)
    }

    public static func fQuantile(_ p: Double, _ d1: Double, _ d2: Double) -> Double {
        invert({ fCdf($0, d1, d2) }, p)
    }

    public static func chi2Cdf(_ x: Double, _ k: Double) -> Double {
        gammaP(k / 2, x / 2)
    }

    public static func chi2Quantile(_ p: Double, _ k: Double) -> Double {
        invert({ chi2Cdf($0, k) }, p)
    }

    /// Student's t distribution with `dof` degrees of freedom.
    public static func studentTCdf(_ t: Double, _ dof: Double) -> Double {
        let tail = 0.5 * betaI(dof / (dof + t * t), dof / 2, 0.5)
        return t >= 0 ? 1 - tail : tail
    }

    /// The t value below which a share `p` of Student's t lies; `invert` searches only
    /// upwards from 0, so the lower half comes from the symmetry.
    public static func studentTQuantile(_ p: Double, _ dof: Double) -> Double {
        if p == 0.5 { return 0 }
        return p > 0.5 ? invert({ studentTCdf($0, dof) }, p) : -invert({ studentTCdf($0, dof) }, 1 - p)
    }

    /// Complementary error function, relative error below 1.2e-7 (Numerical Recipes erfcc).
    public static func erfc(_ x: Double) -> Double {
        let z = abs(x)
        let t = 1 / (1 + 0.5 * z)
        var poly = 0.17087277
        for coefficient in [-0.82215223, 1.48851587, -1.13520398, 0.27886807, -0.18628806, 0.09678418, 0.37409196, 1.00002368] {
            poly = coefficient + t * poly
        }
        let r = t * exp(-z * z - 1.26551223 + t * poly)
        return x >= 0 ? r : 2 - r
    }

    public static func erf(_ x: Double) -> Double { 1 - erfc(x) }

    /// erf(u) - erf(v), without cancellation when both lie in the same tail.
    static func erfDifference(_ u: Double, _ v: Double) -> Double {
        if u >= 0 && v >= 0 { return erfc(v) - erfc(u) }
        if u <= 0 && v <= 0 { return erfc(-u) - erfc(-v) }
        return erf(u) - erf(v)
    }

    /// e^-|x| I0(x), the scaled modified Bessel function (Abramowitz and Stegun 9.8.1-2).
    static func besselI0Scaled(_ x: Double) -> Double {
        let ax = abs(x)
        if ax < 3.75 {
            let t = (ax / 3.75) * (ax / 3.75)
            return exp(-ax) * (1 + t * (3.5156229 + t * (3.0899424 + t * (1.2067492 + t * (0.2659732 + t * (0.0360768 + t * 0.0045813))))))
        }
        let t = 3.75 / ax
        let poly = 0.39894228 + t * (0.01328592 + t * (0.00225319 + t * (-0.00157565 + t * (0.00916281 + t * (-0.02057706
            + t * (0.02635537 + t * (-0.01647633 + t * 0.00392377)))))))
        return poly / ax.squareRoot()
    }
}
