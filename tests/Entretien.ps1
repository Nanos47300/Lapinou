# Tests for archiving after a verified switch. No live scheduler, network or user files.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\build\Entretien.ps1"
function Assert([bool]$value,[string]$message){if(!$value){throw $message}}
function Get-ScheduledTask($TaskPath,$TaskName){return $script:mockTask}
$scratch=Join-Path $env:TEMP ('L412-Entretien-'+[guid]::NewGuid().ToString('N'))
$base=Join-Path $scratch 'Lapinou'
$versions=Join-Path $base 'Moteur\Versions'
$switches=Join-Path $base 'Moteur\Bascules'
$backups=Join-Path $base 'Sauvegardes'
$status=Join-Path $base 'bridge-test\status.json'
$currentRevision='a'*40
$oldRevision='b'*40
$thirdRevision='c'*40
$currentEngine=Join-Path $versions ('4.12.8-'+$currentRevision.Substring(0,12))
$oldEngine=Join-Path $versions ('4.12.7-'+$oldRevision.Substring(0,12))
$thirdEngine=Join-Path $versions ('4.12.6-'+$thirdRevision.Substring(0,12))
$currentSwitch=Join-Path $switches ('d'*32)
$oldSwitch=Join-Path $switches ('e'*32)
$thirdSwitch=Join-Path $switches ('f'*32)
function New-Engine($path,$revision){
    $bridge=Join-Path $path 'bridge'
    $null=New-Item -ItemType Directory -Path $bridge -Force
    $file=Join-Path $bridge 'sample.py'
    [IO.File]::WriteAllText($file,'print(1)')
    @{component='Lapinou-Moteur';commit=$revision;files=@(@{
        path='bridge/sample.py'; bytes=(Get-Item -LiteralPath $file).Length;
        sha256=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
    })}|ConvertTo-Json -Depth 5|Set-Content -LiteralPath (Join-Path $path 'manifest.json')
}
function New-Backup($name,$valid=$true){
    $folder=Join-Path $backups $name
    $null=New-Item -ItemType Directory -Force -Path $folder
    $file=Join-Path $folder 'Lapinou.ps1'
    [IO.File]::WriteAllText($file,'# verified installer backup')
    if($valid){
        @{'Lapinou.ps1'=(Get-FileHash $file -Algorithm SHA256).Hash}|
            ConvertTo-Json | Set-Content (Join-Path $folder 'verified.json')
    }else{
        @{'Lapinou.ps1'='invalid'}|ConvertTo-Json|Set-Content (Join-Path $folder 'verified.json')
    }
}
try {
    $null=New-Item -ItemType Directory -Path $versions,$switches,$backups,(Split-Path $status -Parent) -Force
    foreach($pair in @(@($currentEngine,$currentRevision),@($oldEngine,$oldRevision),@($thirdEngine,$thirdRevision))){
        New-Engine $pair[0] $pair[1]
    }
    foreach($switch in @($currentSwitch,$oldSwitch,$thirdSwitch)){
        $null=New-Item -ItemType Directory -Path $switch -Force
        [IO.File]::WriteAllText((Join-Path $switch 'demarrer412.py'),'# launcher')
        [IO.File]::WriteAllText((Join-Path $switch 'avant.xml'),'<Task><Actions><Exec /></Actions></Task>')
    }
    @{'commit'=$currentRevision;pid=3333}|ConvertTo-Json|Set-Content (Join-Path $currentSwitch 'boot.json')
    @{'commit'=$oldRevision;pid=2222}|ConvertTo-Json|Set-Content (Join-Path $oldSwitch 'boot.json')
    @{'commit'=$thirdRevision;pid=1111}|ConvertTo-Json|Set-Content (Join-Path $thirdSwitch 'boot.json')
    [IO.File]::WriteAllText((Join-Path $currentSwitch 'active'),$currentRevision)
    [IO.File]::WriteAllText((Join-Path $oldSwitch 'active'),$oldRevision)
    $oldEntry=Join-Path $oldSwitch 'demarrer412.py'
    $xml='<Task><Actions><Exec><Command>pythonw.exe</Command><Arguments>-I -B "'+$oldEntry+'"</Arguments><WorkingDirectory>'+$oldEngine+'</WorkingDirectory></Exec></Actions></Task>'
    [IO.File]::WriteAllText((Join-Path $currentSwitch 'avant.xml'),$xml)
    $entry=Join-Path $currentSwitch 'demarrer412.py'
    $script:mockTask=[PSCustomObject]@{State='Running';Actions=@(
        [PSCustomObject]@{Arguments=('-I -B "'+$entry+'"');WorkingDirectory=$currentEngine}
    )}
    $plan=@{Offline=$false;Old=@{WorkingDirectory=$oldEngine};Previous=$oldSwitch;Folder=$currentSwitch}
    foreach($name in @(
        'Valide-20261228090000000-abcd0001',
        'Valide-20261228090000001-abcd0002',
        'Valide-20261228090000002-abcd0003',
        'Valide-20261228090000003-abcd0004',
        'Valide-20261228090000004-abcd0005')){New-Backup $name}
    New-Backup 'Valide-20261228090000005-abcd0006' $false
    $null=New-Item -ItemType Directory -Path (Join-Path $backups 'Passerelle-20261225-225250')
    $userData=Join-Path $scratch 'Lapinou-Workspace\checkpoints'
    $null=New-Item -ItemType Directory -Path $userData -Force
    [IO.File]::WriteAllText((Join-Path $userData 'MISSION-1.json'),'do not touch')
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    @{pid=3333;phase='retrying';updated_at=$now}|ConvertTo-Json|Set-Content $status
    try {
        Invoke-LapinouRetention -Root $base -BridgePlan $plan -Engine $currentEngine -Revision $currentRevision -ErrorAction Stop
        throw 'Retrying bridge accepted'
    }catch{if($_.Exception.Message -notlike '*Premier cycle*'){throw}}
    Assert (Test-Path $thirdEngine) 'Premature engine removal'
    @{pid=3333;phase='waiting';updated_at=$now}|ConvertTo-Json|Set-Content $status
    [IO.File]::AppendAllText((Join-Path $oldEngine 'bridge\sample.py'),'# broken')
    try {
        Invoke-LapinouRetention -Root $base -BridgePlan $plan -Engine $currentEngine -Revision $currentRevision -ErrorAction Stop
        throw 'Invalid backup accepted'
    }catch{if($_.Exception.Message -notlike '*Moteur actuel*'){throw}}
    Assert (Test-Path $thirdSwitch) 'Premature switch removal'
    [IO.File]::WriteAllText((Join-Path $oldEngine 'bridge\sample.py'),'print(1)')
    $preview=@(Invoke-LapinouRetention -Root $base -BridgePlan $plan -Engine $currentEngine -Revision $currentRevision -Simulation)
    Assert ($preview.Count -eq 4) ('Unexpected preview count: '+$preview.Count)
    Assert (Test-Path $thirdEngine) 'Simulation modified engine'
    $result=Invoke-LapinouRetention -Root $base -BridgePlan $plan -Engine $currentEngine -Revision $currentRevision
    Assert ($result.archived_count -eq 4 -and $result.deleted_count -eq 0) 'Wrong archive result'
    Assert (@(Get-ChildItem $versions -Directory).Count -eq 2) 'Expected 2 engines'
    Assert (@(Get-ChildItem $switches -Directory).Count -eq 2) 'Expected 2 switches'
    Assert (Test-Path (Join-Path $userData 'MISSION-1.json')) 'User checkpoint lost'
    Assert (Test-Path (Join-Path $backups 'Valide-20261228090000005-abcd0006')) 'Invalid backup moved'
    Assert (Test-Path (Join-Path $backups 'Passerelle-20261225-225250')) 'Custom backup moved'
    Assert (Test-Path (Join-Path $base 'entretien.json')) 'Status unavailable'
    $archive=$result.archive
    Assert (@(Get-ChildItem (Join-Path $archive 'Versions') -Directory).Count -eq 1) 'Engine archive invalid'
    Assert (@(Get-ChildItem (Join-Path $archive 'Bascules') -Directory).Count -eq 1) 'Switch archive invalid'
    Assert (@(Get-ChildItem (Join-Path $archive 'Sauvegardes') -Directory).Count -eq 2) 'Backup archive invalid'
    $again=Invoke-LapinouRetention -Root $base -BridgePlan $plan -Engine $currentEngine -Revision $currentRevision
    Assert ($again.archived_count -eq 0) 'Idempotence failed'
    Write-Output 'PASS validated switch, rollback, backup retention, UI report, idempotence and data preservation'
} finally {
    if(Test-Path -LiteralPath $scratch){Remove-Item -LiteralPath $scratch -Recurse -Force}
}
