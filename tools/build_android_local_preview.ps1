#Requires -Version 7.4
<#
Local preview only. Run from a fresh pwsh -NoProfile -File process on Windows.
  -Inspect                              Read-only (also the default).
  -InitializeSigner                     ONE time, local user, no APK.
  -Build -SourceSHA256 ... -CertificateSHA256 ...
No signing fallback, custom targets, system editor, Gradle, device or install path.
Keep the public certificate digest with the local release record. Never copy the
signing directory into a project or a build. DPAPI does not protect from other
processes running as this user; losing the profile can mean losing update access.
This independent package cannot upgrade the original app or the Q debug draft.
#>
[CmdletBinding(DefaultParameterSetName='Inspect')]
param(
    [Parameter(ParameterSetName='Inspect')][switch]$Inspect,
    [Parameter(ParameterSetName='Initialize')][switch]$InitializeSigner,
    [Parameter(ParameterSetName='Build')][switch]$Build,
    [Parameter(ParameterSetName='Build')][string]$SourceSHA256,
    [Parameter(ParameterSetName='Build')][string]$CertificateSHA256
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if (-not $IsWindows -or $MyInvocation.InvocationName -eq '.') {throw 'Use pwsh -NoProfile -File on Windows.'}
$sourcePin='7D0C283A01B28E5345BFF7B60BCF079A80089C7841E7C6DE75C37F7859455D2A'
if ($PSCmdlet.ParameterSetName -eq 'Build' -and (-not $Build -or
    $SourceSHA256 -cnotmatch '\A[A-Fa-f0-9]{64}\z' -or $SourceSHA256 -ne $sourcePin -or
    $CertificateSHA256 -cnotmatch '\A[A-Fa-f0-9]{64}\z' -or $CertificateSHA256 -match '^0{64}$' -or
    $CertificateSHA256 -eq '667C02D2C046C7A9FCCEFB47BCEEC62DB030B51E2FABD165E1C8343EECC13DE1')) {
    throw 'Build requires frozen source and independent preview certificate SHA256 pins.'
}
$root=[IO.Directory]::GetParent($PSScriptRoot).FullName
$userRoot=[Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
$godotDir=Join-Path $userRoot 'AppData\Local\Temp\waste_planet_godot_472_8c14'
$sdk=Join-Path $userRoot 'AppData\Local\Android\Sdk'
$jdk='C:\.jdk\jdk-21.0.9'
$templates=Join-Path $userRoot 'Downloads\Godot_v4.7.2-stable_export_templates.tpz'
$console='Godot_v4.7.2-stable_win64_console.exe'
$binary='Godot_v4.7.2-stable_win64.exe'
$utf8=[Text.UTF8Encoding]::new($false)
$version='0.8.0-preview.2'
$package='com.zhaoyiben.scraplanet.preview'
$label='废物星球预览'
$releasePin='6D1BB2CFA126A1B1C87E064A35B3CBD181BEF0EC784DEC1EFD1D64DFFA8BE6CB'
$enginePins=@{
    $binary='AB1824F85BFD8E0E4128182C000C4003A3E042245B2967848D089B2A04B22424'
    $console='C8F0A6BC45A19B33541501E57F6F7CD972AB18453743266339D495CBBE846643'
}
$jdkPins=@{
    'bin\java.exe'='F59D8C435B1AA95D97AC04E6CE66276FEC1F0B90D95DAFACC0210E1B1D85CA58'
    'bin\keytool.exe'='9D271D669C9A18E766F148FB66734008818334F7A21A1757E501841099FB2AA6'
    'bin\jli.dll'='B6CEB8B165F981FF5304877D486AD4BD9021A0E9DDCBA79FA1E517EE39DCFB87'
    'bin\server\jvm.dll'='AC2A59C5C70A9056C13CCA0743D65EB972CEE7DC888C2EA6C41D92CF8B0ACF9C'
    'lib\modules'='985B0AA8916CC9982581938B6345304D6114C718911F1613EBC12D30044F193D'
    'conf\security\java.security'='C34C3504E41AF63639661AEDF8D0864D8157DF0980DC4C22D014A7170C5897E1'
}
$tools = @{
    'platform-tools\adb.exe'='B4A6B455702684652CCCF7B46258B29E653538904359A58FD4931CF3EF286B3F'
    'platform-tools\AdbWinApi.dll'='C1D653030B4BDE65D3E07E4D0B0979E17BE56DF1436CDD15528630F27808050D'
    'platform-tools\AdbWinUsbApi.dll'='0710E894D9B40F71A670C13C694079D564C92C1279DA382CFE4850983AAEBE1B'
    'platform-tools\source.properties'='2DCCD788C0234D8CF7F7457377E57F57527A86A629C6ED54FEB8AF0F549DAC38'
    'build-tools\36.0.0\source.properties'='7DEE6632E9AD6CB111DA2BB99D747211E27927061B1276D040BB1D71FDED5EBB'
    'build-tools\36.0.0\aapt.exe'='C528418AF0C5152650D9532485F371E8EED98E1436D1AB1A197580B97917B561'
    'build-tools\36.0.0\aapt2.exe'='BABF3122E515DDB954C5AC4669E085CE990536C035E3072DE30127BDDD6E3608'
    'build-tools\36.0.0\zipalign.exe'='C503C7DA88BD4F6CDDBCC8D3FEBD41E1E5022A525147F05F8CAF4602353409C0'
    'build-tools\36.0.0\libwinpthread-1.dll'='964C122CB964679961547254C470AD298C84037AFA58BC9461F25197656D0544'
    'build-tools\36.0.0\apksigner.bat'='549DD0028B0314A5112D6B56E2DE7800E713F297DA4508B513A735546E52CE38'
    'build-tools\36.0.0\lib\apksigner.jar'='3716D9311E55D2B0918A2FD9D54BA9E406C5F6ABEEA700B287F11259BC163DEC'
    'platforms\android-36\android.jar'='D9EB9DA824D9E247A352F570F01E1169E725B2954BCA9E283A71786C59B59F9A'
    'platforms\android-36\source.properties'='72291FF6611DBFC46FDFB6DE2821C4A62C87BEFA5200713847EDA426E3A501C2'
}

function Safe-Dir([string]$Path) {
    $dir=[IO.DirectoryInfo]::new($Path)
    $drive=[IO.DriveInfo]::new($dir.Root.FullName)
    if($drive.DriveType -ne 'Fixed' -or $drive.DriveFormat -ne 'NTFS'){throw 'Local fixed NTFS storage required.'}
    while($null -ne $dir) {
        if(-not $dir.Exists -or $dir.LinkTarget -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw 'Expected existing unlinked directory and parents.'
        }
        $dir=$dir.Parent
    }
}
function Safe-Leaf([string]$Path) {
    $file=[IO.FileInfo]::new($Path)
    if(-not $file.Exists -or $file.LinkTarget -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Expected existing ordinary file.'
    }
    Safe-Dir $file.DirectoryName
}
function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
function Require-Hash([string]$Path,[string]$Expected) {
    Safe-Leaf $Path
    if ((Hash $Path) -cne $Expected) {throw 'Unverified binary or data'}
}
function Check-Tools([string]$SDKDir,[string]$EngineDir) {
    foreach ($rel in $tools.Keys) {Require-Hash (Join-Path $SDKDir $rel) $tools[$rel]}
    foreach ($rel in $enginePins.Keys) {Require-Hash (Join-Path $EngineDir $rel) $enginePins[$rel]}
    foreach ($rel in $jdkPins.Keys) {Require-Hash (Join-Path $jdk $rel) $jdkPins[$rel]}
}
# Freeze the runtime subset before staging or signing. Include notices and all runtime art.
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

function Source-List {
    $rows=foreach($rel in @(Inputs | Sort-Object)) {
        if ($rel -cmatch '[:\\\r\n]' -or $rel.Contains('..')) {throw 'Unsafe runtime input'}
        $src=Join-Path $root $rel
        Safe-Leaf $src
        "$(Hash $src)  $rel"
    }
    $list=($rows -join [char]10)+[char]10
    $digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($list)))
    if($rows.Count -ne 1521 -or $digest -cne $sourcePin) {throw 'Unexpected runtime file list, order or content.'}
    return $rows
}
Safe-Leaf $PSCommandPath
Require-Hash "$root\export_presets.cfg" '21B80D7F9B6E77CFA4A5F16D833FB45DEB58BA4FD3D53370F41BDA27388B597D'
$source=@(Source-List)
Check-Tools $sdk $godotDir
Require-Hash $templates 'F298490B8D44D934BE425A5A65A51BF15F422428B229A06A6E11D9FFEA248011'
Write-Output "SourceCount=$($source.Count) SourceSHA256=$sourcePin"
Write-Output "Preview=$package versionCode=9 versionName=$version Godot=4.7.2 Android=36 BuildTools=36.0.0"
if(-not $Build -and -not $InitializeSigner){return}

function Assert-Profile {
    $local=[Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    $user=[Environment]::GetFolderPath([Environment+SpecialFolder]::UserProfile)
    if(-not $user -or $local -ne "$user\AppData\Local" -or $env:LOCALAPPDATA -ne $local -or
       $user -ne $env:USERPROFILE -or $user -notmatch '^[A-Za-z]:\\Users\\[^\\]+$' -or
       $local -match '(?i)\\(OneDrive[^\\]*|Dropbox|Packages|Temp|Public|Default|!sandbox[^\\]*)\\') {
        throw 'Refusing a redirected or temporary user profile.'
    }
    Safe-Dir $local
    return $local
}
function Assert-Private([string]$Path,[switch]$File){
    if($File){ Safe-Leaf $Path; $item=[IO.FileInfo]::new($Path) }
    else { Safe-Dir $Path; $item=[IO.DirectoryInfo]::new($Path) }
    $acl=[IO.FileSystemAclExtensions]::GetAccessControl($item)
    $rules=@($acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]))
    if((-not $File -and -not $acl.AreAccessRulesProtected) -or
       $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $sid.Value -or
       $rules.Count -ne 1 -or $rules[0].IdentityReference.Value -ne $sid.Value -or
       $rules[0].AccessControlType -ne 'Allow' -or $rules[0].FileSystemRights -ne 'FullControl') {
        throw 'Private path must be owned and accessible only by the current account.'
    }
}
function Create-Private([string]$Path){
    if(Test-Path -LiteralPath $Path){throw 'Private destination already exists'}
    Safe-Dir ([IO.Path]::GetDirectoryName($Path))
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetOwner($sid)
    $acl.SetAccessRuleProtection($true,$false)
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::FullControl,
        ([Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'),
        [Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
    [IO.FileSystemAclExtensions]::Create([IO.DirectoryInfo]::new($Path),$acl)
    Assert-Private $Path
}
$localDir=Assert-Profile
$sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
if(-not $sid.IsAccountSid()){throw 'Interactive user required.'}
$vault=Join-Path $localDir 'ScrapPlanetPreviewSigning-v1'
$base=[IO.Directory]::GetParent($root).FullName
if($vault.StartsWith($root+'\',[StringComparison]::OrdinalIgnoreCase) -or
   $root.StartsWith($vault+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'Invalid signing directory boundary'}
if($InitializeSigner -and (Test-Path -LiteralPath $vault)){throw 'Refusing to overwrite an existing signing directory.'}
if($Build -and -not (Test-Path -LiteralPath $vault -PathType Container)){throw 'Initialize the local preview signer separately first.'}
$work=Join-Path $base ('preview-local-'+[guid]::NewGuid().ToString('N'))
Create-Private $work
$project=Join-Path $work 'project'
$engine=Join-Path $work 'engine'
$editor=Join-Path $engine 'editor_data'
$homeDir=Join-Path $work 'profile'
$isolatedSdk=Join-Path $work 'sdk'
$bt=Join-Path $isolatedSdk 'build-tools\36.0.0'
$preset=Join-Path $project 'export_presets.cfg'
$settingsFile=Join-Path $editor 'editor_settings-4.7.tres'
$unsigned=Join-Path $work 'unsigned.apk'
$aligned=Join-Path $work 'aligned.apk'
$draft=Join-Path $work 'candidate.apk'
$result=Join-Path $work "scrap-planet-$version.apk"
function Mk([string]$Path) {
    if(-not $Path.StartsWith($work+'\',[StringComparison]::Ordinal)) { throw 'New files must stay inside disposable workspace.' }
    [void][IO.Directory]::CreateDirectory($Path)
}
function Write-Text([string]$Path, [string]$Text) {
    if(-not $Path.StartsWith($work+'\',[StringComparison]::Ordinal)) { throw 'New files must stay inside disposable workspace.' }
    [IO.File]::WriteAllText($Path, $Text.Replace([string][char]13, ''), $utf8)
}

Mk "$homeDir\temp"
$env:TEMP=$env:TMP=$env:TMPDIR="$homeDir\temp"
$keys=$vault
$secret=$null
$bins = @{
    godot = "$engine\$console"
    cert = "$jdk\bin\keytool.exe"
    verifier = "$jdk\bin\java.exe"
    align = "$bt\zipalign.exe"
    inspect = "$bt\aapt.exe"
    resources = "$bt\aapt2.exe"
}
function Run-Isolated([string]$Tool, [string[]]$Params, [string]$Log, [switch]$Private) {
    if(-not $bins.ContainsKey($Tool) -or ($Private -and ($Tool -notin @('cert','verifier') -or -not $secret))) {
        throw 'Unapproved operation'
    }
    if($Private){Assert-Private $keys}
    if ($Tool -eq 'godot'){
        $check=Require-Staged
        Write-Text "$work\$Log.access.txt" (($check -join [char]10)+[char]10)
    }
    $psi=[Diagnostics.ProcessStartInfo]::new()
    $psi.FileName=$bins[$Tool]
    $psi.WorkingDirectory=if($Private){$keys}else{$work}
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true
    $psi.RedirectStandardError=$true
    $psi.RedirectStandardInput=$true
    $psi.StandardOutputEncoding=$utf8
    $psi.StandardErrorEncoding=$utf8
    foreach($item in $Params){$psi.ArgumentList.Add($item)}
    $clean=@{
        SystemRoot=$env:SystemRoot; WINDIR=$env:SystemRoot; COMSPEC="$env:SystemRoot\System32\cmd.exe"
        PATH="$env:SystemRoot\System32;$env:SystemRoot"
        USERPROFILE=$homeDir; HOME=$homeDir; APPDATA=$homeDir; LOCALAPPDATA=$homeDir
        TEMP="$homeDir\temp"; TMP="$homeDir\temp"; TMPDIR="$homeDir\temp"
        ANDROID_HOME=$isolatedSdk; ANDROID_SDK_ROOT=$isolatedSdk; ANDROID_USER_HOME=$homeDir; JAVA_HOME=$jdk
    }
    $psi.EnvironmentVariables.Clear()
    foreach ($pair in $clean.GetEnumerator()) {$psi.EnvironmentVariables[$pair.Key]=$pair.Value}
    if($Private){ $psi.EnvironmentVariables['LOCAL_PREVIEW_PASSWORD'] = $secret }
    $proc=[Diagnostics.Process]::Start($psi)
    try{
        $proc.StandardInput.Close()
        $stdout=$proc.StandardOutput.ReadToEndAsync()
        $stderr=$proc.StandardError.ReadToEndAsync()
        $proc.WaitForExit()
        $logText=$stdout.Result + [Environment]::NewLine + $stderr.Result
        if($Private){
            $logText="$Log exit=$($proc.ExitCode)" + [char]10
        }else{
            if($secret -and $logText.Contains($secret)) {throw 'Unexpected private output'}
            foreach($hidden in @($keys,$vault,$work,$userRoot)) {
                $logText=$logText.Replace($hidden,'[isolated]').Replace($hidden.Replace('\','/'),'[isolated]')
            }
        }
        Write-Text "$work\$Log.log" $logText
        Write-Host "$Log exit=$($proc.ExitCode)"
        if($proc.ExitCode -ne 0){throw "Stage failed: $Log"}
        if($Tool -eq 'godot' -and ($logText -match '(?im)^\s*(?:SCRIPT )?(?:ERROR|WARNING|FATAL):' -or $logText -match '(?i)\badb(?:\.exe)?\b|kill-server|installing to device|running on device|unauthorized device')){
            throw "Unexpected editor diagnostics: $Log"
        }
    } finally { $psi.EnvironmentVariables.Clear(); $proc.Dispose() }
}

$certOpts=@("-J-Duser.home=$homeDir","-J-Djava.io.tmpdir=$homeDir\temp",'-J-Duser.language=en')
$identity=@('-keystore','signer.p12','-alias','preview','-storetype','PKCS12','-storepass:env','LOCAL_PREVIEW_PASSWORD')
$scope=[Security.Cryptography.DataProtectionScope]::CurrentUser
function Assert-Vault([string]$Path) {
    Assert-Private $Path
    $items=[IO.Directory]::GetFileSystemEntries($Path)
    if($items.Length -ne 3){throw 'Unexpected signing directory contents.'}
    foreach($name in @('public.der','signer.p12','password.dpapi')) {
        $leaf=Join-Path $Path $name
        Assert-Private $leaf -File
        if((Get-Item -LiteralPath $leaf -Force).LinkType){throw 'No linked signing files.'}
    }
}
function Entropy([string]$Dir) {
    $certPin=Hash "$Dir\public.der"
    $storeHash=Hash "$Dir\signer.p12"
    return ,$utf8.GetBytes("local-preview-v1:$package/$certPin/$storeHash")
}
# The password never appears in argv, Godot, the caller's environment or logs.
# On failure leave a private partial folder alone; never replace any prior identity.
function Prove-Signer([string]$Expected) {
    Assert-Vault $keys
    Require-Hash "$keys\public.der" $Expected
    $raw=[Security.Cryptography.ProtectedData]::Unprotect(
        [IO.File]::ReadAllBytes("$keys\password.dpapi"),(Entropy $keys),$scope)
    try{
        if($raw.Length -ne 36){throw 'Invalid signing credential.'}
        $secret=[Convert]::ToBase64String($raw)
        Run-Isolated 'cert' ($certOpts+@('-exportcert')+$identity+@('-file',"$work\signer.der")) 'cert-public' -Private
        Require-Hash "$work\signer.der" $Expected
        return $secret
    } finally { [Array]::Clear($raw); $secret=$null }
}
if($InitializeSigner){
    $keys=Join-Path $localDir ('.ScrapPlanetPreviewSigning-init-'+[guid]::NewGuid().ToString('N'))
    try{
        Create-Private $keys
        $raw=[Security.Cryptography.RandomNumberGenerator]::GetBytes(36)
        try{
            $secret=[Convert]::ToBase64String($raw)
            Run-Isolated 'cert' ($certOpts+@('-genkeypair')+$identity+@('-keyalg','RSA','-keysize','3072',
                '-validity','10950','-dname','CN=Scrap Planet Local Preview','-noprompt')) 'cert-generate' -Private
            Run-Isolated 'cert' ($certOpts+@('-exportcert')+$identity+@('-file','public.der')) 'cert-pin' -Private
            foreach($item in @('public.der','signer.p12')){Assert-Private "$keys\$item" -File}
            $blob=[Security.Cryptography.ProtectedData]::Protect($raw,(Entropy $keys),$scope)
            $out=[IO.File]::Open("$keys\password.dpapi",'CreateNew','Write','None')
            try { $out.Write($blob,0,$blob.Length); $out.Flush($true) } finally { $out.Dispose() }
        } finally { [Array]::Clear($raw); $secret=$null }
        $pin=Hash "$keys\public.der"
        $null=Prove-Signer $pin
        # Same-volume atomic rename. Never overwrite another concurrent initialization.
        [IO.Directory]::Move($keys,$vault)
        Assert-Vault $vault
        Require-Hash "$vault\public.der" $pin
        Write-Output "CertificateSHA256=$pin"
        Write-Output "PublicCertificate=$work\signer.der"
        Write-Output 'Initialized independent preview signer. ACL and DPAPI CurrentUser round-trip passed.'
    } catch {throw 'Local preview signer initialization failed. No fallback or automatic replacement.'}
    finally { $secret=$null }
    return
}
$certHash=$CertificateSHA256.ToUpperInvariant()
try {
    Assert-Vault $vault
    Require-Hash "$vault\public.der" $certHash
} catch {throw 'Local preview signer unavailable or untrusted.'}
Write-Output "BuildDirectory=$work"
# Access-only check. Never load a target as a library or process.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class PreviewAccessProbe {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    private static extern SafeFileHandle CreateFileW(string file, uint desiredAccess, uint shareMode,
        IntPtr security, uint creationDisposition, uint flags, IntPtr template);
    public static int OpenExisting(string file, uint rights) {
        using (SafeFileHandle handle=CreateFileW(file,rights,7,IntPtr.Zero,3,0,IntPtr.Zero)) {
            return handle.IsInvalid ? Marshal.GetLastWin32Error() : 0;
        }
    }
}
"@
function Test-Blocked([string]$Path){
    Safe-Leaf $Path
    $s=[IO.FileSystemAclExtensions]::GetAccessControl([IO.FileInfo]::new($Path))
    $denied=@($s.GetAccessRules($true,$false,[Security.Principal.SecurityIdentifier])|Where-Object {
        $_.IdentityReference.Value -eq 'S-1-1-0' -and $_.AccessControlType -eq 'Deny' -and
        ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ExecuteFile)
    })
    $read = [PreviewAccessProbe]::OpenExisting($Path,128)
    $exec = [PreviewAccessProbe]::OpenExisting($Path,32)
    if ($denied.Count -lt 1 -or $read -ne 0 -or $exec -ne 5) {throw 'File must be readable and non-executable'}
    return "$([IO.Path]::GetFileName($Path)) explicit DENY ExecuteFile Everyone; metadata=$read FILE_EXECUTE=$exec (5=ERROR_ACCESS_DENIED)"
}
function Set-Blocked([string]$Path){
    if ($Path -cnotin @("$work\acl-control.txt","$work\sdk\platform-tools\adb.exe")) { throw 'Target outside disposable workspace' }
    Safe-Leaf $Path
    if((Get-Item -LiteralPath $Path -Force).LinkType){throw 'Fresh independent copy required.'}
    $file=[IO.FileInfo]::new($Path)
    $s=[IO.FileSystemAclExtensions]::GetAccessControl($file)
    $sid=[Security.Principal.SecurityIdentifier]::new('S-1-1-0')
    $s.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::ExecuteFile,[Security.AccessControl.AccessControlType]::Deny))
    [IO.FileSystemAclExtensions]::SetAccessControl($file,$s)
    Test-Blocked $Path
}
$testFile="$work\acl-control.txt"
[IO.File]::WriteAllText($testFile,'Plain non-program control for a file-access-only test.')
if([PreviewAccessProbe]::OpenExisting($testFile,32) -ne 0){throw 'No initial FILE_EXECUTE on control file'}
$output=@('control.txt before: FILE_EXECUTE access check = 0')
$output+=@(Set-Blocked $testFile)
$hash=$tools['platform-tools\adb.exe']
$src=Join-Path $sdk 'platform-tools\adb.exe'
Require-Hash $src $hash
$dest="$work\sdk\platform-tools\adb.exe"
[void][IO.Directory]::CreateDirectory("$work\sdk\platform-tools")
[IO.File]::Copy($src,$dest,$false)
$output+=@(Set-Blocked $dest)
Require-Hash $dest $hash
$hash2=Get-FileHash -LiteralPath $dest -Algorithm SHA256
$output+=@("unchanged copy SHA256=$($hash2.Hash)")
$output+=@('No target started. No device operation.')
Write-Text "$work\acl-proof.txt" (($output -join [char]10)+[char]10)
function Copy-Pinned([string]$Source, [string]$Target, [string]$Expected) {
    if(-not $Target.StartsWith($work+'\',[StringComparison]::Ordinal)) { throw 'Copy target not approved.' }
    Safe-Leaf $Source
    [IO.File]::Copy($Source, $Target, $false)
    Require-Hash $Target $Expected
}

function Verify-Binaries {
    Check-Tools $isolatedSdk $engine
    Require-Hash "$editor\export_templates\4.7.2.stable\android_release.apk" $releasePin
    Require-Hash "$editor\export_templates\4.7.2.stable\android_debug.apk" '59E0073F0FA59F552684A861D8F4266B0B34B488A140D6657EAC7DD70D1A0A0D'
}
function Require-Disabled {
    Test-Blocked "$isolatedSdk\platform-tools\adb.exe"
    Safe-Leaf $preset
    Safe-Leaf $settingsFile
    $sections = @([IO.File]::ReadAllLines($preset)|Where-Object { $_ -match '^\s*\[' })
    if ($sections.Count -ne 2 -or $sections[0] -cne '[preset.0]' -or $sections[1] -cne '[preset.0.options]') {throw 'Expected one preset and no runnable section.'}
    $opts=[IO.File]::ReadAllLines($preset)
    $flags=@($opts|Where-Object { $_ -match 'runnable' })
    if($flags.Count -ne 1 -or $flags[0] -cne 'runnable=false') { throw 'Not an offline-only preset.' }
    foreach($line in @('name="Android"', 'platform="Android"', 'package/signed=false', 'gradle_build/use_gradle_build=false','package/unique_name="com.zhaoyiben.scraplanet.preview"')) {
        if($opts -cnotcontains $line){throw "Missing offline-only setting $line"}
    }
    $settings=[IO.File]::ReadAllLines($settingsFile)
    if($settings -cnotcontains ('export/android/android_sdk_path = "'+$isolatedSdk.Replace('\','/')+'"') -or
       $settings -cnotcontains 'export/android/shutdown_adb_on_exit = false' -or $settings -cnotcontains 'network/connection/network_mode = 0'){throw 'Offline profile missing'}
    if ((Test-Path -LiteralPath "$project\.godot\export_credentials.cfg") -and (Get-Item -LiteralPath "$project\.godot\export_credentials.cfg").Length -gt 0){throw 'Unexpected credentials in isolated staging copy'}
}
foreach ($dir in @($project, $editor, "$editor\export_templates\4.7.2.stable")) { Mk $dir }
foreach ($rel in $tools.Keys) {
    $target = Join-Path $isolatedSdk $rel
    if($rel -ceq 'platform-tools\adb.exe'){
        Test-Blocked $target
        Require-Hash $target $tools[$rel]
    } else {
        Mk (Split-Path -Parent $target)
        Copy-Pinned (Join-Path $sdk $rel) $target $tools[$rel]
    }
}
foreach($rel in $enginePins.Keys) {Copy-Pinned "$godotDir\$rel" "$engine\$rel" $enginePins[$rel]}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$arc=[IO.Compression.ZipFile]::OpenRead($templates)
try {
    foreach ($name in @("android_debug.apk","android_release.apk","version.txt")) {
        $entry=$arc.GetEntry("templates/$name")
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,"$editor\export_templates\4.7.2.stable\$name",$false)
    }
} finally {$arc.Dispose()}
if ([IO.File]::ReadAllText("$editor\export_templates\4.7.2.stable\version.txt").Trim() -cne "4.7.2.stable"){throw 'Unexpected template version'}
Verify-Binaries
Write-Text "$engine\_sc_" ''
$settings = @"
[gd_resource type="EditorSettings" format=3]

[resource]
network/connection/network_mode = 0
export/android/android_sdk_path = "$($isolatedSdk.Replace('\','/'))"
export/android/java_sdk_path = "$($jdk.Replace('\','/'))"
export/android/shutdown_adb_on_exit = false
"@
Write-Text $settingsFile ($settings+[char]10)
$files=foreach ($row in $source) {
    $rel=$row.Substring(66)
    $to=Join-Path $project $rel
    Mk (Split-Path -Parent $to)
    Copy-Pinned (Join-Path $root $rel) $to $row.Substring(0,64)
    $rel
}
Write-Text "$work\source.sha256" (($source -join [char]10) + [char]10)
$preset = "$project\export_presets.cfg"
$cfg = [IO.File]::ReadAllText($preset)
$overrides = @{
    'runnable'='false'
    'version/code'='9'
    'version/name'='"' + $version + '"'
    'package/unique_name'='"' + $package + '"'
    'package/name'='"' + $label + '"'
    'package/signed'='false'
    'include_filter'='"data/*.json,licenses/*.txt,assets/fonts/OFL.txt"'
    'export_path'='"../unsigned.apk"'
}
foreach ($key in $overrides.Keys) {
    $line = '(?m)^' + [regex]::Escape($key) + '=[^\r\n]*'
    if ([regex]::Matches($cfg, $line).Count -ne 1) { throw "Unexpected export setting: $key" }
    $cfg = [regex]::Replace($cfg, $line, ($key + '=' + $overrides[$key]))
}
Write-Text $preset $cfg
$inputList = foreach ($rel in $files) { "$(Hash (Join-Path $project $rel))  $rel" }
Write-Text "$work\input.sha256" (($inputList -join [char]10) + [char]10)

$presetPin=Hash $preset
$inputPin=Hash "$work\input.sha256"
function Check-Inputs {
    Require-Hash "$work\source.sha256" $sourcePin
    Require-Hash "$work\input.sha256" $inputPin
    foreach($row in $inputList){ Require-Hash (Join-Path $project $row.Substring(66)) $row.Substring(0,64) }
}
function Require-Staged {
    Verify-Binaries
    Require-Hash $preset $presetPin
    Safe-Leaf "$engine\_sc_"
    Require-Disabled
}
Check-Inputs
Require-Staged
# A private, unrelated scratch debug key keeps Godot editor initialization isolated.
# Godot never sees the preview signing password or store. The preset does not sign.
$keys=Join-Path $editor 'keystores'
$keyFile=Join-Path $keys 'debug.keystore'
Create-Private $keys
try {
    $secret=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(36))
    Run-Isolated 'cert' ($certOpts+@('-genkeypair','-keystore','debug.keystore','-alias','scratch','-keyalg','RSA',
        '-keysize','2048','-validity','1','-storetype','PKCS12','-storepass:env','LOCAL_PREVIEW_PASSWORD',
        '-dname','CN=Isolated Editor Scratch','-noprompt')) 'editor-scratch' -Private
    $secret=$null
    Assert-Private $keyFile -File
    $cli=@('--headless','--path',$project)
    Run-Isolated 'godot' ($cli+'--import') 'import'
    Require-Staged
    Check-Inputs
    Run-Isolated 'godot' ($cli+@('--export-release','Android',$unsigned)) 'export-release'
    Require-Staged
    Check-Inputs
} finally {
    $secret=$null
    if([IO.File]::Exists($keyFile)){
        if ($keyFile -cne "$work\engine\editor_data\keystores\debug.keystore") {throw 'Unexpected scratch target'}
        Assert-Private $keyFile -File
        Remove-Item -LiteralPath $keyFile -Force -ErrorAction Stop
    }
    if([IO.File]::Exists($keyFile)){throw 'Failed to remove editor scratch identity.'}
}
$keys=$vault
Safe-Leaf $unsigned
Run-Isolated 'align' @('-P','16','4',$unsigned,$aligned) 'align'
Safe-Leaf $aligned

function Inspect-Release([string]$Apk,[string]$Prefix) {
    Run-Isolated 'inspect' @('dump','badging',$Apk) ($Prefix+'manifest')
    Run-Isolated 'inspect' @('dump','xmltree',$Apk,'AndroidManifest.xml') ($Prefix+'xmltree')
    $badge=[IO.File]::ReadAllLines("$work\$($Prefix)manifest.log")
    $xml=[IO.File]::ReadAllText("$work\$($Prefix)xmltree.log")
    foreach ($token in @("package: name='$package' versionCode='9' versionName='$version'",
        "sdkVersion:'24'","targetSdkVersion:'36'","native-code: 'arm64-v8a'","application-label:'$label'")){
        if(@($badge|Where-Object {$_.StartsWith($token,[StringComparison]::Ordinal)}).Count -ne 1){
            throw "Manifest check failed: $token"
        }
    }
    $perms=@($badge|Where-Object {$_ -cmatch '^uses-permission'})
    if($perms.Count -ne 1 -or $perms[0] -cne "uses-permission: name='android.permission.VIBRATE'" -or
       [regex]::Matches($xml,'E: uses-permission').Count -ne 1 -or -not $xml.Contains('"android.permission.VIBRATE"') -or
       $badge -ccontains 'application-debuggable' -or ($badge -clike 'native-code:*') -cne "native-code: 'arm64-v8a'" -or
       -not $xml.Contains('"android.intent.action.MAIN"') -or -not $xml.Contains('"android.intent.category.LAUNCHER"') -or
       -not $xml.Contains('"com.godot.game.GodotAppLauncher"')) {throw 'Expected isolated non-debuggable preview launcher.'}
    foreach($property in @('allowBackup','debuggable','testOnly')){
        $attrs=@($xml.Split([char]10) | Where-Object { $_ -cmatch "android:$property\b" })
        if($attrs.Count -eq 0 -and $property -cne 'allowBackup'){continue}
        if($attrs.Count -ne 1 -or $attrs[0] -cnotmatch '=\(type 0x12\)0x0+$'){throw "Unsafe Android attribute: $property"}
    }
}
function Verify-Native([string]$Apk){
    $arc=[IO.Compression.ZipFile]::OpenRead($Apk)
    try{
        $libs=@($arc.Entries|Where-Object {$_.FullName -like 'lib/*' -and $_.Name})
        if(-not $libs.Count){throw 'Missing native libraries'}
        foreach($lib in $libs){
            if($lib.FullName -cnotmatch '^lib/arm64-v8a/[^/]+\.so$'){throw 'Not arm64-only'}
            $stream=$lib.Open()
            try {
                $header=[byte[]]::new(64)
                $stream.ReadExactly($header,0,64)
                $count=[BitConverter]::ToUInt16($header,56)
                if([Convert]::ToHexString($header,0,6) -cne '7F454C460201' -or
                   [BitConverter]::ToUInt16($header,18) -ne 183 -or
                   [BitConverter]::ToUInt64($header,32) -ne 64 -or [BitConverter]::ToUInt16($header,54) -ne 56){
                    throw 'Unexpected ELF64 header'
                }
                $loads=0
                for($i=0;$i -lt $count;$i++){
                    $stream.ReadExactly($header,0,56)
                    if([BitConverter]::ToUInt32($header,0) -ne 1){continue}
                    $loads++
                    $align=[BitConverter]::ToUInt64($header,48)
                    if($align -lt 16384 -or ($align -band ($align-1)) -or
                       [BitConverter]::ToUInt64($header,8)%16384 -ne [BitConverter]::ToUInt64($header,16)%16384){
                        throw 'Unaligned ELF load'
                    }
                }
                if($loads -eq 0){throw 'No loadable ELF segments'}
            } finally { $stream.Dispose() }
        }
    } finally { $arc.Dispose() }
}
Inspect-Release $aligned 'pre-'
Verify-Native $aligned
$javaOpts=@("-Duser.home=$homeDir","-Djava.io.tmpdir=$homeDir\temp",'-Duser.language=en','-jar',"$bt\lib\apksigner.jar")
Verify-Binaries
try {
    $secret=Prove-Signer $certHash
    Run-Isolated 'verifier' ($javaOpts+@('sign','--ks','signer.p12','--ks-key-alias','preview',
        '--ks-pass','env:LOCAL_PREVIEW_PASSWORD','--key-pass','env:LOCAL_PREVIEW_PASSWORD','--v1-signing-enabled','false',
        '--v2-signing-enabled','true','--v3-signing-enabled','true','--v4-signing-enabled','false',
        '--out',$draft,$aligned)) 'sign' -Private
} catch {throw 'Local preview signing failed; refusing any other key.'}
finally { $secret=$null }
Safe-Leaf $draft
Run-Isolated 'verifier' ($javaOpts+@('verify','--verbose','--print-certs',$draft)) 'signature'
$sig=[IO.File]::ReadAllText("$work\signature.log")
if($sig -notmatch 'Verified using v2 scheme.*: true' -or $sig -notmatch 'Verified using v3 scheme.*: true' -or
   $sig -notmatch '(?m)^Number of signers: 1$' -or $sig -notmatch ('Signer #1 certificate SHA-256 digest: '+$certHash)){
   throw 'Unverified signature'
}
Run-Isolated 'align' @('-c','-P','16','4',$draft) 'alignment'
Inspect-Release $draft ''
Verify-Native $draft
Run-Isolated 'resources' @('dump','badging',$draft) 'aapt2'
Check-Inputs
$null=Source-List
Require-Staged
[IO.File]::Move($draft,$result)
$checks=foreach ($path in @($result,$aligned,$unsigned,"$work\signer.der","$work\source.sha256","$work\input.sha256",
    "$work\acl-proof.txt","$work\import.log","$work\export-release.log","$work\manifest.log","$work\xmltree.log",
    "$work\aapt2.log","$work\signature.log","$work\alignment.log",$PSCommandPath)) {
    "$(Hash $path)  $([IO.Path]::GetFileName($path))"
}
Write-Text "$work\RELEASE.sha256" (($checks -join [char]10)+[char]10)
$checks
Write-Output "APK=$result"
Write-Output 'Static local preview only. No installation or hardware test.'
