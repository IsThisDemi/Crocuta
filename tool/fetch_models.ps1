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
