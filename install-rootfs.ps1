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
$manifest = Join-Path $workDir "manifest.sha256"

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

    Write-Step "Downloading manifest"
    Invoke-WebRequest -Uri "$baseUrl/manifest.sha256" -OutFile $manifest -UseBasicParsing -TimeoutSec 3600

    $lines = Get-Content $manifest | Where-Object { $_ -match '^\s*[0-9a-fA-F]{64}' }
    $fullEntry = $lines | Where-Object { $_ -match 'rootfs\.vhdx\.zst\s*$' } | Select-Object -First 1
    $partEntries = @($lines | Where-Object { $_ -match 'rootfs\.vhdx\.zst\.part\d+' } | Sort-Object { ($_ -split '\s+')[-1] })

    if (-not $fullEntry -or $partEntries.Count -eq 0) {
        throw "Manifest is incomplete. Found $($partEntries.Count) part entries."
    }
    $expectedFull = $fullEntry.Split(' ')[0].ToLower()
    Write-Host "Parts to download: $($partEntries.Count)" -ForegroundColor Yellow

    $partFiles = @()
    foreach ($entry in $partEntries) {
        $partName = ($entry -split '\s+')[-1]
        $dest = Join-Path $workDir $partName
        $expected = $entry.Split(' ')[0].ToLower()

        if (-not (Test-Path $dest) -or (Get-Item $dest).Length -eq 0) {
            Write-Step "Downloading $partName"
            Invoke-WebRequest -Uri "$baseUrl/$partName" -OutFile $dest -UseBasicParsing -TimeoutSec 3600
        } else {
            Write-Host "Reusing existing $partName" -ForegroundColor DarkGray
        }

        $actual = (Get-FileHash -Algorithm SHA256 -Path $dest).Hash.ToLower()
        if ($actual -ne $expected) {
            throw "SHA256 mismatch for $partName. Expected $expected, got $actual"
        }
        Write-Host "  OK: $partName" -ForegroundColor Green
        $partFiles += $dest
    }

    Write-Step "Concatenating parts into $fileName"
    $outStream = [System.IO.File]::Create($downloaded)
    try {
        foreach ($part in $partFiles) {
            $inStream = [System.IO.File]::OpenRead($part)
            try {
                $inStream.CopyTo($outStream)
            } finally {
                $inStream.Dispose()
            }
        }
    } finally {
        $outStream.Dispose()
    }

    Write-Step "Verifying full file SHA256"
    $actualFull = (Get-FileHash -Algorithm SHA256 -Path $downloaded).Hash.ToLower()
    if ($actualFull -ne $expectedFull) {
        throw "Full file SHA256 mismatch! Expected $expectedFull, got $actualFull"
    }
    Write-Host "Checksum OK: $actualFull" -ForegroundColor Green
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
