param(
    [switch]$NoDownload,
    [switch]$InstallOnly,
    [string]$BindHost = "127.0.0.1",
    [int]$Port = 0
)

$ErrorActionPreference = "Stop"

$KitRoot = Split-Path -Parent $PSScriptRoot
$KitJsonPath = Join-Path $KitRoot "kit.json"
if (-not (Test-Path $KitJsonPath)) {
    throw "kit.json not found at $KitJsonPath"
}
$Kit = Get-Content -Raw -Path $KitJsonPath | ConvertFrom-Json

if ($Port -le 0) {
    $Port = if ($Kit.default_port) { [int]$Kit.default_port } else { 8000 }
}

$RuntimeDir = Join-Path $KitRoot "runtime"
$ModelsDir = Join-Path $KitRoot "models"
New-Item -ItemType Directory -Force -Path $RuntimeDir, $ModelsDir | Out-Null

# Ensure curl.exe is available (built into Windows 10 1803+ and Windows 11)
$CurlExe = (Get-Command curl.exe -ErrorAction SilentlyContinue).Source
if (-not $CurlExe) {
    throw "curl.exe not found. Please run on Windows 10 (1803+) or Windows 11."
}

function Invoke-ResumableDownload {
    param(
        [string]$Url,
        [string]$DestPath,
        [long]$ExpectedSize = -1,
        [string]$Token = ""
    )
    $parent = Split-Path -Parent $DestPath
    if ($parent) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }

    if ($ExpectedSize -gt 0 -and (Test-Path $DestPath)) {
        $cur = (Get-Item $DestPath).Length
        if ($cur -eq $ExpectedSize) {
            return
        }
    }

    $args = @("-fL", "-C", "-", "--retry", "5", "--retry-delay", "3", "--progress-bar", "-o", $DestPath)
    if ($Token) {
        $args += @("-H", "Authorization: Bearer $Token")
    }
    $args += $Url
    & $CurlExe @args
    if ($LASTEXITCODE -ne 0) {
        throw "Download failed ($LASTEXITCODE): $Url"
    }
}

function Ensure-Amperegen {
    $ver = [string]$Kit.amperegen_version
    $arch = if ($env:PROCESSOR_ARCHITECTURE -match "ARM64") { "win-arm64" } else { "win-x64" }
    $asset = "amperegen-v$ver-$arch-cu134-full.zip"
    $extractDir = Join-Path $RuntimeDir "amperegen-v$ver-$arch"
    $exe = Get-ChildItem -Path $extractDir -Recurse -Filter "amperegen.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) {
        return $exe.FullName
    }
    if ($NoDownload) {
        throw "amperegen v$ver not installed yet. Run windows\START-HERE.bat first."
    }

    $zipPath = Join-Path $RuntimeDir $asset
    $url = "https://github.com/sunjeewa/amperegen/releases/download/v$ver/$asset"
    Write-Host ""
    Write-Host "==> Downloading amperegen v$ver ($arch, CUDA bundled)..." -ForegroundColor Cyan
    Invoke-ResumableDownload -Url $url -DestPath $zipPath

    Write-Host "==> Extracting $asset..." -ForegroundColor Cyan
    if (Test-Path $extractDir) { Remove-Item -Recurse -Force $extractDir }
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force
    Remove-Item -Force -ErrorAction SilentlyContinue $zipPath

    $exe = Get-ChildItem -Path $extractDir -Recurse -Filter "amperegen.exe" | Select-Object -First 1
    if (-not $exe) {
        throw "amperegen.exe not found after extracting $asset"
    }
    return $exe.FullName
}

function Download-HfRepo {
    param(
        [string]$RepoId,
        [string]$DestDir
    )
    if (-not $RepoId) { return }
    New-Item -ItemType Directory -Force -Path $DestDir | Out-Null

    $token = $env:HF_TOKEN
    $headers = @{ "User-Agent" = "amperegen-kit/1.0" }
    if ($token) { $headers["Authorization"] = "Bearer $token" }

    Write-Host ""
    Write-Host "==> Checking Hugging Face repo: $RepoId" -ForegroundColor Cyan
    $apiUrl = "https://huggingface.co/api/models/$RepoId/tree/main?recursive=true"
    $entries = Invoke-RestMethod -Uri $apiUrl -Headers $headers

    $files = @()
    foreach ($e in $entries) {
        if ($e.type -ne "file") { continue }
        $p = [string]$e.path
        if ($p -match "^\.git" -or $p -match "^original/" -or $p -match "\.(md|png|jpg|jpeg|webp|gif|pdf)$") { continue }
        $sz = if ($e.lfs -and $e.lfs.size) { [long]$e.lfs.size } elseif ($e.size) { [long]$e.size } else { -1 }
        $files += [PSCustomObject]@{ Path = $p; Size = $sz }
    }

    $idx = 0
    foreach ($f in $files) {
        $idx++
        $dest = Join-Path $DestDir ($f.Path -replace "/", "\")
        if ($f.Size -gt 0 -and (Test-Path $dest) -and ((Get-Item $dest).Length -eq $f.Size)) {
            continue
        }
        $mb = if ($f.Size -gt 0) { "{0:N1} MB" -f ($f.Size / 1MB) } else { "unknown size" }
        Write-Host ("  [{0}/{1}] {2} ({3})" -f $idx, $files.Count, $f.Path, $mb)
        $encodedPath = ($f.Path.Split("/") | ForEach-Object { [System.Uri]::EscapeDataString($_) }) -join "/"
        $dlUrl = "https://huggingface.co/$RepoId/resolve/main/$encodedPath"
        Invoke-ResumableDownload -Url $dlUrl -DestPath $dest -ExpectedSize $f.Size -Token $token
    }
    Write-Host "    Ready: $DestDir" -ForegroundColor Green
}

Write-Host "============================================================" -ForegroundColor DarkCyan
Write-Host "  $($Kit.title)" -ForegroundColor White
Write-Host "  Engine: amperegen v$($Kit.amperegen_version)  |  Target GPU: $($Kit.hardware.gpu)" -ForegroundColor Gray
Write-Host "============================================================" -ForegroundColor DarkCyan

$AmperegenExe = Ensure-Amperegen

Write-Host ""
Write-Host "==> Detected GPUs:" -ForegroundColor Cyan
& $AmperegenExe --list-gpus

$ModelDir = Join-Path $ModelsDir $Kit.model.local_dir
$DraftDir = if ($Kit.model.draft_hf_repo) { Join-Path $ModelsDir $Kit.model.draft_local_dir } else { "" }

if (-not $NoDownload) {
    Download-HfRepo -RepoId $Kit.model.hf_repo -DestDir $ModelDir
    if ($Kit.model.draft_hf_repo) {
        Download-HfRepo -RepoId $Kit.model.draft_hf_repo -DestDir $DraftDir
    }
}

if ($InstallOnly) {
    Write-Host ""
    Write-Host "Install complete. Run windows\start.bat to start the server." -ForegroundColor Green
    exit 0
}

if (-not (Test-Path (Join-Path $ModelDir "config.json"))) {
    throw "Model weights missing in $ModelDir. Run windows\START-HERE.bat first."
}

$LaunchArgs = @(
    "--model-path", $ModelDir,
    "--served-model-name", [string]$Kit.model.served_name,
    "--host", $BindHost,
    "--port", "$Port"
)
if ($DraftDir) {
    $LaunchArgs += @("--draft-path", $DraftDir)
}
$SelectedArgs = if ($Kit.windows_args) { $Kit.windows_args } else { $Kit.args }
foreach ($a in $SelectedArgs) {
    $LaunchArgs += [string]$a
}

$DashUrl = "http://127.0.0.1:$Port/dashboard"
Write-Host ""
Write-Host "==> Starting amperegen on http://${BindHost}:${Port}" -ForegroundColor Green
Write-Host "    OpenAI API:  http://127.0.0.1:${Port}/v1" -ForegroundColor Gray
Write-Host "    Dashboard:   $DashUrl" -ForegroundColor Gray
Write-Host "    Press Ctrl+C to stop." -ForegroundColor DarkGray
Write-Host ""

# Open dashboard in default browser once /health responds
Start-Job -ScriptBlock {
    param($Url, $HealthUrl)
    for ($i = 0; $i -lt 180; $i++) {
        try {
            $r = Invoke-WebRequest -Uri $HealthUrl -UseBasicParsing -TimeoutSec 2
            if ($r.StatusCode -eq 200) {
                Start-Process $Url
                break
            }
        } catch {}
        Start-Sleep -Seconds 1
    }
} -ArgumentList $DashUrl, "http://127.0.0.1:$Port/health" | Out-Null

& $AmperegenExe @LaunchArgs
