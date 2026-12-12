param($temp,$root)
$probe=Join-Path $temp 'probe.ps1'
@'
Add-Type -Name View -Namespace Native -MemberDefinition '[System.Runtime.InteropServices.DllImport("kernel32.dll")] public static extern System.IntPtr GetConsoleWindow(); [System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr h);'
$h=[Native.View]::GetConsoleWindow()
if($h -ne [IntPtr]::Zero -and [Native.View]::IsWindowVisible($h)){exit 2}
Write-Output 'invisible'
'@ | Set-Content -LiteralPath $probe
$answer=Invoke-LapinouTool $ps ('-NoProfile -ExecutionPolicy Bypass -File "'+$probe+'"') 10000
Assert ($answer -eq 'invisible') 'Console visible'
Write-Host 'OK delais progressifs et controle Win32 console enfant'
$tool="$temp\StudioProjects\Cmr47\tool"
$null=New-Item -ItemType Directory -Path $tool -Force
@'
function Get-LocalConfig { [pscustomobject]@{RepoRoot="$env:USERPROFILE\StudioProjects\Cmr47";StateRoot=$env:LOCALAPPDATA;AutoDebug=$true;AutoRunner=$false} }
function Open-LocalLock($path){[IO.File]::Open($path,'OpenOrCreate','ReadWrite','None')}
function Invoke-Cmr47MainSync {Set-Content "$env:LOCALAPPDATA\sync" 'ok'}
function Get-CimInstance {return}
function Invoke-LapinouTool {return 'PACKAGE_NOT_DEBUGGABLE'}
function Resolve-Cmr47Phone {Set-Content "$env:LOCALAPPDATA\usb" 'ok';return 'phone123'}
'@ | Set-Content -LiteralPath "$tool\local_common.ps1"
Run "$root\Lapinou-Moteur.ps1" '-Config fictif -Once'
Assert ((Test-Path "$temp\sync") -and !(Test-Path "$temp\usb")) 'USB en mode Web'
Set-Content "$root\work-context.txt" 'Android'
Run "$root\Lapinou-Moteur.ps1" '-Config fictif -Once'
Assert (Test-Path "$temp\usb") 'Pas de recherche en mode Android'
Assert ((Get-Content "$root\surveillance.log" -Raw) -match 'Debug absente ou non debogable') 'Precontrole application absent'
Write-Host 'OK moteur avec adaptateurs Git et ADB simules'
