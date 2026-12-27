# Tests the actual switch logic against a simulated Windows scheduler.
$ErrorActionPreference='Stop'
. "$PSScriptRoot\..\build\Passerelle.ps1"
function Get-ScheduledTask($TaskName,$TaskPath){$scheduler}
function Set-ScheduledTask($TaskName,$TaskPath,$Action){$scheduler.Actions=@($Action)}
function Stop-ScheduledTask($TaskName,$TaskPath){$scheduler.State='Ready'}
function Start-ScheduledTask($TaskName,$TaskPath){
    $scheduler.State='Running'
    if($scheduler.Actions[0].Arguments -eq 'old'){return}
    @{pid=200;at=1;commit='new';projects=$true;missions=$true} | ConvertTo-Json | Set-Content "$scratch\boot.json"
    @{phase=$phase;pid=200;updated_at=2} | ConvertTo-Json | Set-Content "$scratch\status.json"
}
function Start-Sleep($Milliseconds,$Seconds){}
$scratch=Join-Path $env:TEMP ('L4121-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $scratch
$homeBefore=$env:USERPROFILE
$env:USERPROFILE=$scratch
try{
    $plan=@{StateDir=$scratch;Folder=$scratch;Previous=$scratch;Revision='new'
        Boot=@{pid=100;projects=$true;missions=$true}
        Old=@{Arguments='old'};Next=@{Arguments='new'}}
    foreach($phase in 'busy','retrying','waiting'){
        $scheduler=@{State='Running';Actions=@($plan.Old)}
        $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
        @{pid=100;updated_at=$now;phase='waiting';retry_seconds=30}|ConvertTo-Json|Set-Content "$scratch\status.json"
        @{pid=100;updated_at=$now;active=($phase -eq 'busy')}|ConvertTo-Json|Set-Content "$scratch\activity.json"
        try{
            Switch-BridgeVersion $plan
            if($phase -ne 'waiting'){throw 'Unexpected activation'}
        }catch{
            if(!(($phase -eq 'busy' -and $_.Exception.Message -like 'Mission en cours*') -or
                ($phase -eq 'retrying' -and $_.Exception.Message -like '*Echec du premier cycle*'))){throw}
            if($scheduler.State -ne 'Running' -or $scheduler.Actions[0].Arguments -ne 'old' -or
               (Test-Path "$scratch\active")){throw 'Rollback failed'}
        }
    }
    if($scheduler.Actions[0].Arguments -ne 'new' -or [IO.File]::ReadAllText("$scratch\active") -ne 'new'){throw 'Activation failed'}
    Write-Output 'PASS busy, failed cycle rollback and verified start'
    $plan.Offline=$true
    $scheduler=@{State='Disabled';Actions=@($plan.Old)}
    Switch-BridgeVersion $plan
    if($scheduler.State -ne 'Disabled' -or $scheduler.Actions[0].Arguments -cne 'new' -or
       (Read-BridgeState "$scratch\staged.json").commit -cne 'new'){throw 'Offline preparation failed'}
    [IO.File]::Delete("$scratch\staged.json")
    $scheduler=@{State='Disabled';Actions=@($plan.Old)}
    function Set-ScheduledTask($TaskName,$TaskPath,$Action){
        $scheduler.Actions=@($Action)
        if($Action.Arguments -eq 'new'){throw 'Simulated failure'}
    }
    try{Switch-BridgeVersion $plan;throw 'Unexpected activation'}
    catch{if($_.Exception.Message -ne 'Simulated failure'){throw}}
    if($scheduler.State -ne 'Disabled' -or $scheduler.Actions[0].Arguments -ne 'old' -or
       (Test-Path "$scratch\staged.json")){throw 'Offline rollback failed'}
    Write-Output 'PASS disabled installation and rollback without starting the task'
}finally{
    $env:USERPROFILE=$homeBefore
    foreach($file in 'status.json','activity.json','boot.json','active','active.tmp','staged.json'){[IO.File]::Delete((Join-Path $scratch $file))}
    [IO.Directory]::Delete($scratch)
}
