# Scarica i modelli di AutoMix (voce/base e battiti), su Windows, e quello
# delle copertine in rilievo, che serve solo qui.
# Gemello di tool/fetch_models.sh: stessi file, stessa impronta.
#
# Uso (da PowerShell, nella cartella del progetto):
#   powershell -ExecutionPolicy Bypass -File tool\fetch_models.ps1
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot

function Get-Model($dest, $url, $sha, $what) {
  $ok = { (Test-Path $dest) -and ((Get-FileHash $dest -Algorithm SHA256).Hash.ToLower() -eq $sha) }
  if (& $ok) { return }
  New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
  Write-Host "==> scarico $what"
  Invoke-WebRequest -Uri $url -OutFile "$dest.part"
  Move-Item -Force "$dest.part" $dest
  if (-not (& $ok)) {
    Remove-Item $dest
    throw "$what scaricato ma l'impronta non torna: rimosso"
  }
  Write-Host "OK: $what in $dest"
}

Get-Model (Join-Path $root 'assets\models\voc_ft.onnx') `
  'https://github.com/TRvlvr/model_repo/releases/download/all_public_uvr_models/UVR-MDX-NET-Voc_FT.onnx' `
  '534b2070fcc7df514b13ef660dc8cbb328679c2374d04354a5c42bb14ecce111' `
  'il modello voce/base (64 MB)'

# Beat This! (CPJKU, licenza MIT): battiti e primi tempi di battuta.
Get-Model (Join-Path $root 'assets\models\beat_this.onnx') `
  'https://github.com/CattyCathy/beat-this-onnx/releases/download/v0.0.1/beat-this-final0.onnx' `
  'e5e37b7d1802895e42559c5a1ced7619b1601d257a5c8e167c9d45de37c1b078' `
  'il modello dei battiti (82 MB)'

# IS-Net (DIS, licenza Apache 2.0), la versione "general use" pubblicata
# con rembg: stacca il soggetto delle copertine in rilievo. Solo su
# Windows, dove il sistema non lo fa (Mac e iPhone usano Vision, Android ML
# Kit): non sta negli asset dell'app, la build lo copia accanto all'exe
# come data\subject.onnx (windows/CMakeLists.txt). 179 MB.
Get-Model (Join-Path $root 'assets\models\isnet-general-use.onnx') `
  'https://github.com/danielgatis/rembg/releases/download/v0.0.0/isnet-general-use.onnx' `
  '60920e99c45464f2ba57bee2ad08c919a52bbf852739e96947fbb4358c0d964a' `
  'il modello delle copertine in rilievo (179 MB)'

# Whisper "small" (OpenAI, licenza MIT) quantizzato da onnx-community, a
# una revisione fissa: il riconoscimento vocale. Il dettato di Windows
# conosce solo l'inglese; vedi lib/services/whisper.dart. La build lo copia
# in data\whisper (windows/CMakeLists.txt). 250 MB in quattro file.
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
