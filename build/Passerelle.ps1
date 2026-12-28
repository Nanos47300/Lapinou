# Embedded by Construire.ps1. Only migrate the managed 4.12 launcher.
# A new installation never creates a scheduled task or enables permissions.
function Read-BridgeState($file){
    if([IO.File]::Exists($file)){[IO.File]::ReadAllText($file) | ConvertFrom-Json}
}
function Get-BridgePlan($base,$engine,$revision){
    $dir=Join-Path $base 'Moteur\Bascules'
    if($env:LAPINOU_TEST_ID -or !(Test-Path -LiteralPath $dir)){return}
    Check-Path $dir
    $task=Get-ScheduledTask -TaskPath '\' -TaskName 'Lapinou-Passerelle'
    $old=$task.Actions[0]
    if($task.Actions.Count -ne 1 -or [IO.Path]::GetFileName($old.Execute) -ne 'pythonw.exe' -or
       $old.Arguments -notmatch ('^-I -B "'+[regex]::Escape($dir)+'\\([a-f0-9]{32})\\demarrer412\.py"$')){
        throw 'Passerelle personnalisee. Aucune bascule.'
    }
    $previous=Join-Path $dir $Matches[1]
    Check-Path $previous
    $boot=Read-BridgeState "$previous\boot.json"
    $staged=Read-BridgeState "$previous\staged.json"
    if($staged -and $staged.commit -ceq $revision -and $task.State -eq 'Disabled'){return}
    if(!$boot -or (![IO.File]::Exists("$previous\active") -and !$staged)){
        throw 'Activation precedente incomplete.'
    }
    if([IO.File]::Exists("$previous\active")){
        if([IO.File]::ReadAllText("$previous\active").Trim() -cne $boot.commit){throw 'Activation precedente incomplete.'}
    }elseif($staged.commit -cne $boot.commit -or $task.State -ne 'Running'){
        throw 'Demarrage de la passerelle non confirme.'
    }
    if($boot.commit -ceq $revision){return}
    $source=Join-Path $previous 'demarrer412.py'
    Check-Path $source
    switch -CaseSensitive ($boot.commit){
        'b8bf36c537d3c98a46db99d974aaa843a40b8d82' {
            $oldLeaf='4.12-b8bf36c537d3'
            $expectedBoot='9C0E84622EE532761D7125F6CF901163A64E54EBC4E16D391662C8D820F9DFF1'
        }
        'dc106bdf79552512f0861624155230bb4bb3b60b' {
            $oldLeaf='4.12.1-dc106bdf7955'
            $expectedBoot='66EB08CAFCC6E0E36626C48E59C63C196F184CFBF8FE2ABEB6532E94766D2A60'
        }
        '9a450c1d225083f081bac7dca3404e62ee4d24a3' {
            $oldLeaf='4.12.2-9a450c1d2250'
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        '584d1e065935b1ef9b812ebdf827d16b24e76e6b' {
            $oldLeaf='4.12.3-584d1e065935'
            # The 4.12.3 installer changed only these two literals in the
            # verified 4.12.2 launcher. Authenticate the exact reverse transform.
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        '4e1aa6c2b0f0f91805aa0c22c967bfe0afa2ffcf' {
            $oldLeaf='4.12.4-4e1aa6c2b0f0'
            # The managed launcher still differs from 4.12.2 only by these literals.
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        'd81046f3d2174f3fda342b0032149851131bb21a' {
            $oldLeaf='4.12.5-d81046f3d217'
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        '88d60dfa358df7072c95539dcd31fc17d2717163' {
            $oldLeaf='4.12.6-88d60dfa358d'
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        '3238365130db01d623caf9e64b7cd2e0f0e5e894' {
            $oldLeaf='4.12.7-3238365130db'
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        'bebbf726cf47c06611b91a4ab352490c894fba9f' {
            $oldLeaf='4.12.8-bebbf726cf47'
            # The 4.12.8 managed launcher uses the verified 4.12.2 template
            # with only the commit and the engine directory substituted.
            $expectedBoot='8BC14EF94284BE5C545B98DED5B7FDBD6DBBB10B65ED9D0A039D2CE07B559B9F'
        }
        default {throw 'Version precedente de la passerelle non reconnue.'}
    }
    $offline=$task.State -eq 'Disabled'
    if($offline){
        if($boot.pid -gt 0 -and (Get-Process -Id $boot.pid -ErrorAction SilentlyContinue).Path -eq $old.Execute){
            throw 'Passerelle encore active. Arret non confirme.'
        }
    }elseif($task.State -ne 'Running' -or (Get-Process -Id $boot.pid).Path -ne $old.Execute){
        throw 'Passerelle inactive. La relancer avant la mise a jour.'
    }
    if(Get-ChildItem -LiteralPath $previous -Filter 'reprendre-*'){throw 'Consigne de reprise manuelle presente.'}
    $folder=Join-Path $dir ([guid]::NewGuid().ToString('N'))
    $null=New-Item -ItemType Directory -Path $folder
    $entry=Join-Path $folder 'demarrer412.py'
    # Preserve the local hold rules. Neither mission IDs nor credentials enter the release.
    $bytes=[IO.File]::ReadAllBytes($source)
    $verifyBytes=$bytes
    if($boot.commit -cin '584d1e065935b1ef9b812ebdf827d16b24e76e6b','4e1aa6c2b0f0f91805aa0c22c967bfe0afa2ffcf','d81046f3d2174f3fda342b0032149851131bb21a','88d60dfa358df7072c95539dcd31fc17d2717163','3238365130db01d623caf9e64b7cd2e0f0e5e894','bebbf726cf47c06611b91a4ab352490c894fba9f'){
        $current=[Text.Encoding]::ASCII.GetString($bytes)
        if(!$current.Contains($boot.commit) -or !$current.Contains($oldLeaf)){throw 'Lanceur incomplet.'}
        $original=$current.Replace($boot.commit,'9a450c1d225083f081bac7dca3404e62ee4d24a3').Replace($oldLeaf,'4.12.2-9a450c1d2250')
        $verifyBytes=[Text.Encoding]::ASCII.GetBytes($original)
        if([Text.Encoding]::ASCII.GetString($verifyBytes).Replace('9a450c1d225083f081bac7dca3404e62ee4d24a3',$boot.commit).Replace('4.12.2-9a450c1d2250',$oldLeaf) -cne $current -or [Convert]::ToBase64String($bytes) -cne [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($current))){
            throw 'Lanceur modifie.'
        }
    }
    $sha=[Security.Cryptography.SHA256]::Create()
    try{$digest=[BitConverter]::ToString($sha.ComputeHash($verifyBytes)).Replace('-','')}finally{$sha.Dispose()}
    if($digest -cne $expectedBoot){throw 'Lanceur modifie.'}
    $text=[Text.Encoding]::ASCII.GetString($bytes).Replace($boot.commit,$revision).Replace($oldLeaf,(Split-Path $engine -Leaf))
    [IO.File]::WriteAllText($entry,$text,[Text.Encoding]::ASCII)
    $python=Join-Path (Split-Path $old.Execute) 'python.exe'
    & $python -I -B $entry --check
    if($LASTEXITCODE){throw 'Echec du controle des modules de la passerelle.'}
    $next=New-ScheduledTaskAction -Execute $old.Execute -Argument ('-I -B "'+$entry+'"') -WorkingDirectory $engine
    $backup=Join-Path $folder 'avant.xml'
    Export-ScheduledTask -TaskPath '\' -TaskName 'Lapinou-Passerelle' | Set-Content -LiteralPath $backup -Encoding Unicode
    if(!([xml][IO.File]::ReadAllText($backup)).Task.Actions.Exec.Command){throw 'Sauvegarde de la passerelle invalide.'}
    return @{Offline=$offline;Old=$old;Next=$next;Folder=$folder;Boot=$boot;Revision=$revision;StateDir="$base\bridge-test";Previous=$previous}
}

function Stop-BridgeForUpdate {
    Stop-ScheduledTask -TaskPath '\' -TaskName 'Lapinou-Passerelle'
    for($i=0;$i -lt 40;$i++){
        Start-Sleep -Milliseconds 500
        if((Get-ScheduledTask -TaskPath '\' -TaskName 'Lapinou-Passerelle').State -eq 'Ready'){return}
    }
    throw 'Arret de la passerelle non confirme.'
}

function Stage-DisabledBridge($plan){
    $taskName='Lapinou-Passerelle'
    $task=Get-ScheduledTask -TaskPath '\' -TaskName $taskName
    if($task.State -ne 'Disabled' -or $task.Actions.Count -ne 1 -or
       $task.Actions[0].Arguments -cne $plan.Old.Arguments -or
       $task.Actions[0].Execute -cne $plan.Old.Execute -or
       $task.Actions[0].WorkingDirectory -cne $plan.Old.WorkingDirectory){
        throw 'Passerelle modifiee pendant la preparation.'
    }
    if(Get-ChildItem -LiteralPath $plan.Previous -Filter 'reprendre-*'){throw 'Consigne de reprise modifiee.'}
    $staged=Join-Path $plan.Folder 'staged.json'
    $changed=$false
    try{
        $changed=$true
        $null=Set-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $plan.Next
        $after=Get-ScheduledTask -TaskPath '\' -TaskName $taskName
        if($after.State -ne 'Disabled' -or $after.Actions.Count -ne 1 -or
           $after.Actions[0].Arguments -cne $plan.Next.Arguments -or
           $after.Actions[0].Execute -cne $plan.Next.Execute -or
           $after.Actions[0].WorkingDirectory -cne $plan.Next.WorkingDirectory){
            throw 'Bascule hors ligne non confirmee.'
        }
        [IO.File]::WriteAllText($staged,(@{commit=$plan.Revision}|ConvertTo-Json -Compress))
    }catch{
        $reason=$_.Exception.Message
        if($changed){
            if((Get-ScheduledTask -TaskPath '\' -TaskName $taskName).State -ne 'Disabled'){
                $null=Disable-ScheduledTask -TaskPath '\' -TaskName $taskName
            }
            $null=Set-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $plan.Old
            $restored=Get-ScheduledTask -TaskPath '\' -TaskName $taskName
            if($restored.State -ne 'Disabled' -or $restored.Actions[0].Arguments -cne $plan.Old.Arguments){
                throw 'Restauration de la passerelle non confirmee.'
            }
        }
        [IO.File]::Delete($staged)
        throw $reason
    }
}

function Switch-BridgeVersion($plan){
    if($plan.Offline){Stage-DisabledBridge $plan;return}
    $taskName='Lapinou-Passerelle'
    $deadline=(Get-Date).AddSeconds(90)
    $pending=Join-Path $env:USERPROFILE 'Lapinou-Workspace\pending_reports'
    do{
        $s=Read-BridgeState "$($plan.StateDir)\status.json"
        $a=Read-BridgeState "$($plan.StateDir)\activity.json"
        $age=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$s.updated_at
        if($a.active -and $a.pid -eq $s.pid -and $a.updated_at -ge $s.updated_at){throw 'Mission en cours. Reessayer apres la mission.'}
        $idle=$s.pid -eq $plan.Boot.pid -and $s.phase -eq 'waiting' -and !$s.error -and
              $s.retry_seconds -ge 25 -and $age -ge -1 -and $age -lt 9
        if(!$idle){Start-Sleep -Milliseconds 500}
    }until($idle -or (Get-Date) -ge $deadline)
    if(!$idle){throw 'Passerelle occupee ou sans nouvelles.'}
    if((Test-Path -LiteralPath $pending) -and (Get-ChildItem -LiteralPath $pending -Filter '*.json')){throw 'Rapports en attente.'}
    if(Get-ChildItem -LiteralPath $plan.Previous -Filter 'reprendre-*'){throw 'Consigne de reprise modifiee.'}
    $task=Get-ScheduledTask -TaskPath '\' -TaskName $taskName
    if($task.State -ne 'Running' -or $task.Actions.Count -ne 1 -or $task.Actions[0].Arguments -ne $plan.Old.Arguments -or
       $task.Actions[0].Execute -ne $plan.Old.Execute -or $task.Actions[0].WorkingDirectory -ne $plan.Old.WorkingDirectory){
        throw 'Passerelle modifiee pendant la preparation.'
    }
    $changed=$false
    try {
        Stop-BridgeForUpdate
        $changed=$true
        $null=Set-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $plan.Next
        Start-ScheduledTask -TaskPath '\' -TaskName $taskName
        $limit=(Get-Date).AddSeconds(150)
        do {
            Start-Sleep -Seconds 1
            $task=Get-ScheduledTask -TaskPath '\' -TaskName $taskName
            if($task.State -eq 'Ready'){throw 'Passerelle arretee au demarrage.'}
            $boot=Read-BridgeState "$($plan.Folder)\boot.json"
            $s=Read-BridgeState "$($plan.StateDir)\status.json"
            if($boot -and $boot.pid -eq $s.pid -and $s.updated_at -ge $boot.at){
                if($boot.commit -cne $plan.Revision -or $boot.projects -ne $plan.Boot.projects -or $boot.missions -ne $plan.Boot.missions){
                    throw 'Configuration de passerelle inattendue.'
                }
                if($s.phase -eq 'retrying'){throw 'Echec du premier cycle de la passerelle.'}
                if($s.phase -eq 'waiting' -and !$s.error -and $task.State -eq 'Running'){
                    [IO.File]::WriteAllText("$($plan.Folder)\active.tmp",$plan.Revision)
                    [IO.File]::Move("$($plan.Folder)\active.tmp","$($plan.Folder)\active")
                    return
                }
            }
        }while((Get-Date) -lt $limit)
        throw 'Premier cycle de passerelle non confirme.'
    }catch{
        $reason=$_.Exception.Message
        if($changed){
            if((Get-ScheduledTask -TaskPath '\' -TaskName $taskName).State -ne 'Ready'){Stop-BridgeForUpdate}
            $null=Set-ScheduledTask -TaskPath '\' -TaskName $taskName -Action $plan.Old
        }
        if((Get-ScheduledTask -TaskPath '\' -TaskName $taskName).State -eq 'Ready'){
            Start-ScheduledTask -TaskPath '\' -TaskName $taskName
        }
        throw "Bascule interrompue. Retour a l'ancienne passerelle demande. $reason"
    }
}
