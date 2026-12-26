# Log Dash test plan: iPhone 11

Tick each item. Write down anything that fails (a screenshot plus a short note) so it can be fixed in the next build.

## 0. Before the phone (on the PC, already passing)

- [x] `py tools\make_luts.py` writes 3 LUTs.
- [x] `tools\roundtrip_test.ps1`:
  - 10-bit Log Dash → 709 ≈ 60 dB
  - 8-bit Log Dash → 709 ≈ 56 dB, the same as plain 8-bit
- [x] `tools\logdash_to_709.ps1` converts a test clip, including from a path with spaces.
- [ ] GitHub Actions build is green and the `.ipa` downloads.

## 1. Install and launch

- [ ] Sideloadly install succeeds, Trust works, and the app opens.
- [ ] Permission prompts appear for Camera, Microphone, and Photos (on first save).
- [ ] The preview is **upright and not mirrored**, held landscape with the notch on the left (the app is locked to that orientation).
  - If it's upside down or flipped, note which.
- [ ] The preview fills the screen (letterboxed), with no stretching.

## 2. Is 10-bit available?

- [ ] Open the gear → Codec. If "HEVC 10-bit" is **not in the list**, the phone has no hardware 10-bit encoder.
  - Default is then HEVC 8-bit.
  - If it is there, record a 10 s clip in HEVC 10-bit and check it in step 5 (`pix_fmt` should be `yuv420p10le`).

## 3. Formats, frame rates and bitrate

For each of 1080p 24/25/30 and 4K 24/25/30:

- [ ] Record 30 s. The top bar shows the format, and the timer runs.
- [ ] Stop. You see "Saved LogDash_….mov" with **no "dropped frames"** warning.
- [ ] On the PC:
  ```
  ffprobe -v error -show_entries stream=codec_name,pix_fmt,width,height,r_frame_rate,bit_rate,color_transfer -of compact LogDash_xxx.mov
  ```
  Check that the frame rate is exact (e.g. 25/1), the size is right, the bitrate is close to the setting, and there's a `pcm_s24le` audio stream.
- [ ] 4K at 120 Mbps for **5 minutes**: no dropped frames, no crash. Note how warm the phone gets, and whether "Apple video HDR" has to be off to keep 30 fps.
- [ ] Try 200 Mbps at 4K. If it drops frames, note the highest clean bitrate.
- [ ] Play the file in VLC: smooth, and audio in sync. Clap at the start and end and check the sync in Resolve.

## 4. Controls

- [ ] **EV bias:** the slider visibly darkens and brightens the image. AE readout = bias + protect offset.
- [ ] **Highlight protect:** point at a bright window or sky.
  - Within about 2 s CLIP % drops under 0.3 % and the AE readout goes more negative.
  - Point back at a dark room and it recovers toward your bias.
  - While recording it does **not** change.
- [ ] **Manual ISO:** the slider covers the full range (about 32–2304 on the 11). Flicker-free under LED lights at 1/50 (UK mains).
- [ ] **Shutter presets:** the 180° button is 1/48, 1/50 or 1/60 depending on fps. 1/1000 freezes motion. Shutter can't go slower than 1/fps.
- [ ] **Lock current:** the exposure stays the same when switching to manual.
- [ ] **WB:** lock-current freezes the colour when you pan between window light and a lamp. The 3200 and 5600 presets look right under matching light.
- [ ] **Focus:** manual slider racks focus (0 = close). AF re-engages when manual is turned off.
- [ ] **Zebras:**
  - Stripes appear on clipped areas only (a blown sky, a lamp).
  - Lowering the zebra level to 80 % shows more stripes.
  - Stripes are **not** recorded into the file.
- [ ] **709 / FLAT** toggle: FLAT is lifted and grey, 709 looks like the stock camera. Neither one is recorded differently.
- [ ] The settings button is disabled while recording.

## 5. LUT and grading (the important bit)

Shoot the same scene twice: **stock Camera app** and **Log Dash**. Use a tripod, the same framing, a bright window plus a dark corner, a face, and something saturated.

- [ ] **Resolve:**
  - The Log Dash clip + `LogDash_to_Rec709_65` LUT looks **almost identical to the Log Dash 709 preview**, and very close to the stock camera's look.
  - If it's too contrasty or washed out, check Clip Attributes → Data Levels. It should be Auto/Video.
- [ ] **ffmpeg:** `tools\logdash_to_709.ps1` output matches the Resolve result.
- [ ] **Banding check:**
  - Push a blue sky +1 stop of contrast in Resolve, Log Dash vs stock.
  - Note whether Log Dash (8-bit) bands more, less, or the same.
- [ ] **Shadow check:**
  - Lift a dark corner 2 stops on both clips.
  - Log Dash at high bitrate should show less blocking. Note whether it does.
- [ ] **Highlight check:** with highlight protect on, the window should keep more detail than the stock camera's auto exposure, at the cost of a bit more shadow noise.

## 6. Robustness

- [ ] Background the app mid-recording (swipe home). Come back: the clip up to that moment is saved, and the app still works.
- [ ] A phone call or alarm during recording: what happens?
- [ ] Low storage: what happens? *Known gap: no free-space warning yet.*
- [ ] After 7 days the app won't open. Re-sign with Sideloadly, and old clips are still in Files.

## Report back

Paste this into the chat for the next round of fixes:

- iOS version
- your step 2 result
- the highest clean bitrate at 4K
- whether there's orientation or flip trouble
- the banding/shadow verdict
- any crash, with the time it happened (Settings → Privacy → Analytics Data → LogDash-… crash logs)
