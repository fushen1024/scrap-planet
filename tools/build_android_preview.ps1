#requires -Version 5.1
<#
.SYNOPSIS
    Export preview game DATA ONLY using the Godot Android preset, never an APK.
.EXAMPLE
    .\tools\build_android_preview.ps1 -ResourceOnly -GodotDir 'C:\Godot472' -BuildToolsDir 'C:\Android\Sdk\build-tools\36.0.0'
.DESCRIPTION
    Requires Godot 4.7.2 x64 Windows and two pinned Build Tools 36.0.0 files on local fixed drives.
    This script does NOT build/sign/install an APK, start Android tools, or use
    a shared editor profile. It creates a new isolated sibling directory.
    The ZIP is a Godot resource pack, not a standalone or installable game.
#>
[CmdletBinding()]
param([switch]$ResourceOnly, [string]$GodotDir, [string]$BuildToolsDir)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $ResourceOnly) {
    throw 'The Windows APK exporter requires Android platform-tools/adb. No device tools are authorized here. Select -ResourceOnly to build game data only.'
}
if (-not $GodotDir -or -not $BuildToolsDir) { throw 'Specify -GodotDir and -BuildToolsDir.' }
$root = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
foreach ($path in @($root, $GodotDir, $BuildToolsDir)) {
    if ($path -notmatch '^[A-Za-z]:[\\/]' -or $path -match '["\x00-\x1f]' -or
        [IO.DriveInfo]::new($path.Substring(0, 1)).DriveType -ne 'Fixed') {
        throw 'Use an absolute local path on a fixed drive.'
    }
}
$work = Join-Path (Split-Path -Parent $root) ('preview-data-' + [guid]::NewGuid().ToString('N'))
$project = Join-Path $work 'project'
$engine = Join-Path $work 'engine'
$editor = Join-Path $engine 'editor_data'
$homeDir = Join-Path $work 'profile'
$isolatedSdk = Join-Path $work 'sdk'
$pack = Join-Path $work 'scrap-planet-0.8.0-preview.1-data.zip'
$utf8 = [Text.UTF8Encoding]::new($false)
$version = '0.8.0-preview.1'
$package = 'com.zhaoyiben.scraplanet.preview'
# Keep this script ASCII so that it works in legacy Windows PowerShell, too.
$label = -join [char[]](0x5E9F,0x7269,0x661F,0x7403,0x9884,0x89C8)
function Mk([string]$Path) {
    [void][IO.Directory]::CreateDirectory($Path)
}
function Write-Text([string]$Path, [string]$Text) {
    [IO.File]::WriteAllText($Path, $Text.Replace([string][char]13, ''), $utf8)
}
function Hash([string]$Path) {
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}
function Require-Hash([string]$Path, [string]$Expected) {
    if ((Hash $Path) -cne $Expected) { throw "Tool hash mismatch: $Path" }
}
function Copy-Pinned([string]$Source, [string]$Target, [string]$Expected) {
    [IO.File]::Copy($Source, $Target, $false)
    Require-Hash $Target $Expected
}
if (Test-Path -LiteralPath $work) { throw 'Refusing to reuse a previous build.' }
Write-Host "Workspace: $work"
foreach ($dir in @($project, $editor, $isolatedSdk, $homeDir, "$homeDir\temp")) { Mk $dir }
$console = 'Godot_v4.7.2-stable_win64_console.exe'
$binary = 'Godot_v4.7.2-stable_win64.exe'
Copy-Pinned "$GodotDir\$console" "$engine\$console" 'C8F0A6BC45A19B33541501E57F6F7CD972AB18453743266339D495CBBE846643'
Copy-Pinned "$GodotDir\$binary" "$engine\$binary" 'AB1824F85BFD8E0E4128182C000C4003A3E042245B2967848D089B2A04B22424'
# The editor checks for these two files even while exporting only game data.
# Copy just these, never platform-tools, SDK profiles, signing keys or Java.
$bt = Join-Path $isolatedSdk 'build-tools\36.0.0'
Mk "$bt\lib"
Copy-Pinned "$BuildToolsDir\apksigner.bat" "$bt\apksigner.bat" '549DD0028B0314A5112D6B56E2DE7800E713F297DA4508B513A735546E52CE38'
Copy-Pinned "$BuildToolsDir\lib\apksigner.jar" "$bt\lib\apksigner.jar" '3716D9311E55D2B0918A2FD9D54BA9E406C5F6ABEEA700B287F11259BC163DEC'
Write-Text "$engine\_sc_" ''
$settings = @"
[gd_resource type="EditorSettings" format=3]

[resource]
network/connection/network_mode = 0
export/android/android_sdk_path = "$($isolatedSdk.Replace('\','/'))"
"@
Write-Text "$editor\editor_settings-4.7.tres" $settings

function Run-Godot([string[]]$Params, [string]$Log) {
    if (Test-Path -LiteralPath "$isolatedSdk\platform-tools") { throw 'Unexpected device tooling.' }
    $psi = [Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = "$engine\$console"
    $psi.WorkingDirectory = $work
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    # Arguments are constructed below; reject embedded quotes or ambiguous trailing slashes.
    $psi.Arguments = ($Params | ForEach-Object {
        if ($_ -match '["\r\n]|\\$') { throw 'Invalid tool argument.' }
        '"' + $_ + '"'
    }) -join ' '
    $clean = @{
        SystemRoot=$env:SystemRoot; WINDIR=$env:SystemRoot; COMSPEC="$env:SystemRoot\System32\cmd.exe"
        PATH="$env:SystemRoot\System32;$env:SystemRoot"
        USERPROFILE=$homeDir; HOME=$homeDir; APPDATA=$homeDir; LOCALAPPDATA=$homeDir
        TEMP="$homeDir\temp"; TMP="$homeDir\temp"; TMPDIR="$homeDir\temp"
        ANDROID_HOME=$isolatedSdk; ANDROID_SDK_ROOT=$isolatedSdk; ANDROID_USER_HOME=$homeDir
    }
    $psi.EnvironmentVariables.Clear()
    foreach ($pair in $clean.GetEnumerator()) { $psi.EnvironmentVariables[$pair.Key] = $pair.Value }
    $proc = [Diagnostics.Process]::Start($psi)
    try {
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        $text = $stdout.Result + [Environment]::NewLine + $stderr.Result
        Write-Text "$work\$Log.log" $text
        if ($proc.ExitCode -ne 0 -or $text -match '(?im)^\s*(?:SCRIPT )?(?:ERROR|WARNING|FATAL):') {
            throw "Godot failed ($($proc.ExitCode)); stage: $Log"
        }
    } finally { $proc.Dispose() }
}

# Only copy runtime inputs. No user://, .godot, tests, docs, art-review scenes, or secrets.
function Inputs {
    foreach ($ancestor in @($root, "$root\scenes", "$root\licenses")) {
        if ([IO.File]::GetAttributes($ancestor) -band [IO.FileAttributes]::ReparsePoint) {
            throw "No linked inputs: $ancestor"
        }
    }
    'project.godot'
    'export_presets.cfg'
    foreach ($dir in @('assets','core','data','scenes/game','systems','ui')) {
        $base = Join-Path $root $dir
        $queue = [Collections.Generic.Queue[string]]::new()
        $queue.Enqueue($base)
        while ($queue.Count) {
            $folder = $queue.Dequeue()
            if ([IO.File]::GetAttributes($folder) -band [IO.FileAttributes]::ReparsePoint) {
                throw "No linked inputs: $folder"
            }
            foreach ($child in [IO.Directory]::EnumerateDirectories($folder)) { $queue.Enqueue($child) }
            foreach ($file in [IO.Directory]::EnumerateFiles($folder)) {
                $rel = $file.Substring($root.Length + 1).Replace('\','/')
                if ($rel -cmatch '^assets/(?:fonts/OFL\.txt|.+\.(?:png|ttf|wav|import|gdshader|gdshader\.uid|tres))$' -or
                    $rel -cmatch '^(?:core|data|scenes/game|systems|ui)/.+\.(?:gd|gd\.uid|tscn|tres)$' -or
                    $rel -cmatch '^data/(?:buffs|level_[123]|levels|v0_1_test_map|waste_defs)\.json$') {
                    $rel
                }
            }
        }
    }
    'licenses/GODOT_ENGINE.txt'
    'licenses/GODOT_THIRD_PARTY.txt'
    'licenses/FUSION_PIXEL_OFL.txt'
}
$files = @(Inputs | Sort-Object)
$source = foreach ($rel in $files) {
    $from = Join-Path $root $rel
    if ([IO.File]::GetAttributes($from) -band [IO.FileAttributes]::ReparsePoint) {
        throw "No linked inputs: $rel"
    }
    $to = Join-Path $project $rel
    Mk (Split-Path -Parent $to)
    $hash = Hash $from
    Copy-Pinned $from $to $hash
    "$hash  $rel"
}
Write-Text "$work\source.sha256" (($source -join [char]10) + [char]10)
$preset = "$project\export_presets.cfg"
$cfg = [IO.File]::ReadAllText($preset)
$overrides = @{
    'version/code'='8'
    'version/name'='"' + $version + '"'
    'package/unique_name'='"' + $package + '"'
    'package/name'='"' + $label + '"'
    'package/signed'='false'
    'include_filter'='"data/*.json,licenses/*.txt,assets/fonts/OFL.txt"'
    'export_path'='"../scrap-planet-0.8.0-preview.1-data.zip"'
}
foreach ($key in $overrides.Keys) {
    $line = '(?m)^' + [regex]::Escape($key) + '=[^\r\n]*'
    if ([regex]::Matches($cfg, $line).Count -ne 1) { throw "Unexpected export setting: $key" }
    $cfg = [regex]::Replace($cfg, $line, ($key + '=' + $overrides[$key]))
}
Write-Text $preset $cfg
$inputList = foreach ($rel in $files) { "$(Hash (Join-Path $project $rel))  $rel" }
Write-Text "$work\input.sha256" (($inputList -join [char]10) + [char]10)
$editorArgs = @('--headless', '--path', $project)
Run-Godot ($editorArgs + '--import') 'import'
Run-Godot ($editorArgs + @('--export-pack','Android',$pack)) 'export-pack'

# Inspect the actual ZIP rather than relying solely on Godot's exit code.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead($pack)
try {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $archive.Entries) {
        $name = $entry.FullName
        if (-not $seen.Add($name) -or $name -match '(^/|\\|:|(^|/)\.\.?/)' -or
            $name -notmatch '^(?:\.godot/|assets/|core/|data/|licenses/|scenes/game/|systems/|ui/|project\.binary$)' -or
            $name -match '\.(?:apk|aab|exe|dll|so|dex|gd|zip|log|keystore|jks|p12|pfx|pem|key|py|ps1)$') {
            throw "Unexpected ZIP entry: $name"
        }
    }
    foreach ($name in @('project.binary','scenes/game/game.tscn.remap','scenes/game/game.gdc')) {
        if (-not $archive.GetEntry($name)) { throw "Missing game entry: $name" }
    }
    foreach ($rel in $files) {
        if ($rel -cmatch '\.gd$' -and -not $archive.GetEntry($rel + 'c')) {
            throw "Missing compiled script: $rel"
        }
        if ($rel -cmatch '\.import$' -and -not $archive.GetEntry($rel)) {
            throw "Missing imported asset: $rel"
        }
        if ($rel -cmatch '\.(json|txt)$') {
            $entry = $archive.GetEntry($rel)
            if (-not $entry) { throw "Missing config/notice: $rel" }
            $stream = $entry.Open()
            try { $actual = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash }
            finally { $stream.Dispose() }
            Require-Hash (Join-Path $project $rel) $actual
        }
    }
} finally { $archive.Dispose() }

# Smoke-load only the pack from outside the staged project. This is a desktop
# check, not an Android install, device, save-upgrade or performance test.
Run-Godot @('--headless','--verbose','--main-pack',$pack,'--quit-after','3') 'smoke'
$smoke = [IO.File]::ReadAllText("$work\smoke.log")
foreach ($res in @('game.gd','game.tscn')) {
    if (-not $smoke.Contains("Completed load for: 'res://scenes/game/$res'")) {
        throw "The packed entry scene was not loaded: $res"
    }
}
foreach ($line in $source) {
    Require-Hash (Join-Path $root $line.Substring(66)) $line.Substring(0,64)
}
foreach ($line in $inputList) {
    Require-Hash (Join-Path $project $line.Substring(66)) $line.Substring(0,64)
}
$checks = foreach ($path in @($pack, "$work\source.sha256", "$work\input.sha256")) {
    "$(Hash $path)  $([IO.Path]::GetFileName($path))"
}
Write-Text "$work\checksums.sha256" (($checks -join [char]10) + [char]10)
Write-Host "Verified data pack ($($seen.Count) entries; desktop check only, NOT an APK):"
Write-Host ($checks -join [Environment]::NewLine)
