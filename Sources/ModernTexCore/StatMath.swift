import Foundation

/// Special functions needed to recompute p-values for the deterministic stats checker
/// (statcheck-style). Pure Swift implementations of the log-gamma, regularized incomplete
/// beta, and regularized incomplete gamma functions (Numerical Recipes algorithms), plus the
/// tail probabilities for the normal, t, F, χ², and correlation tests.
public enum StatMath {

    /// Natural log of the gamma function (Lanczos approximation).
    public static func lgamma(_ x: Double) -> Double {
        let cof = [76.18009172947146, -86.50532032941677, 24.01409824083091,
                   -1.231739572450155, 0.1208650973866179e-2, -0.5395239384953e-5]
        var y = x
        let tmp0 = x + 5.5
        let tmp = tmp0 - (x + 0.5) * Foundation.log(tmp0)
        var ser = 1.000000000190015
        for c in cof { y += 1; ser += c / y }
        return -tmp + Foundation.log(2.5066282746310005 * ser / x)
    }

    /// Regularized incomplete beta function I_x(a, b).
    public static func incompleteBeta(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        let bt = exp(lgamma(a + b) - lgamma(a) - lgamma(b)
                     + a * Foundation.log(x) + b * Foundation.log(1 - x))
        if x < (a + 1) / (a + b + 2) {
            return bt * betacf(x, a, b) / a
        } else {
            return 1 - bt * betacf(1 - x, b, a) / b
        }
    }

    private static func betacf(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let eps = 3.0e-12, fpmin = 1.0e-300
        let qab = a + b, qap = a + 1, qam = a - 1
        var c = 1.0
        var d = 1 - qab * x / qap
        if abs(d) < fpmin { d = fpmin }
        d = 1 / d
        var h = d
        for m in 1...200 {
            let m2 = Double(2 * m), md = Double(m)
            var aa = md * (b - md) * x / ((qam + m2) * (a + m2))
            d = 1 + aa * d; if abs(d) < fpmin { d = fpmin }
            c = 1 + aa / c; if abs(c) < fpmin { c = fpmin }
            d = 1 / d; h *= d * c
            aa = -(a + md) * (qab + md) * x / ((a + m2) * (qap + m2))
            d = 1 + aa * d; if abs(d) < fpmin { d = fpmin }
            c = 1 + aa / c; if abs(c) < fpmin { c = fpmin }
            d = 1 / d
            let del = d * c; h *= del
            if abs(del - 1) < eps { break }
        }
        return h
    }

    /// Regularized upper incomplete gamma Q(a, x) = 1 - P(a, x).
    public static func gammaQ(_ a: Double, _ x: Double) -> Double {
        if x < 0 || a <= 0 { return .nan }
        if x == 0 { return 1 }
        if x < a + 1 {
            return 1 - gammaSeries(a, x)
        } else {
            return gammaContinuedFraction(a, x)
        }
    }

    private static func gammaSeries(_ a: Double, _ x: Double) -> Double {
        var ap = a, sum = 1 / a, del = 1 / a
        for _ in 0..<300 {
            ap += 1; del *= x / ap; sum += del
            if abs(del) < abs(sum) * 3.0e-12 { break }
        }
        return sum * exp(-x + a * Foundation.log(x) - lgamma(a))
    }

    private static func gammaContinuedFraction(_ a: Double, _ x: Double) -> Double {
        let fpmin = 1.0e-300, eps = 3.0e-12
        var b = x + 1 - a, c = 1 / fpmin
        var d = 1 / b, h = d
        for i in 1..<300 {
            let an = -Double(i) * (Double(i) - a)
            b += 2
            d = an * d + b; if abs(d) < fpmin { d = fpmin }
            c = b + an / c; if abs(c) < fpmin { c = fpmin }
            d = 1 / d
            let del = d * c; h *= del
            if abs(del - 1) < eps { break }
        }
        return exp(-x + a * Foundation.log(x) - lgamma(a)) * h
    }

    // MARK: - Tail probabilities (two-tailed where applicable)

    /// Two-tailed p-value for a standard normal z.
    public static func normalTwoTailedP(z: Double) -> Double {
        erfc(abs(z) / 1.4142135623730951)
    }

    /// Two-tailed p-value for Student's t with df degrees of freedom.
    public static func tTwoTailedP(t: Double, df: Double) -> Double {
        guard df > 0 else { return .nan }
        return incompleteBeta(df / (df + t * t), df / 2, 0.5)
    }

    /// Upper-tail p-value for an F statistic with (df1, df2).
    public static func fUpperP(f: Double, df1: Double, df2: Double) -> Double {
        guard f > 0, df1 > 0, df2 > 0 else { return .nan }
        return incompleteBeta(df2 / (df2 + df1 * f), df2 / 2, df1 / 2)
    }

    /// Upper-tail p-value for χ² with df degrees of freedom.
    public static func chiSquareUpperP(chi2: Double, df: Double) -> Double {
        guard chi2 >= 0, df > 0 else { return .nan }
        return gammaQ(df / 2, chi2 / 2)
    }

    /// Two-tailed p-value for a Pearson correlation r with df = N - 2.
    public static func correlationTwoTailedP(r: Double, df: Double) -> Double {
        guard df > 0, abs(r) < 1 else { return abs(r) >= 1 ? 0 : .nan }
        let t = r * sqrt(df / (1 - r * r))
        return tTwoTailedP(t: t, df: df)
    }
}
