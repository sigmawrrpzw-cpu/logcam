# Log Dash — a flat "log-style" camera for iPhone 11 (and other non-Apple-Log iPhones)

Log Dash records the iPhone's camera through a custom **LogDash-L** curve. You get a flat, lifted-black image you can grade, a matching LUT that turns it back into normal Rec.709, and the manual controls that matter for highlights.

| Folder | What's in it |
|---|---|
| `LogDash/` | Swift app (SwiftUI + AVFoundation + Core Image on Metal) |
| `luts/LogDash_to_Rec709_65.cube` | **The LUT to use** in DaVinci Resolve (free) and ffmpeg (3D, 65 points) |
| `luts/LogDash_to_Rec709_1D.cube` | Same curve as a 1D LUT with 4096 points, the most precise version |
| `luts/Rec709_to_LogDash_65.cube` | The forward curve. Only used for testing |
| `tools/logdash_curve.py` | The curve maths. This is the single source of truth, and the app uses the same constants |
| `tools/make_luts.py` | Regenerates the LUTs (`py tools\make_luts.py`) |
| `tools/roundtrip_test.ps1` | Shows that the LUT pair round-trips, and how 8-bit compares with 10-bit |
| `tools/logdash_to_709.ps1` | Converts a Log Dash clip to Rec.709 with ffmpeg, for your edit pipeline |
| `project.yml`, `.github/workflows/build-ipa.yml` | Builds the app on a GitHub-hosted Mac, so you don't need one |
| `docs/BUILD_AND_INSTALL.md` | **Start here**: Windows → GitHub Actions → Sideloadly → iPhone |
| `docs/TEST_PLAN.md` | What to check on the iPhone 11 |

## What the app does

- **Real-time LogDash-L curve** on every frame (a Core Image colour cube on the GPU). It writes with `AVAssetWriter` to a `.mov`:
  - **Codecs:** HEVC 10-bit (only if the phone has a hardware Main10 encoder, which the app checks at launch), HEVC 8-bit, or H.264.
  - **Format:** 1080p or 4K at 24/25/30 fps, 10–200 Mbps (defaults: 50 Mbps at 1080p, 120 Mbps at 4K).
  - **Audio:** 24-bit PCM.
- **Preview** goes through the *same* LUT you'll use in Resolve. The **709 / FLAT** button switches to the raw log image.
- **Exposure:**
  - Auto with EV bias. The default is **−1.0 EV**, to protect highlights.
  - **Highlight protect** keeps pulling exposure down until less than 0.3 % of the frame is clipping. It freezes while you record, so exposure doesn't pump.
  - Full manual ISO and shutter, with a 180° preset.
  - **Lock current** copies what auto exposure picked into manual.
- **White balance:** auto, lock-current, or locked Kelvin (2500–8000 K, with 3200/4300/5600/6500 presets).
- **Focus:** continuous AF, or a manual lens-position slider.
- **Zebras + CLIP %:** these are measured on max(R,G,B) of the *normal* image, so one clipped channel (a blown sky) still triggers them. The level is adjustable (default 95 %).
- **Saving:** clips go to *Files → On My iPhone → Log Dash*, and optionally to Photos as well.
- **Format choice:** the app prefers full-range (0–255) sensor formats with Apple video HDR (EDR) available. EDR can be toggled.

## Be honest with yourself: what a fake log can and can't do on an iPhone 11

**What it can't do:**

- **It doesn't add dynamic range.** Real log (S-Log3, Apple Log) encodes *sensor* data before tone mapping. A third-party iPhone 11 app never sees that data. It gets Apple's finished image: 8-bit 4:2:0, already tone-mapped, sharpened and noise-reduced, with highlights already rolled off or clipped. A highlight that's clipped in that image is gone. Log Dash's curve is a **re-encoding of Apple's image**, so its dynamic range is the same as the stock camera's (with EDR on).
- **It's not a "real" log.** LogDash-L has no defined scene-linear meaning and no wide gamut, and Resolve's Color Space Transform doesn't know it. Use the LUT. Colours are not desaturated the way S-Log looks. It's a tone curve only.
- **8-bit Log Dash ≈ normal 8-bit, in raw precision.** The curve spreads shadows across more codes but squeezes highlights (about 2 input codes into 1 near white), so on balance you gain nothing. Measured with `tools/roundtrip_test.ps1` on a test pattern:

  | Stored as | PSNR after LUT back to 709 |
  |---|---|
  | Normal 709, 8-bit | 56.0 dB |
  | Log Dash, 8-bit | 56.3 dB (same) |
  | Log Dash, 10-bit | **59.7 dB** (the round-trip is essentially exact) |

- **10-bit may not be available on the iPhone 11.** I couldn't confirm whether its chip can encode 10-bit HEVC in hardware. Even if it can, the camera image going in is still 8-bit. The app checks for it and only lists 10-bit if the phone has it. Test plan step 2 tells you which case you have.
- **Underexposing costs noise.** −1 EV is a sensible default. −3 EV plus a lift in post just gives you noisy, banded shadows.

**What it actually gives you:**

1. **Exposure discipline.** Zebras, CLIP %, highlight protect and locked ISO/shutter/WB. This is most of the benefit: no blown skies, and no exposure or WB drift halfway through a shot.
2. **Bitrate.** The stock iPhone 11 camera records roughly 16–20 Mbps at 1080p and about 50 Mbps at 4K. Log Dash records at 50–120+ Mbps, so you get less macroblocking when you push the grade.
3. **Shadows survive compression better.** HEVC and H.264 throw away detail in dark, low-contrast areas. Lifting shadows *before* the encoder makes the codec keep more of them. That's a real effect, but a modest one, and you'll see it most in dark interiors.
4. **A flat monitor image, and one LUT that's consistent everywhere.** The same curve runs in the app preview, in Resolve and in ffmpeg.

**Bottom line:** think of Log Dash as "a pro-controls camera with a gentle flat profile and high bitrate", not as Apple Log. Expect cleaner grades and protected highlights, not extra stops.

## Is building your own worth it? (alternatives compared)

| Option | Cost | On an iPhone 11 | Log / flat | Manual + zebras | Matches your pipeline |
|---|---|---|---|---|---|
| **Blackmagic Camera** | Free | Yes (needs iOS 17+ and an A12 chip or newer) | Apple Log only on the 15 Pro and later. On the 11 there's no log, just a normal image | Excellent: shutter angle, zebras, false colour, high-bitrate HEVC/H.264 | Standard 709, no LUT needed |
| **Filmic Pro / Filmic Legacy** | Subscription | Yes | LogV2/V3 "flat" gammas on supported devices, with LUTs from Filmic | Good | Their LUTs. Check device support and price on the App Store |
| **mcpro24fps** | Paid | **No. It's Android-only** | — | — | — |
| **Safari web camera** (WebGL curve + MediaRecorder) | Free, no install | Runs | Possible | **No**: Safari exposes no manual ISO, shutter or WB lock | Poor (see below) |
| **Log Dash (this)** | Free (plus your time, and a re-sign every 7 days) | Yes | Your own curve, plus an exact LUT | Yes | Exact: one curve in the app, Resolve and ffmpeg |

**Why the Safari web-camera route isn't good enough:**

- iOS Safari's `getUserMedia` gives you **no manual exposure, ISO, shutter or white-balance lock**. Those constraints aren't supported, so you can't protect highlights, and that's the whole point.
- To record, you'd draw each frame through WebGL to a canvas and then use `canvas.captureStream()` + `MediaRecorder`. Both are 8-bit, with timing that's often uneven, a second lossy compression, and limited bitrate control.
- Resolution is often capped at 1080p, and the page must be served over HTTPS.

It's fine for a 10-minute experiment, but not for footage you'll grade.

**My honest recommendation:** today, shoot with **Blackmagic Camera** (free) at about −0.7 EV, with locked WB/shutter, zebras on and the highest bitrate. That's most of what a "fake log" can give an iPhone 11. Build Log Dash if you want:

- the flat profile and the matching LUT,
- highlight protect,
- a tool you control and can extend: ultra-wide lens, a stronger curve, 23.976 fps, false colour.

It's also a good project to show on the channel.

## Using the footage

**DaVinci Resolve (free):**

1. Copy the `luts\` files to `C:\ProgramData\Blackmagic Design\DaVinci Resolve\Support\LUT\Log Dash\`.
2. In Resolve, go to **Project Settings → Color Management → Lookup Tables → Update Lists**.
3. Use colour science *DaVinci YRGB* (not colour managed), with timeline and output set to Rec.709 Gamma 2.4.
4. On the Color page, use 3 nodes:
   - **Node 1:** exposure and WB tweaks, in log.
   - **Node 2:** right-click → **LUTs → Log Dash → LogDash_to_Rec709_65**.
   - **Node 3:** look and contrast.

**ffmpeg:**

```powershell
powershell -ExecutionPolicy Bypass -File tools\logdash_to_709.ps1 -In LogDash_20261030_120000.mov            # → H.264 mp4
powershell -ExecutionPolicy Bypass -File tools\logdash_to_709.ps1 -In LogDash_20261030_120000.mov -TenBit    # → 10-bit HEVC master
```

Or add it inline to an existing filter chain: `format=gbrpf32le,lut3d=file=luts/LogDash_to_Rec709_65.cube:interp=tetrahedral,format=yuv420p10le`.

## The curve (LogDash-L)

Take the iPhone's Rec.709 value `V`:

1. **Approximate linear:** inverse Rec.709 OETF, `L = V/4.5` below 0.081, otherwise `((V+0.099)/1.099)^(1/0.45)`.
2. **Log:** `Y = 0.035 + 0.935 · ln(1 + 40·L) / ln(41)`.

Sample values: black → 0.035, white → 0.97, and V 0.29 (mid-grey at −1 EV) → about 0.44. Every step is invertible, so the LUT gives you back *exactly* the image the iPhone would have recorded normally.

To change the curve, edit **both** `tools/logdash_curve.py` and `LogDash/LogCurve.swift`, run `py tools\make_luts.py`, and rebuild the app.
