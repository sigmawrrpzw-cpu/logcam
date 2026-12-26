# Proves the LUTs are an exact pair: Rec709 -> LogDash -> Rec709 should come back almost identical.
# Also shows how much an 8-bit vs 10-bit LogDash recording loses.
#   powershell -ExecutionPolicy Bypass -File tools\roundtrip_test.ps1
$ErrorActionPreference = "Stop"
$root = Split-Path $PSScriptRoot -Parent
$tmp  = Join-Path $root "test_out"
New-Item -ItemType Directory -Force $tmp | Out-Null
Push-Location $root
try {
    $fwd = "luts/Rec709_to_LogDash_65.cube"
    $inv = "luts/LogDash_to_Rec709_65.cube"

    # 1. a 10-bit RGB source: a smooth full-range ramp on top, colour bars underneath
    #    (stands in for the iPhone's normal 709 image; RGB so chroma resampling doesn't muddy the numbers)
    ffmpeg -v error -y -f lavfi -i "testsrc2=s=1920x1080:r=30:d=1,format=gbrp10le[a];gradients=s=1920x540:c0=black:c1=white:x0=0:y0=0:x1=1919:y1=0:d=1,format=gbrp10le[g];[a][g]overlay=0:0,format=gbrp10le" -c:v ffv1 "$tmp/src.mkv"

    # 2. "record" LogDash at 10-bit or 8-bit (lossless, so we only measure curve + bit depth)
    # 3. grade back to Rec709 with the same LUT you'd use in Resolve / your edit pipeline
    foreach ($bits in @("gbrp10le", "gbrp")) {
        ffmpeg -v error -y -i "$tmp/src.mkv" -vf "format=gbrpf32le,lut3d=file=${fwd}:interp=tetrahedral,format=$bits" -c:v ffv1 "$tmp/log_$bits.mkv"
        ffmpeg -v error -y -i "$tmp/log_$bits.mkv" -vf "format=gbrpf32le,lut3d=file=${inv}:interp=tetrahedral,format=gbrp10le" -c:v ffv1 "$tmp/back_$bits.mkv"
        # ffmpeg prints stats on stderr; go through cmd so Windows PowerShell doesn't treat that as an error
        $psnr = cmd /c "ffmpeg -hide_banner -i `"$tmp/back_$bits.mkv`" -i `"$tmp/src.mkv`" -lavfi psnr -f null - 2>&1" | Select-String "PSNR"
        $psnr = "$psnr" -replace '.*(PSNR.*)', '$1'
        Write-Host "LogDash stored as $bits -> back to 709: $psnr"
    }
    # 8-bit baseline: what you lose just storing the normal 709 image in 8-bit
    ffmpeg -v error -y -i "$tmp/src.mkv" -vf "format=gbrp,format=gbrp10le" -c:v ffv1 "$tmp/plain8.mkv"
    $psnr = cmd /c "ffmpeg -hide_banner -i `"$tmp/plain8.mkv`" -i `"$tmp/src.mkv`" -lavfi psnr -f null - 2>&1" | Select-String "PSNR"
    Write-Host ("Baseline: plain 709 stored as 8-bit:      " + ("$psnr" -replace '.*(PSNR.*)', '$1'))

    # one still of each for eyeballing
    ffmpeg -v error -y -i "$tmp/log_gbrp10le.mkv" -frames:v 1 "$tmp/frame_logdash.png"
    ffmpeg -v error -y -i "$tmp/back_gbrp10le.mkv" -frames:v 1 "$tmp/frame_back_to_709.png"
    Write-Host "Stills in $tmp"
} finally { Pop-Location }
