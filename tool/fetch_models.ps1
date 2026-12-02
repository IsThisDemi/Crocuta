# Downloads the AutoMix models (vocals/base and beats), on Windows, and the
# one for the raised covers, which is only needed here.
# Twin of tool/fetch_models.sh: same files, same fingerprint.
#
# Usage (from PowerShell, in the project folder):
#   powershell -ExecutionPolicy Bypass -File tool\fetch_models.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot

function Get-Model($dest, $url, $sha, $what) {
  $ok = { (Test-Path $dest) -and ((Get-FileHash $dest -Algorithm SHA256).Hash.ToLower() -eq $sha) }
  if (& $ok) { return }
  New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
  Write-Host "==> downloading $what"
  Invoke-WebRequest -Uri $url -OutFile "$dest.part"
  Move-Item -Force "$dest.part" $dest
  if (-not (& $ok)) {
    throw "$what downloaded but the fingerprint does not match: removed"
    throw "$what scaricato ma l'impronta non torna: rimosso"
  }
  Write-Host "OK: $what in $dest"
}

Get-Model (Join-Path $root 'assets\models\voc_ft.onnx') `
  'https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR-MDX-NET-Voc_FT.onnx' `
  '534b2070fcc7df514b13ef660dc8cbb328679c2374d04354a5c42bb14ecce111' `
  'the vocals/base model (64 MB)'

# Beat This! (CPJKU, MIT license): beats and downbeats.
Get-Model (Join-Path $root 'assets\models\beat_this.onnx') `
  'https://github.com/CattyCathy/beat-this-onnx/releases/download/v0.0.1/beat-this-final0.onnx' `
  'e5e37b7d1802895e42559c5a1ced7619b1601d257a5c8e167c9d45de37c1b078' `
  'the beats model (82 MB)'

# IS-Net (DIS, Apache 2.0 license), the "general use" version published
# with rembg: cuts out the subject of the raised covers. Windows only,
# where the system doesn't do it (Mac and iPhone use Vision, Android ML
# Kit): it's not in the app assets, the build copies it next to the exe
# as data\subject.onnx (windows/CMakeLists.txt). 179 MB.
Get-Model (Join-Path $root 'assets\models\isnet-general-use.onnx') `
  'https://github.com/danielgatis/rembg/releases/download/v0.0.0/isnet-general-use.onnx' `
  '60920e99c45464f2ba57bee2ad08c919a52bbf852739e96947fbb4358c0d964a' `
  'the raised covers model (179 MB)'

# Whisper "small" (OpenAI, MIT license) quantized by onnx-community, at
# a fixed revision: speech recognition. Windows dictation only knows
# English; see lib/services/whisper.dart. The build copies it to
# data\whisper (windows/CMakeLists.txt). 250 MB in four files.
$whisper = 'https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732'
Get-Model (Join-Path $root 'assets\models\whisper\encoder.onnx') `
  "$whisper/onnx/encoder_model_quantized.onnx" `
  'a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92' `
  'Whisper: encoder.onnx'
Get-Model (Join-Path $root 'assets\models\whisper\decoder.onnx') `
  "$whisper/onnx/decoder_model_merged_quantized.onnx" `
  'ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9' `
  'Whisper: decoder.onnx'
Get-Model (Join-Path $root 'assets\models\whisper\tokenizer.json') `
  "$whisper/tokenizer.json" `
  '27fc476bfe7f17299480be2273fc0608e4d5a99aba2ab5dec5374b4482d1a566' `
  'Whisper: tokenizer.json'
Get-Model (Join-Path $root 'assets\models\whisper\generation_config.json') `
  "$whisper/generation_config.json" `
  'f538b28220c6a6d6f1af1458d4141cacb4ef4963df3de98a19490440c412ddf0' `
  'Whisper: generation_config.json'
