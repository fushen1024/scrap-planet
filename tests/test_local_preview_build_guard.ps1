#requires -Version 7.4
<#
.SYNOPSIS
    Read-only preview build audit plus local throwaway path/ACL fixtures.
.DESCRIPTION
    No build, signing, key initialization, secret retrieval, device or SDK actions.
    Inspection exercises real source hashing, not the SDK or export template.
    Negative tests use extracted guards on fake inputs. They never invoke the
    build or signer initialization. Use a fresh pwsh -NoProfile process.
    If the builder changes, re-review it before updating its normalized digest.
#>
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if (-not $IsWindows) { throw 'Use non-elevated PowerShell 7.4+ on Windows with NTFS.' }
$root = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$builder = Join-Path $root 'tools\build_android_local_preview.ps1'
$script:passed = 0

function Check([string]$Label, [bool]$Pass) {
    if (-not $Pass) { throw "Preview guard failed: $Label" }
    $script:passed++
    Write-Output "[PASS] $Label"
}

function Rejected([scriptblock]$Probe, [string]$Pattern) {
    try { $null = & $Probe }
    catch { return $_.Exception.Message -match $Pattern }
    return $false
}

function Digest([string]$Text) {
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
}

Check 'builder exists' ([IO.File]::Exists($builder))
$text = [IO.File]::ReadAllText($builder, [Text.UTF8Encoding]::new($false, $true)).Replace("`r`n", "`n")
$reviewed = '9A443C9575A5E7E9FAD94334CD9C5DDC473372B2C6E26ED6ADCF2C549886CD98'
Check 'reviewed builder including its public inspect path' ((Digest $text) -ceq $reviewed)
$tokens = $null
$errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($text, $builder, [ref]$tokens, [ref]$errors)
Check 'builder parses cleanly' ($errors.Count -eq 0)

# Resolve named statements only in the audited script. Test code is built from
# the already hashed text so replacing the file after review cannot change it.
function Statement([string]$Pattern) {
    $items = @($ast.EndBlock.Statements | Where-Object { $_.Extent.Text -cmatch $Pattern })
    if ($items.Count -ne 1) { throw 'Ambiguous or missing reviewed statement.' }
    return $items[0]
}
$expected = '7D0C283A01B28E5345BFF7B60BCF079A80089C7841E7C6DE75C37F7859455D2A'
$gate = Statement '^if \(\$PSCmdlet\.ParameterSetName'
$inspection = Statement '^if\(-not \$Build -and -not \$InitializeSigner\)'
$profileGuard = Statement '^\$localDir=Assert-Profile'
Check 'pin failure precedes all user paths' ($gate.Extent.EndOffset -lt (Statement '^\$userRoot=').Extent.StartOffset)
Check 'inspect exits before profile, work area and private operations' (
    $inspection.Extent.EndOffset -lt $profileGuard.Extent.StartOffset -and
    $inspection.Extent.Text -ceq 'if(-not $Build -and -not $InitializeSigner){return}' -and
    $inspection.Extent.EndOffset -lt (Statement '^Create-Private \$work$').Extent.StartOffset)

# Only parameter binding plus the rejection branch, never any build action.
$pinCheck = [scriptblock]::Create($text.Substring(0, $gate.Extent.EndOffset) + "`n'accepted'")
$dummy = 'A' * 64
$wrong = 'B' * 64
$forbidden = '667C02D2C046C7A9FCCEFB47BCEEC62DB030B51E2FABD165E1C8343EECC13DE1'
function Pins([string]$Source, [string]$Cert) {
    return & $pinCheck -Build -SourceSHA256 $Source -CertificateSHA256 $Cert
}
Check 'positive control for pin syntax only' ((Pins $expected $dummy) -ceq 'accepted')
$n = 0
foreach ($bad in @('', $wrong, $expected.Substring(1), ($expected + "`n"), ('G' * 64))) {
    $n++
    Check "reject bad source pin $n" (Rejected { Pins $bad $dummy } 'Build requires frozen source')
}
$n = 0
foreach ($bad in @('', ('0' * 64), ('G' * 64), $dummy.Substring(1), ($dummy + "`n"), $forbidden)) {
    $n++
    Check "reject missing, malformed, zero or disallowed certificate pin $n" (
        Rejected { Pins $expected $bad } 'Build requires frozen source')
}

# Audit the original source check and return boundary. Do NOT probe the private
# profile or open SDK, executable or template files in this guard suite.
$toolCall = Statement '^Check-Tools \$sdk \$godotDir$'
$templateCall = Statement '^Require-Hash \$templates '
$front = $text.Substring(0, $inspection.Extent.EndOffset)
$front = $front.Replace($toolCall.Extent.Text, "Write-Output 'MOCK_TOOLS'").Replace(
    $templateCall.Extent.Text, "Write-Output 'MOCK_TEMPLATE'")
$front += "`nthrow 'Inspect fell through its read-only boundary.'"
$inspectTree = [Management.Automation.Language.Parser]::ParseInput($front, $builder, [ref]$tokens, [ref]$errors)
Check 'inspect test slice contains no file writes or process launch' ($errors.Count -eq 0 -and
    $front -cnotmatch 'WriteAll|Set-Content|Out-File|New-Item|Add-Type|CreateDirectory|Process\]|Start-Process|Run-Isolated')

function SourceIdentity {
    foreach ($file in @($builder, (Join-Path $root 'project.godot'), (Join-Path $root 'export_presets.cfg'))) {
        $item = Get-Item -LiteralPath $file
        '{0}:{1}:{2}' -f $item.Length, $item.LastWriteTimeUtc.Ticks, (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    }
}
$before = (SourceIdentity) -join '|'
# Run the pinned text parsed above, not a second read vulnerable to a swapped script.
$preview = @(& ($inspectTree.GetScriptBlock()) -Inspect)
Check 'inspect confirms exact Q source SHA and count' ($preview -ccontains "SourceCount=1521 SourceSHA256=$expected")
Check 'tool and template calls are mock markers only' ($preview -ccontains 'MOCK_TOOLS' -and
    $preview -ccontains 'MOCK_TEMPLATE' -and $preview.Count -eq 4)
Check 'independent app id and build version' ($preview -ccontains (
    'Preview=com.zhaoyiben.scraplanet.preview versionCode=9 versionName=0.8.0-preview.2 Godot=4.7.2 Android=36 BuildTools=36.0.0'))
Check 'source settings and builder have unchanged digest, size and timestamp' ($before -ceq ((SourceIdentity) -join '|'))

# Evaluate the exact profile comparison with synthetic environment values. This
# does not mutate process/user environment or query the actual profile ACL.
$profileDef = Statement '^function Assert-Profile '
$refusal = @($profileDef.Body.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.IfStatementAst]
})
if ($refusal.Count -ne 1) { throw 'Profile check missing' }
$checkProfile = [scriptblock]::Create($refusal[0].Extent.Text.Replace(
    '$env:LOCALAPPDATA', '$providedLocal').Replace('$env:USERPROFILE', '$providedUser'))
function Profile-Probe([string]$user, [string]$local, [string]$providedUser, [string]$providedLocal) {
    & $checkProfile
    return $true
}
$fake = 'C:\Users\GuardOnly'
$localProbe = "$fake\AppData\Local"
Check 'profile comparison accepts a consistent local fixture' (Profile-Probe $fake $localProbe $fake $localProbe)
Check 'redirected local app data rejected' (Rejected { Profile-Probe $fake $localProbe $fake 'D:\Fake' } 'redirected')
Check 'redirected user profile rejected' (Rejected { Profile-Probe $fake $localProbe 'D:\Fake' $localProbe } 'redirected')
$publicDemo = 'C:\Users\Public'
Check 'public profile rejected' (Rejected {
    Profile-Probe $publicDemo "$publicDemo\AppData\Local" $publicDemo "$publicDemo\AppData\Local"
} 'redirected')

# Extract the exact helper definitions, not an approximation or an executable
# copy of the builder body. No signing functions or private paths are imported.
$functions = @('Safe-Dir', 'Safe-Leaf', 'Assert-Private', 'Create-Private', 'Hash', 'Require-Hash', 'Test-Blocked', 'Set-Blocked')
foreach ($name in $functions) {
    $def = @($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq $name
    })
    if ($def.Count -ne 1) { throw "Missing or ambiguous reviewed helper: $name" }
    . ([scriptblock]::Create($def[0].Extent.Text))
}
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
Check 'running as a normal user, not elevated' (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))

# New sibling only; never examine or edit a user's signers, editor settings or save roots.
$parent = Split-Path -Parent $root
$null = Safe-Dir $parent
$work = Join-Path $parent ('preview-guard-' + [guid]::NewGuid().ToString('N'))
if (Test-Path -LiteralPath $work) { throw 'Fixture collision' }
$path = Join-Path $work 'private'
$child = Join-Path $path 'nested'
$file = Join-Path $child 'probe.txt'
$control = Join-Path $work 'acl-control.txt'
$junction = Join-Path $work 'alias'
$untrusted = Join-Path $work 'public-demo'
$sample = 'public-test-only'
$created = $false
$linked = $false
try {
    $null = Create-Private $work
    $created = $true
    $null = Create-Private $path
    $null = [IO.Directory]::CreateDirectory($child)
    [IO.File]::WriteAllText($file, $sample, [Text.Encoding]::ASCII)
    $null = Assert-Private $path
    $null = Assert-Private $file -File
    $owner = (Get-Acl -LiteralPath $path).GetOwner([Security.Principal.SecurityIdentifier])
    Check 'normal-user owner and inherited file are readable' ($owner -eq $sid -and [IO.File]::ReadAllText($file) -ceq $sample)
    $before = (Get-Acl -LiteralPath $path).Sddl
    Check 'already-existing destination rejected' (Rejected { Create-Private $path } 'already exists')
    Check 'existing ACL and public marker left untouched' ($before -ceq (Get-Acl -LiteralPath $path).Sddl -and
        [IO.File]::ReadAllText($file) -ceq $sample)
    # Permission-only probe on a text file with known content. Never execute it.
    $null = & ([scriptblock]::Create((Statement '^Add-Type -TypeDefinition ').Extent.Text))
    [IO.File]::WriteAllText($control, $sample, [Text.Encoding]::ASCII)
    Check 'normal user can request execute access before the control deny' (
        [PreviewAccessProbe]::OpenExisting($control, 32) -eq 0)
    $proof = Set-Blocked $control
    Check 'control access probe returns FILE_EXECUTE error 5 and metadata success' (
        $proof -match 'metadata=0 FILE_EXECUTE=5' -and [PreviewAccessProbe]::OpenExisting($control, 32) -eq 5)
    Check 'text control remains byte-readable and unchanged after deny' (
        [IO.File]::ReadAllText($control) -ceq $sample -and (Hash $control) -ceq (Digest $sample))
    Check 'wrong digest on harmless control rejected' (Rejected { Require-Hash $control $wrong } 'Unverified')
    $null = Require-Hash $control (Digest $sample)
    Check 'pin compare is before secret unwrapping (static audit)' (
        $text.IndexOf('Require-Hash "$keys\public.der" $Expected') -ge 0 -and
        $text.IndexOf('Require-Hash "$keys\public.der" $Expected') -lt $text.IndexOf('::Unprotect('))
    $null = Create-Private $untrusted
    $item = [IO.DirectoryInfo]::new($untrusted)
    $acl = [IO.FileSystemAclExtensions]::GetAccessControl($item, [Security.AccessControl.AccessControlSections]::Access)
    $everyone = [Security.Principal.SecurityIdentifier]::new('S-1-1-0')
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($everyone,
        [Security.AccessControl.FileSystemRights]::Read, [Security.AccessControl.AccessControlType]::Allow))
    [IO.FileSystemAclExtensions]::SetAccessControl($item, $acl)
    Check 'extra read grant to Everyone rejected' (Rejected { Assert-Private $untrusted } 'accessible only')
    $null = New-Item -ItemType Junction -Path $junction -Target $path -ErrorAction Stop
    $linked = $true
    Check 'fixture is an NTFS junction' ([bool]([IO.File]::GetAttributes($junction) -band [IO.FileAttributes]::ReparsePoint))
    Check 'directory reparse rejected' (Rejected { Safe-Dir $junction } 'link|reparse')
    Check 'ancestor reparse rejected' (Rejected { Safe-Dir (Join-Path $junction 'nested') } 'link|reparse')
    Check 'leaf through linked ancestor rejected' (Rejected { Safe-Leaf (Join-Path $junction 'nested\probe.txt') } 'link|reparse')
} finally {
    # Never follow links, enumerate a pre-existing directory, or use recursive deletion.
    if ($created -and [IO.Directory]::Exists($work)) {
        $null = Safe-Dir $work
        if ($linked) {
            if (-not ([IO.File]::GetAttributes($junction) -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Fixture link changed; refusing cleanup'
            }
            [IO.Directory]::Delete($junction, $false)
        }
        foreach ($probe in @($control, $file)) {
            if ([IO.File]::Exists($probe)) {
                $null = Safe-Leaf $probe
                if ([IO.File]::ReadAllText($probe) -cne $sample) { throw 'Fixture changed; refusing cleanup' }
                [IO.File]::Delete($probe)
            }
        }
        foreach ($folder in @($untrusted, $child, $path, $work)) {
            if ([IO.Directory]::Exists($folder)) {
                $null = Safe-Dir $folder
                [IO.Directory]::Delete($folder, $false)
            }
        }
    }
}
Check 'temporary guard directory removed' (-not (Test-Path -LiteralPath $work))

if ($script:passed -ne 41) { throw 'Unexpected guard count' }
Write-Output "Passed $script:passed local guards; SDK and template mocks, no APK, signing, or device operation."
