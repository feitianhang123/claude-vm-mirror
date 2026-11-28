param(
    [Parameter(Mandatory=$true)]
    [string]$ReleaseTag,

    [string]$Repo = "feitianhang123/claude-vm-mirror",

    [string]$ProxyPrefix = "",

    [switch]$SkipDownload
)

$ErrorActionPreference = "Stop"

$bundleDir = Join-Path $env:LOCALAPPDATA "Claude-3p\vm_bundles\claudevm.bundle"
$workDir = Join-Path $env:TEMP "claude-rootfs-mirror"
$fileName = "rootfs.vhdx.zst"
$downloaded = Join-Path $workDir $fileName
$extracted = Join-Path $workDir "rootfs.vhdx"

function Write-Step($msg) {
    Write-Host ""
    Write-Host "==> $msg" -ForegroundColor Cyan
}

New-Item -ItemType Directory -Path $workDir -Force | Out-Null

if (-not $SkipDownload) {
    $baseUrl = "https://github.com/$Repo/releases/download/$ReleaseTag"
    if ($ProxyPrefix) {
        $baseUrl = $ProxyPrefix.TrimEnd('/') + "/" + $baseUrl
    }

    Write-Step "Downloading $fileName from $baseUrl"
    Invoke-WebRequest -Uri "$baseUrl/$fileName" -OutFile $downloaded -UseBasicParsing

    Write-Step "Downloading checksum"
    Invoke-WebRequest -Uri "$baseUrl/$fileName.sha256" -OutFile "$downloaded.sha256" -UseBasicParsing

    Write-Step "Verifying SHA256"
    $expected = (Get-Content "$downloaded.sha256" -Raw).Trim().Split(' ')[0].ToLower()
    $actual = (Get-FileHash -Algorithm SHA256 -Path $downloaded).Hash.ToLower()
    if ($actual -ne $expected) {
        throw "SHA256 mismatch! Expected $expected, got $actual"
    }
    Write-Host "Checksum OK: $actual" -ForegroundColor Green
}

if (-not (Test-Path $downloaded)) {
    throw "File not found: $downloaded"
}

Write-Step "Preparing zstd decompressor"
python -c "import zstandard" 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Installing zstandard Python module..."
    python -m pip install zstandard
}

Write-Step "Decompressing to rootfs.vhdx (this may take a few minutes)"
if (Test-Path $extracted) { Remove-Item $extracted -Force }
python -c "import zstandard; d=zstandard.ZstdDecompressor(); d.copy_stream(open(r'$downloaded','rb'), open(r'$extracted','wb'))"
if ($LASTEXITCODE -ne 0) { throw "Decompression failed" }

Write-Step "Stopping Claude processes"
Get-Process -Name claude -ErrorAction SilentlyContinue | Stop-Process -Force

if (-not (Test-Path $bundleDir)) {
    throw "Bundle directory not found: $bundleDir"
}

Write-Step "Backing up and cleaning damaged files"
$backupDir = Join-Path $workDir "backup"
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
Get-ChildItem -Path $bundleDir -Force | Where-Object {
    $_.Name -like "rootfs.vhdx.zst.*.partial" -or $_.Name -eq ".auto_reinstall_attempted"
} | ForEach-Object {
    Write-Host "  Moving: $($_.Name)"
    Move-Item -LiteralPath $_.FullName -Destination (Join-Path $backupDir $_.Name) -Force
}

Write-Step "Installing rootfs.vhdx"
Copy-Item -LiteralPath $extracted -Destination (Join-Path $bundleDir "rootfs.vhdx") -Force
Get-Item (Join-Path $bundleDir "rootfs.vhdx") | Select-Object Name, Length, LastWriteTime | Format-List

Write-Step "Done"
Write-Host "Backup of damaged files: $backupDir" -ForegroundColor Yellow
Write-Host "Please start Claude Desktop and open a Cowork task to verify." -ForegroundColor Green
