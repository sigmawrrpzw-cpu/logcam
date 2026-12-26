# Build and install Log Dash from Windows 11 (no Mac)

## The plan, and why

iOS apps can only be compiled with Xcode, which only runs on macOS. GitHub gives you **macOS machines in the cloud** through GitHub Actions. They build the app with code signing turned off, and you download an **unsigned `.ipa`**. On Windows, **Sideloadly** signs that `.ipa` with a **free Apple ID** and installs it over USB.

```
your PC ──git push──▶ GitHub repo ──Actions (macos-15 runner)──▶ LogDash-unsigned.ipa
                                                                      │ download
your PC: Sideloadly + free Apple ID ──USB──▶ iPhone 11 (app works for 7 days, then re-sign)
```

| Route | Cost | Catch |
|---|---|---|
| **GitHub Actions + Sideloadly + free Apple ID** (recommended) | £0 | You re-sign every 7 days. Free IDs allow 3 sideloaded apps and 10 app IDs per week |
| Same, but **AltStore + AltServer for Windows** to sign | £0 | AltServer re-signs automatically over Wi-Fi while the PC is on. More setup |
| **Paid Apple Developer** account ($99/yr) | $99/yr | Signatures last 1 year, and you can use TestFlight. Worth it only if you keep using the app |
| **Codemagic** (cloud CI, free macOS minutes) instead of GitHub Actions | £0 tier | Another account to set up. Same unsigned-IPA idea |
| Rent a cloud Mac (MacinCloud etc.) | ~£1/hr+ | Slow over remote desktop, and not needed for this |

**GitHub minutes:** a public repo builds for free with no limit. A private repo on the free plan gets 2,000 minutes a month, but **macOS minutes count 10×**, so that's about 200 real minutes, or roughly 30–40 builds. Either works.

> Before anything is created: I (Claude) have **not** created a GitHub repo and have **not** used your Apple ID. You do steps 1 and 3 yourself, or tell me to do step 1 for you.

## 1. Put the project on GitHub (once)

1. Create an empty repo on github.com, for example `logcam`. Public or private is your choice; see the minutes note above.
2. From PowerShell:
   ```powershell
   cd "path\to\logcam"
   git init -b main
   git add .
   git commit -m "Log Dash first version"
   git remote add origin https://github.com/<you>/logcam.git
   git push -u origin main
   ```
3. The push starts **Actions → Build unsigned IPA**. It takes about 5–10 minutes. You can also start it by hand with **Run workflow**.
4. When it goes green, open the run and download the **LogDash-unsigned-ipa** artifact. That's a zip containing `LogDash-unsigned.ipa`, so unzip it.
5. If it goes red, download the **build-log** artifact and send me the `error:` lines. I wrote the Swift code without being able to compile it, so a few fix-up rounds is normal.

## 2. Prepare Windows and the iPhone (once)

1. Install **iTunes from apple.com**, not the Microsoft Store version (Sideloadly needs its drivers), or the **Apple Devices** app. Then plug in the iPhone and tap **Trust**.
2. Install **Sideloadly** from sideloadly.io.
3. On the iPhone (iOS 16 or later), turn on **Developer Mode**: Settings → Privacy & Security → Developer Mode → On, then restart. The option only appears after the first sideload attempt, so if you can't see it yet, do step 3 first and come back.

## 3. Sign and install (do this every 7 days)

1. Open Sideloadly. Drag `LogDash-unsigned.ipa` in, choose your iPhone, and type your **Apple ID email**.
   - A spare or secondary Apple ID is fine and safer: Sideloadly sends the login to Apple to create a free signing certificate.
2. Click **Start** and enter the password or 2FA code when Apple asks. Sideloadly gets a 7-day certificate and installs the app.
3. On the iPhone, go to Settings → General → **VPN & Device Management**, tap your Apple ID → **Trust**.
4. Open Log Dash and allow Camera, Microphone and Photos.
5. **After 7 days** the app stops launching. Your clips are safe. Plug in and press Start in Sideloadly again with the same `.ipa`: no rebuild, and the data is kept.

## 4. Getting clips onto the PC

Any of these works:

- **USB:** iTunes / Apple Devices → your iPhone → **Files** → Log Dash → drag the `.mov` files out.
- **Photos:** if "Also save to Photos" is on, plug in and use Windows Photos import, or `DCIM` in File Explorer.
- **Files app → AirDrop/iCloud Drive:** fine for short clips.

Then follow "Using the footage" in the README.

## Changing the app later

Edit the Swift files, `git commit`, `git push`, download the new `.ipa`, and run Sideloadly again.

If you change the curve, also run `py tools\make_luts.py` so the LUTs still match.
