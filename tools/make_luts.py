"""Writes the LogDash LUTs into ../luts/.

  py tools\\make_luts.py

LogDash_to_Rec709_65.cube   3D, 65 points  - use this in DaVinci Resolve / ffmpeg lut3d
LogDash_to_Rec709_1D.cube   1D, 4096 points - most precise (Resolve 1D LUT / ffmpeg lut1d)
Rec709_to_LogDash_65.cube   3D, the forward curve - only for testing (round-trip check)
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import logdash_curve as c  # noqa: E402

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "luts")


def write_3d(path, title, fn, size=65):
    with open(path, "w", newline="\n") as f:
        f.write(f'TITLE "{title}"\n')
        f.write(f"# LogDash-L  K={c.K} BLACK={c.BLACK} WHITE={c.WHITE}\n")
        f.write(f"LUT_3D_SIZE {size}\n")
        f.write("DOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n")
        table = [fn(i / (size - 1)) for i in range(size)]
        # .cube order: red changes fastest, then green, then blue
        for b in range(size):
            for g in range(size):
                for r in range(size):
                    f.write(f"{table[r]:.6f} {table[g]:.6f} {table[b]:.6f}\n")


def write_1d(path, title, fn, size=4096):
    with open(path, "w", newline="\n") as f:
        f.write(f'TITLE "{title}"\n')
        f.write(f"# LogDash-L  K={c.K} BLACK={c.BLACK} WHITE={c.WHITE}\n")
        f.write(f"LUT_1D_SIZE {size}\n")
        f.write("DOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n")
        for i in range(size):
            v = fn(i / (size - 1))
            f.write(f"{v:.6f} {v:.6f} {v:.6f}\n")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    write_3d(os.path.join(OUT, "LogDash_to_Rec709_65.cube"), "LogDash-L to Rec709", c.decode)
    write_1d(os.path.join(OUT, "LogDash_to_Rec709_1D.cube"), "LogDash-L to Rec709 1D", c.decode)
    write_3d(os.path.join(OUT, "Rec709_to_LogDash_65.cube"), "Rec709 to LogDash-L (test only)", c.encode)
    print("LUTs written to", os.path.abspath(OUT))
