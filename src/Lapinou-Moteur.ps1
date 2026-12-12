[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Config,[switch]$Once)
$ErrorActionPreference='Stop'
. "$PSScriptRoot\Lapinou-Processus.ps1"
$project=Join-Path $env:USERPROFILE 'StudioProjects\Cmr47'
$tools=Join-Path $project 'tool'
$lock=$debugProcess=$runner=$null
$nextSync=[datetime]::MinValue
$nextUsb=[datetime]::MinValue
$lastPhone=$null
$env:GIT_TERMINAL_PROMPT='0'
try {
    . "$tools\local_common.ps1"
    $c=Get-LocalConfig $Config
    if($c.RepoRoot -ne $project){throw 'Projet configure different du depot CMR47.'}
    # Shared with the older external console. An active session is never evicted.
    $lock=Open-LocalLock (Join-Path $c.StateRoot 'console.lock')
    Write-LapinouWatchLog 'Moteur 4.7 actif.'
    if($c.AutoRunner -and !$Once){
        $runner=Start-LapinouScript "$tools\local_runner.ps1" ('-Config "{0}"' -f $Config)
    }
    do {
        $c=Get-LocalConfig $Config
        if($c.RepoRoot -ne $project){throw 'Changement de depot, arret.'}
        $android=Test-LapinouAndroid
        if([datetime]::UtcNow -ge $nextSync -and (Test-LapinouDue 'sync')){
            try {
                $sync=Invoke-Cmr47MainSync $project $c.StateRoot
                Reset-LapinouDelay 'sync'
                $nextSync=[datetime]::UtcNow.AddSeconds($(if($android){15}else{120}))
            } catch {
                Set-LapinouDelay 'sync' 60
                Write-LapinouWatchLog ('Synchronisation : '+$_.Exception.Message)
            }
        }
        if($debugProcess -and $debugProcess.HasExited){
            $code=$debugProcess.ExitCode
            if(($debugProcess.ExitTime-$debugProcess.StartTime).TotalSeconds -ge 120){Reset-LapinouDelay 'debug'}
            $debugProcess.Dispose()
            $debugProcess=$null
            Set-LapinouDelay 'debug'
            Write-LapinouWatchLog ("Fin attachement Flutter (code $code), attente "+$script:retryByService.debug.Delay+' s. Voir debug-*.log.')
        }
        if($android -and $c.AutoDebug -and !$debugProcess -and [datetime]::UtcNow -ge $nextUsb -and (Test-LapinouDue 'usb')){
            $nextUsb=[datetime]::UtcNow.AddSeconds(10)
            try {
                $serial=Resolve-Cmr47Phone $c
                Reset-LapinouDelay 'usb'
                if($serial -ne $lastPhone){Reset-LapinouDelay 'debug';$lastPhone=$serial}
                if($serial -and (Test-LapinouDue 'debug') -and !(Test-Path -LiteralPath (Join-Path $c.StateRoot 'maintenance.lock'))){
                    try {
                        $probe=Open-LocalLock (Join-Path $c.StateRoot 'debug.lock')
                        $probe.Dispose()
                        $sessions=@(Get-CimInstance Win32_Process -Filter "name='dart.exe' OR name='dartaotruntime.exe'" -ErrorAction Stop |
                            Where-Object {$_.CommandLine -match '(?i)flutter_tools.*\b(attach|run)\b'})
                        if(!$sessions.Count){
                            if($serial -notmatch '^[a-zA-Z0-9._:-]+$'){throw 'Identifiant ADB invalide.'}
                            $dump=Invoke-LapinouTool $c.Adb "-s $serial shell dumpsys package fr.cmr47.cmr47" 8000
                            if(($dump -join ' ') -notmatch '\bDEBUGGABLE\b'){throw 'CMR47 Debug absente ou non debogable. Aucun attachement.'}
                            if(!$Once -and (Test-LapinouAndroid)){
                                $debugProcess=Start-LapinouScript "$tools\local_debug.ps1" ('-Config "{0}" -Attach -AutoSyncMain' -f $Config)
                                Write-LapinouWatchLog ("Demande Flutter, PID "+$debugProcess.Id)
                            }
                        }
                    } catch {
                        Set-LapinouDelay 'debug'
                        Write-LapinouWatchLog ("Flutter : "+$_.Exception.Message+" Attente "+$script:retryByService.debug.Delay+" s.")
                    }
                }
            } catch {
                Set-LapinouDelay 'usb'
                Write-LapinouWatchLog ('ADB : '+$_.Exception.Message)
            }
        }
        if(!$Once){Start-Sleep -Seconds 5}
    } while(!$Once)
} catch {
    Write-LapinouWatchLog ('Moteur : '+$_.Exception.Message)
    throw
} finally {
    if($lock){$lock.Dispose()}
    if($debugProcess){$debugProcess.Dispose()}
    if($runner){$runner.Dispose()}
}
