param([string]$Installer)
$ErrorActionPreference='Stop'
if($PSVersionTable.PSVersion.Major -ne 5){throw 'Windows PowerShell 5.1 requis.'}
$repo=Split-Path $PSScriptRoot
if(!$Installer){$Installer=& "$repo\build\Construire.ps1"}
$Installer=(Resolve-Path $Installer).Path
if([IO.Path]::GetFileName($Installer) -cne 'Lapinou-V4.12.2-Installation.ps1'){throw 'Nom incompatible avec Lapinou 4.12.2.'}
$id=[guid]::NewGuid().ToString('N')
$temp=Join-Path $repo "Lapinou Test $id"
$env:LAPINOU_TEST_ID=$id
$env:LOCALAPPDATA=$env:USERPROFILE=$temp
$root=Join-Path $temp 'Lapinou'
$null=New-Item -ItemType Directory -Path $root
$ps=Join-Path $PSHOME 'powershell.exe'
$prefix='Local\Test'+$id
function Assert($condition,[string]$msg){if(!$condition){throw $msg}}
function Run([string]$path,[string]$options='',[bool]$fail=$false){
    $info=[Diagnostics.ProcessStartInfo]::new()
    $info.FileName=$ps
    $info.Arguments='-NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "'+$path+'" '+$options
    $info.CreateNoWindow=$true
    $info.UseShellExecute=$false
    $info.RedirectStandardError=$true
    $info.RedirectStandardOutput=$true
    $p=[Diagnostics.Process]::Start($info)
    try{
        $out=$p.StandardOutput.ReadToEndAsync()
        $err=$p.StandardError.ReadToEndAsync()
        if(!$p.WaitForExit(65000)){$p.Kill();throw "Delai depasse : $path"}
        if(($p.ExitCode -ne 0) -ne $fail){if($err.Wait(300)){throw ("Sortie "+$p.ExitCode+" "+$err.Result)};throw "Code inattendu : $($p.ExitCode)"}
        if(!$fail -and $out.Wait(300)){Write-Host $out.Result.Trim()}
    }finally{$p.Dispose()}
}
function Running {
    $event=$null
    if([Threading.EventWaitHandle]::TryOpenExisting($prefix+'LapinouCloseForUpdate31',[ref]$event)){$event.Dispose();return $true}
    return $false
}
function Close-Test {
    $event=$null
    if([Threading.EventWaitHandle]::TryOpenExisting($prefix+'LapinouCloseForUpdate31',[ref]$event)){
        $null=$event.Set()
        $event.Dispose()
        for($i=0;$i -lt 100 -and (Running);$i++){Start-Sleep -Milliseconds 100}
        Assert (!(Running)) 'Interface non fermee'
        Start-Sleep -Milliseconds 300
    }
}
function Hash([string]$path){(Get-FileHash -LiteralPath $path).Hash}
function Launch {
    $pi=[Diagnostics.ProcessStartInfo]::new("$root\Lapinou.exe",'/auto')
    $pi.UseShellExecute=$false
    $pi.WorkingDirectory=$root
    $p=[Diagnostics.Process]::Start($pi)
    try{Assert ($p.WaitForExit(35000) -and $p.ExitCode -eq 0 -and (Running)) 'Lanceur en echec'}finally{$p.Dispose()}
}
$complete=$false
try {
    Write-Host "Profil isole $temp"
    Run $Installer '-CheckOnly'
    Run $Installer
    Assert (Running) 'Pas de signal de demarrage'
    Assert (@(Get-ChildItem "$root\Moteur\Versions\4.12.2-*\bridge\project_decomposed_engine.py").Count -eq 1) 'Moteur absent'
    $ui=Join-Path $root 'Lapinou-Interface.ps1'
    $original=Hash $ui
    $lnk=(New-Object -ComObject WScript.Shell).CreateShortcut("$temp\Startup\Lapinou.lnk")
    Assert ($lnk.TargetPath -eq "$root\Lapinou.exe" -and $lnk.Arguments -eq '/auto') 'Demarrage incorrect'
    $before=(Get-Item $ui).LastWriteTimeUtc
    Run $Installer
    Assert ($before -eq (Get-Item $ui).LastWriteTimeUtc) 'Reinstallation redondante'
    Close-Test
    Launch
    Launch
    Close-Test
    Write-Host 'OK demarrage via lanceur et instance unique'
    $projects=Join-Path $root 'projets.json'
    [IO.File]::WriteAllText($projects,'[{"Name":"Projet A","Path":"X:\\"},{"Name":"Projet B","Path":"X:\\"}]')
    $saved=Hash $projects
    $preference=Join-Path $root 'theme.txt'
    [IO.File]::WriteAllText($preference,'Jour')
    Run $ui '-Smoke'
    Assert ([IO.File]::ReadAllText($preference) -eq 'Jour') 'Preference de theme perdue'
    Write-Host 'OK themes, synthese, diagnostic et boutons a taille minimale'
    Assert ((Get-Content "$root\work-context.txt" -Raw) -eq 'Web') 'Bascule des modes'
    Write-Host 'OK clic Mes projets, 2 projets, Android et Web'
    Set-Content -LiteralPath $ui -Value 'function broken {'
    Run $Installer '-Repair'
    Assert ((Hash $ui) -eq $original -and (Running)) 'Reparation'
    $null=New-Item -ItemType Directory -Force -Path "$root\MisesAJour"
    foreach($i in 1..6){Set-Content "$root\MisesAJour\auto-123456789abc-Lapinou-V3.$i-Installation.ps1" 'fixture'}
    Set-Content "$root\MisesAJour\personnel.ps1" 'fixture'
    $bad=Join-Path $temp 'broken'
    $null=New-Item -ItemType Directory -Path $bad
    Copy-Item "$repo\build","$repo\src" -Destination $bad -Recurse
    [IO.File]::WriteAllText("$bad\src\Lapinou-Interface.ps1",'exit 12')
    $engineZip=Join-Path $temp 'Moteur.zip'
    $source=[IO.File]::ReadAllText($Installer)
    $embedded=[regex]::Match($source,'"Moteur.zip":"([a-zA-Z0-9+/=]+)"').Groups[1].Value
    [IO.File]::WriteAllBytes($engineZip,[Convert]::FromBase64String($embedded))
    $badInstaller=& "$bad\build\Construire.ps1" -EngineArchive $engineZip
    Run $badInstaller '' $true
    Start-Sleep -Seconds 3
    Assert ((Hash $ui) -eq $original -and (Running)) 'Retour automatique impossible'
    Assert ((Get-Content "$root\surveillance.log" -Raw) -match 'Etat precedent restaure') 'Journal de restauration absent'
    Write-Host 'OK defaut de demarrage injecte, retour et relance'
    foreach($i in 1..4){Run $Installer '-Repair'}
    Assert (@(Get-ChildItem "$root\Sauvegardes\Valide-*\verified.json").Count -eq 3) 'Rotation sauvegardes'
    Assert (@(Get-ChildItem "$root\MisesAJour\auto-*.ps1").Count -eq 3 -and (Test-Path "$root\MisesAJour\personnel.ps1")) 'Rotation installateurs'
    Assert ((Hash $projects) -eq $saved) 'Liste personnelle modifiee'
    Write-Host 'OK rotation, conservation des fichiers personnels'
    Close-Test
    . "$root\Lapinou-Processus.ps1"
    foreach($n in 30,60,120,240,480,900,900){
        Set-LapinouDelay 'test'
        Assert ($script:retryByService.test.Delay -eq $n -and !(Test-LapinouDue 'test')) 'Temporisation'
    }
    Reset-LapinouDelay 'test'
    Assert (Test-LapinouDue 'test') 'Reset temporisation'
    & "$PSScriptRoot\RunnerState.ps1"
    & "$PSScriptRoot\Simulation.ps1" $temp $root
    $complete=$true
}finally{
    Close-Test
    if($complete -and [IO.Path]::GetFullPath($temp) -eq (Join-Path $repo "Lapinou Test $id") -and (Split-Path $temp) -eq $repo){
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}
