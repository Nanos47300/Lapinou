[CmdletBinding()]
param([switch]$Repair,[switch]$CheckOnly)
$ErrorActionPreference='Stop'
$payload='@@BUNDLE@@'
$expected='@@SHA256@@'
$sha=[Security.Cryptography.SHA256]::Create()
try{$actual=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($payload))).Replace('-','')}finally{$sha.Dispose()}
if($expected -cne $actual){throw 'Contenu endommage.'}
$bundle=$payload|ConvertFrom-Json
$names=@($bundle.PSObject.Properties.Name | Where-Object {$_ -ne 'Lanceur.cs'})
if($names.Count -ne 13 -or @($names|Where-Object {$_ -notmatch '^Lapinou(-[a-z]+)?\.ps1$'}).Count){throw 'Manifeste incorrect.'}
if($CheckOnly){Write-Output 'Lapinou 4.10 - contenu intact';return}
$prefix='Local\'
$root=Join-Path $env:LOCALAPPDATA 'Lapinou'
$startup=[Environment]::GetFolderPath('Startup')
$desktop=[Environment]::GetFolderPath('DesktopDirectory')
if($env:LAPINOU_TEST_ID){
    if($env:LAPINOU_TEST_ID -notmatch '^[a-f0-9]{32}$' -or $env:LOCALAPPDATA -notlike "*$env:LAPINOU_TEST_ID*"){throw 'Profil de test invalide.'}
    $prefix+='Test'+$env:LAPINOU_TEST_ID
    $startup=Join-Path $env:LOCALAPPDATA 'Startup'
    $desktop=Join-Path $env:LOCALAPPDATA 'Desktop'
}
function Enter-Lock([string]$name,[int]$timeout=0){
    $m=[Threading.Mutex]::new($false,$prefix+$name)
    try{$ok=$m.WaitOne($timeout)}catch [Threading.AbandonedMutexException]{$ok=$true}
    if(!$ok){$m.Dispose();throw "Instance active : $name"}
    $m
}
function Unlock($m){if($m){$m.ReleaseMutex();$m.Dispose()}}
function Check-Path([string]$path){
    if((Test-Path -LiteralPath $path) -and ((Get-Item -LiteralPath $path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)){throw "Lien refuse : $path"}
}
function Digest([string]$path){(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash}
function Check-Code([string]$path){
    $errors=$null
    $null=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
    if($errors){throw "Syntaxe incorrecte : $path"}
}
function Replace-File([string]$from,[string]$to){
    Check-Path $to
    $temp=Join-Path ([IO.Path]::GetDirectoryName($to)) ([IO.Path]::GetRandomFileName())
    try {
        [IO.File]::Copy($from,$temp)
        if((Digest $from) -ne (Digest $temp)){throw "Copie incomplete : $to"}
        if([IO.File]::Exists($to)){[IO.File]::Replace($temp,$to,[System.Management.Automation.Language.NullString]::Value)}else{[IO.File]::Move($temp,$to)}
    } finally {if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}
function Report([string]$message){
    try{Add-Content -LiteralPath (Join-Path $root 'surveillance.log') -Encoding UTF8 -Value ("{0:s} Installation : {1}" -f (Get-Date),$message)}catch{}
}
function Stop-UI {
    $event=$null
    if([Threading.EventWaitHandle]::TryOpenExisting($prefix+'LapinouCloseForUpdate31',[ref]$event)){
        try{$null=$event.Set()}finally{$event.Dispose()}
    }
    Enter-Lock 'LapinouInterface' 30000
}
function Start-UI([bool]$verify){
    $id=$prefix+'LapinouReady'+[guid]::NewGuid().ToString('N')
    $ready=[Threading.EventWaitHandle]::new($false,'AutoReset',$id)
    try {
        $info=[Diagnostics.ProcessStartInfo]::new()
        $info.FileName=Join-Path $PSHOME 'powershell.exe'
        $info.Arguments='-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "'+$interface+'"'
        if($verify){$info.Arguments+=' -ReadyEvent '+$id}
        $info.UseShellExecute=$false
        $info.CreateNoWindow=$true
        $info.WorkingDirectory=$root
        $child=[Diagnostics.Process]::Start($info)
        try {
            if(!$verify){return}
            for($i=0;$i -lt 180 -and !$child.HasExited;$i++){
                if($ready.WaitOne(250) -and !$child.WaitForExit(700)){return}
            }
            if(!$child.HasExited){$child.Kill();$null=$child.WaitForExit(3000)}
            throw 'Interface non confirmee apres installation.'
        }finally{$child.Dispose()}
    }finally{$ready.Dispose()}
}
function Trim-Managed {
    $keep=0
    foreach($d in @(Get-ChildItem -LiteralPath $backups -Directory | Sort-Object Name -Descending)){
        if($d.Name -notmatch '^Valide-\d{17}-[a-f0-9]{8}$' -or ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
        $manifest=Join-Path $d.FullName 'verified.json'
        if(!(Test-Path -LiteralPath $manifest)){continue}
        $map=Get-Content -LiteralPath $manifest -Raw|ConvertFrom-Json
        $entries=@(Get-ChildItem -LiteralPath $d.FullName -Force)
        if($entries.Count -ne 1+$map.PSObject.Properties.Name.Count){continue}
        $valid=$true
        foreach($f in $entries){
            if($f.PSIsContainer -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $f.Name -notin ($managed+@('verified.json'))){$valid=$false;break}
            if($f.Name -ne 'verified.json' -and (Digest $f.FullName) -ne $map.($f.Name)){$valid=$false;break}
        }
        if(!$valid){continue}
        $keep++
        if($keep -gt 3){
            foreach($f in $entries){[IO.File]::Delete($f.FullName)}
            [IO.Directory]::Delete($d.FullName)
        }
    }
    $cache=Join-Path $root 'MisesAJour'
    Check-Path $cache
    if(Test-Path -LiteralPath $cache){
        $old=Get-ChildItem -LiteralPath $cache -File |
            Where-Object {$_.Name -match '^(auto-[a-f0-9]{12}|\d{8}-\d{9})-Lapinou-V\d+(\.\d+)+-Installation\.ps1$'} |
            Sort-Object LastWriteTime -Descending | Select-Object -Skip 3
        foreach($f in $old){if($f.FullName -ne $PSCommandPath){Check-Path $f.FullName;[IO.File]::Delete($f.FullName)}}
    }
}
$install=Enter-Lock 'LapinouInstallation47'
$ui=$panel=$null
$backups=Join-Path $root 'Sauvegardes'
$interface=Join-Path $root 'Lapinou-Interface.ps1'
$stage=Join-Path $root ('stage-'+[guid]::NewGuid().ToString('N'))
$backup=Join-Path $backups ('Valide-'+(Get-Date -Format yyyyMMddHHmmssfff)+'-'+[guid]::NewGuid().ToString('N').Substring(0,8))
$targets=[ordered]@{}
$managed=$names+@('Lapinou.exe','version.sha256','Demarrage.lnk','Bureau.lnk')
$changed=@()
$stopped=$false
$prior=$false
try {
    Check-Path $root
    Check-Path $backups
    $null=New-Item -ItemType Directory -Force -Path $stage,$backups,$startup,$desktop
    foreach($name in $names){
        $path=Join-Path $stage $name
        [IO.File]::WriteAllBytes($path,[Convert]::FromBase64String($bundle.$name))
        Check-Code $path
        $targets[$name]=Join-Path $root $name
    }
    $launcher=Join-Path $root 'Lapinou.exe'
    $stamp=Join-Path $root 'version.sha256'
    $targets['Lapinou.exe']=$launcher
    $targets['version.sha256']=$stamp
    $targets['Demarrage.lnk']=Join-Path $startup 'Lapinou.lnk'
    $targets['Bureau.lnk']=Join-Path $desktop 'Lapinou.lnk'
    foreach($path in $targets.Values){Check-Path $path}
    $ws=New-Object -ComObject WScript.Shell
    $linksOK=$true
    foreach($n in @('Demarrage.lnk','Bureau.lnk')){
        $link=$ws.CreateShortcut((Join-Path $stage $n))
        $link.TargetPath=$launcher
        $link.WorkingDirectory=$root
        $link.Arguments=if($n -eq 'Demarrage.lnk'){'/auto'}else{''}
        $link.Description='Lapinou 4.10'
        $link.Save()
        $old=$ws.CreateShortcut($targets[$n])
        if($old.TargetPath -ne $launcher -or $old.Arguments -ne $link.Arguments){$linksOK=$false}
    }
    $prior=Test-Path -LiteralPath $interface -PathType Leaf
    $same=$prior -and (Test-Path -LiteralPath $stamp) -and (Test-Path -LiteralPath $launcher) -and
        [IO.File]::ReadAllText($stamp) -eq ($expected+' '+(Digest $launcher))
    foreach($name in $names){
        if(!$same -or !(Test-Path -LiteralPath $targets[$name]) -or (Digest $targets[$name]) -ne (Digest (Join-Path $stage $name))){$same=$false;break}
    }
    if($same -and $linksOK -and !$Repair){Write-Output 'Version intacte, aucune reinstallation.';return}
    $cs=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($bundle.'Lanceur.cs'))
    $exe=Join-Path $stage 'Lapinou.exe'
    Add-Type -TypeDefinition $cs -OutputAssembly $exe -OutputType WindowsApplication
    [IO.File]::WriteAllText((Join-Path $stage 'version.sha256'),($expected+' '+(Digest $exe)))
    $panel=Enter-Lock 'LapinouFlutter28'
    $ui=Stop-UI
    $stopped=$true
    $null=New-Item -ItemType Directory -Path $backup
    $hashes=[ordered]@{}
    $validOld=$prior
    foreach($n in $managed){
        $to=$targets[$n]
        if([IO.File]::Exists($to)){
            $copy=Join-Path $backup $n
            Replace-File $to $copy
            $hashes[$n]=Digest $copy
            if($n -like '*.ps1'){try{Check-Code $copy}catch{$validOld=$false}}
        }elseif($n -like '*.ps1' -and $n -notin @('Lapinou-Processus.ps1','Lapinou-Moteur.ps1','Lapinou-Ollama.ps1','Lapinou-Surveillance.ps1','Lapinou-Theme.ps1')){$validOld=$false}
    }
    if($prior -and [IO.File]::ReadAllText($interface).Contains('Lapinou V4.10') -and !$same){$validOld=$false}
    foreach($n in $managed){
        Replace-File (Join-Path $stage $n) $targets[$n]
        $changed+=$n
    }
    Unlock $ui
    $ui=$null
    Start-UI $true
    $stopped=$false
    Report 'V4.10 prete.'
    try {
        if($validOld){
            [IO.File]::WriteAllText((Join-Path $backup 'verified.json'),($hashes|ConvertTo-Json))
        }elseif(!$hashes.Count){[IO.Directory]::Delete($backup)}
        else{Rename-Item -LiteralPath $backup -NewName ('Recuperation-'+[IO.Path]::GetFileName($backup))}
        Trim-Managed
    }catch{Report ('Maintenance : '+$_.Exception.Message)}
    Write-Output 'Lapinou V4.10 installe et redemarre.'
} catch {
    $reason=$_.Exception.Message
    Report $reason
    if($stopped){
        if(!$ui){$ui=Stop-UI}
        foreach($n in $changed){
            $oldFile=Join-Path $backup $n
            if([IO.File]::Exists($oldFile)){Replace-File $oldFile $targets[$n]}else{[IO.File]::Delete($targets[$n])}
        }
        Unlock $ui
        $ui=$null
        if($prior){Start-UI $false}
        Report 'Etat precedent restaure.'
    }
    throw $reason
} finally {
    Unlock $ui
    Unlock $panel
    Unlock $install
    if([IO.Directory]::Exists($stage)){
        foreach($n in $managed){[IO.File]::Delete((Join-Path $stage $n))}
        try{[IO.Directory]::Delete($stage)}catch{}
    }
}
