#Requires -Version 5.1
<#
.SYNOPSIS
    构建 EveryoneNAS Windows x64 发行候选包。
.DESCRIPTION
    编译 Rust 原生组件和 Flutter Windows Release，生成独立归档及 SHA-256 校验文件。
.PARAMETER SkipWinSvc
    跳过 lanvault-win-svc.exe 的编译与归档（仅打包桌面主程序与 lanvault_ffi.dll）。
.PARAMETER Clean
    新包构建完成后，将同名旧产物移入输出目录下的历史备份。
.PARAMETER OutputDirectory
    归档输出根目录，默认使用仓库的 dist。
#>
[CmdletBinding()]
param(
    [switch]$SkipWinSvc,
    [switch]$Clean,
    [string]$OutputDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$FlutterDir = Join-Path $RepoRoot "flutter_app"
$VersionLine = Select-String -LiteralPath (Join-Path $FlutterDir "pubspec.yaml") -Pattern '^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?\s*$'
if (@($VersionLine).Count -ne 1) {
    throw "无法从 Flutter pubspec.yaml 确定发行版本。"
}
$AppVersion = $VersionLine.Matches[0].Groups[1].Value
$DistRoot = if ($OutputDirectory) {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
} else {
    Join-Path $RepoRoot "dist"
}
$DistDir = Join-Path $DistRoot "windows-release"
$ArchiveName = "EveryoneNAS-$AppVersion-windows-x64.zip"
$ArchivePath = Join-Path $DistRoot $ArchiveName
$ChecksumPath = "$ArchivePath.sha256"
$TargetTriple = "x86_64-pc-windows-msvc"

function Assert-Command {
    param([Parameter(Mandatory = $true)][string]$Name)
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "未在 PATH 中找到必需工具 '$Name'，请先安装并配置环境变量。"
    }
}

function Move-ReleaseItem {
    param([string]$Source, [string]$Destination)
    if (Test-Path -LiteralPath $Source -PathType Container) {
        [IO.Directory]::Move($Source, $Destination)
    } else {
        [IO.File]::Move($Source, $Destination)
    }
}

Write-Host "[EveryoneNAS v$AppVersion][Windows] 校验构建工具链..." -ForegroundColor Cyan
Assert-Command "cargo"
Assert-Command "flutter"

$OutputPaths = @($DistDir, $ArchivePath, $ChecksumPath)
if ((Test-Path -LiteralPath $OutputPaths) -contains $true -and -not $Clean) {
    throw "发行输出已存在。请使用 -OutputDirectory 指定新目录，或使用 -Clean 归档旧产物。"
}

# 2. 编译 Rust 原生库（lanvault-ffi + 可选 lanvault-win-svc）
Push-Location $RepoRoot
try {
    Get-ChildItem Env: | Where-Object { $_.Name -like "GIT_CONFIG_*" } | ForEach-Object {
        [Environment]::SetEnvironmentVariable($_.Name, $null, "Process")
    }
    $CargoArgs = @(
        "build",
        "--release",
        "--locked",
        "-p", "lanvault-ffi"
    )
    if (-not $SkipWinSvc) {
        $CargoArgs += @("-p", "lanvault-win-svc")
    }
    $CargoArgs += @("--target", $TargetTriple)

    Write-Host "[EveryoneNAS v$AppVersion][Windows] 执行: cargo $($CargoArgs -join ' ')" -ForegroundColor Cyan
    & cargo @CargoArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Cargo Release 构建失败，退出码: $LASTEXITCODE"
    }
}
finally {
    Pop-Location
}

$CargoReleaseDir = Join-Path $RepoRoot "target\$TargetTriple\release"
$FfiDllPath = Join-Path $CargoReleaseDir "lanvault_ffi.dll"
if (-not (Test-Path $FfiDllPath)) {
    throw "未找到编译产物: $FfiDllPath"
}

$WinSvcExePath = Join-Path $CargoReleaseDir "lanvault-win-svc.exe"
if (-not $SkipWinSvc -and -not (Test-Path $WinSvcExePath)) {
    throw "未找到 Windows SCM 服务编译产物: $WinSvcExePath"
}

# 3. 构建 Flutter Windows Release（开启 Dart 混淆与符号剥离）
Push-Location $FlutterDir
try {
    $SymbolsDir = "build/symbols/windows/$AppVersion"
    $FlutterArgs = @(
        "build", "windows",
        "--release",
        "--obfuscate",
        "--split-debug-info=$SymbolsDir"
    )
    Write-Host "[EveryoneNAS v$AppVersion][Windows] 执行: flutter $($FlutterArgs -join ' ')" -ForegroundColor Cyan
    & flutter @FlutterArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Flutter Windows Release 构建失败，退出码: $LASTEXITCODE"
    }
}
finally {
    Pop-Location
}

# 4. 校验 Flutter 产物，在独立目录中组包。
$FlutterReleaseDir = Join-Path $FlutterDir "build\windows\x64\runner\Release"
if (-not (Test-Path $FlutterReleaseDir)) {
    # 兼容旧版 Flutter 输出路径
    $LegacyReleaseDir = Join-Path $FlutterDir "build\windows\runner\Release"
    if (Test-Path $LegacyReleaseDir) {
        $FlutterReleaseDir = $LegacyReleaseDir
    }
    else {
        throw "未找到 Flutter Windows Release 输出目录: $FlutterReleaseDir"
    }
}

foreach ($RequiredFile in @("lanvault_app.exe", "flutter_windows.dll", "data\app.so", "data\icudtl.dat")) {
    $RequiredPath = Join-Path $FlutterReleaseDir $RequiredFile
    if (-not (Test-Path -LiteralPath $RequiredPath -PathType Leaf) -or (Get-Item -LiteralPath $RequiredPath).Length -eq 0) {
        throw "Flutter Release 缺少必要文件或文件为空: $RequiredPath"
    }
}

$StageId = [Guid]::NewGuid().ToString("N")
$StageDir = Join-Path $DistRoot ".windows-release-$StageId"
$StageZip = "$StageDir.zip"
$StageChecksum = "$StageZip.sha256"
New-Item -ItemType Directory -Path $StageDir -Force | Out-Null
Get-ChildItem -LiteralPath $FlutterReleaseDir -Force |
    Where-Object { $_.Name -notin @("lanvault_ffi.dll", "lanvault-win-svc.exe") } |
    ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $StageDir -Recurse }

Copy-Item -LiteralPath $FfiDllPath -Destination $StageDir
if (-not $SkipWinSvc) {
    Copy-Item -LiteralPath $WinSvcExePath -Destination $StageDir
}
Set-Content -LiteralPath (Join-Path $StageDir "VERSION.txt") -Value $AppVersion -Encoding ASCII

Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($StageDir, $StageZip, [IO.Compression.CompressionLevel]::Optimal, $false)
$Hash = (Get-FileHash -LiteralPath $StageZip -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath $StageChecksum -Value "$Hash  $ArchiveName" -Encoding ASCII

$PublishLock = [Threading.Mutex]::new($false, "Local\EveryoneNAS-Windows-Release")
$Locked = $false
$PublishedMoves = [Collections.Generic.List[object]]::new()
try {
    try {
        $Locked = $PublishLock.WaitOne([TimeSpan]::FromSeconds(30))
    } catch [Threading.AbandonedMutexException] {
        $Locked = $true
    }
    if (-not $Locked) {
        throw "等待 Windows 归档发布锁超时。"
    }

    $Moves = @()
    $Previous = Join-Path $DistRoot "windows-release-backup-$StageId"
    foreach ($ExistingOutput in $OutputPaths) {
        if (-not (Test-Path -LiteralPath $ExistingOutput)) {
            continue
        }
        if (-not $Clean) {
            throw "发行输出已被其他构建占用: $ExistingOutput"
        }
        $Item = Get-Item -LiteralPath $ExistingOutput -Force
        if (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $Item.LinkType) {
            throw "发行输出指向链接，无法安全归档: $ExistingOutput"
        }
        $Moves += @{ Source = $ExistingOutput; Destination = (Join-Path $Previous $Item.Name) }
    }
    if ($Moves.Count -gt 0) {
        New-Item -ItemType Directory -Path $Previous | Out-Null
    }
    $Moves += @{ Source = $StageDir; Destination = $DistDir }
    # Publish the archive before its checksum so the two never disagree.
    $Moves += @{ Source = $StageZip; Destination = $ArchivePath }
    $Moves += @{ Source = $StageChecksum; Destination = $ChecksumPath }
    foreach ($Move in $Moves) {
        Move-ReleaseItem $Move.Source $Move.Destination
        $PublishedMoves.Add($Move)
    }
} catch {
    for ($Index = $PublishedMoves.Count - 1; $Index -ge 0; $Index--) {
        $Move = $PublishedMoves[$Index]
        try {
            Move-ReleaseItem $Move.Destination $Move.Source
        } catch {
            Write-Warning "无法回滚发行文件移动，请检查 $($Move.Destination)"
        }
    }
    $FailedDir = Join-Path $DistRoot "windows-release-failed-$StageId"
    foreach ($Leftover in @($StageDir, $StageZip, $StageChecksum)) {
        if (Test-Path -LiteralPath $Leftover) {
            New-Item -ItemType Directory -Path $FailedDir -Force | Out-Null
            try {
                Move-ReleaseItem $Leftover (Join-Path $FailedDir (Split-Path $Leftover -Leaf))
            } catch {
                Write-Warning "无法移动未发布的暂存产物: $Leftover"
            }
        }
    }
    throw
} finally {
    if ($Locked) {
        $PublishLock.ReleaseMutex()
    }
    $PublishLock.Dispose()
}

Write-Host ""
Write-Host "[EveryoneNAS v$AppVersion][Windows] 发行版构建完成，归档清单:" -ForegroundColor Green
Get-ChildItem -Path $DistDir -File | Format-Table Name, @{Label = "Size(MB)"; Expression = { [math]::Round($_.Length / 1MB, 2) } }, LastWriteTime -AutoSize
Write-Host "版本归档包: $ArchivePath" -ForegroundColor Green
Write-Host "SHA-256 校验文件: $ChecksumPath" -ForegroundColor Green
Write-Host "调试符号已剥离至: $(Join-Path $FlutterDir "build\symbols\windows\$AppVersion")" -ForegroundColor DarkGray
