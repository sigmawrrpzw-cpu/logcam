"""LogDash-L curve: the single source of truth for the maths.

The Swift app (LogDash/LogCurve.swift) uses the exact same constants.
If you change anything here, change it there too and re-run make_luts.py.

Input  : the iPhone's normal display-referred video value V (0..1, Rec.709-ish).
Step 1 : undo the Rec.709 OETF to get an approximate "linear" L (0..1).
Step 2 : log-encode L into the flat LogDash value Y between BLACK and WHITE.

Because every step is invertible, LogDash -> Rec.709 gives you back the
exact image the iPhone would have recorded normally (minus rounding).
"""
import math

K = 40.0        # log strength: higher = flatter / more shadow lift
BLACK = 0.035   # LogDash code value for 0 (lifted black, the "log look")
WHITE = 0.97    # LogDash code value for the iPhone's clip point
_LN1K = math.log1p(K)


def _clamp(x, lo=0.0, hi=1.0):
    return lo if x < lo else hi if x > hi else x


def rec709_to_linear(v):
    v = _clamp(v)
    if v < 0.081:
        return v / 4.5
    return ((v + 0.099) / 1.099) ** (1.0 / 0.45)


def linear_to_rec709(l):
    l = _clamp(l)
    if l < 0.018:
        return 4.5 * l
    return 1.099 * l ** 0.45 - 0.099


def encode(v):
    """Rec.709 video value -> LogDash value."""
    l = rec709_to_linear(v)
    return BLACK + (WHITE - BLACK) * math.log1p(K * l) / _LN1K


def decode(y):
    """LogDash value -> Rec.709 video value (what the .cube LUT does)."""
    n = (y - BLACK) / (WHITE - BLACK)
    l = math.expm1(n * _LN1K) / K
    return linear_to_rec709(l)


if __name__ == "__main__":
    print("V(709)  ->  LogDash   ->  back")
    for v in (0.0, 0.05, 0.1, 0.2, 0.3, 0.41, 0.5, 0.7, 0.9, 1.0):
        y = encode(v)
        print(f"{v:6.3f}  ->  {y:6.4f}  ->  {decode(y):6.4f}")
