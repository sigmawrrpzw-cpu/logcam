# Converts a LogDash clip to normal Rec.709 with ffmpeg (for the ffmpeg edit pipeline).
#   powershell -ExecutionPolicy Bypass -File tools\logdash_to_709.ps1 -In "LogDash_20261030_120000.mov"
#   add -Out "x.mp4" to name the result, -TenBit to keep a 10-bit HEVC master instead of 8-bit H.264
param(
    [Parameter(Mandatory = $true)][string]$In,
    [string]$Out,
    [switch]$TenBit
)
$ErrorActionPreference = "Stop"
$lut = (Join-Path (Split-Path $PSScriptRoot -Parent) "luts\LogDash_to_Rec709_65.cube")
# lut3d wants forward slashes and an escaped drive colon: C\:/Users/...
$lutArg = ($lut -replace '\\', '/') -replace '^([A-Za-z]):', '$1\:'
if (-not $Out) { $Out = [IO.Path]::ChangeExtension($In, $null).TrimEnd('.') + "_709" + ($(if ($TenBit) { ".mov" } else { ".mp4" })) }

# work in float RGB so the LUT has full precision, then back to YUV
$vf = "format=gbrpf32le,lut3d=file='$lutArg':interp=tetrahedral"
if ($TenBit) {
    ffmpeg -hide_banner -y -i $In -vf "$vf,format=yuv420p10le" -c:v libx265 -crf 14 -preset medium -tag:v hvc1 `
        -color_primaries bt709 -color_trc bt709 -colorspace bt709 -c:a copy $Out
} else {
    ffmpeg -hide_banner -y -i $In -vf "$vf,format=yuv420p" -c:v libx264 -crf 16 -preset medium `
        -color_primaries bt709 -color_trc bt709 -colorspace bt709 -c:a aac -b:a 320k $Out
}
Write-Host "Wrote $Out"
