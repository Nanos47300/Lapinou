$script:monitorFile = Join-Path $env:LOCALAPPDATA 'Lapinou\surveillance-projets.json'
$script:monitorLog = Join-Path $env:LOCALAPPDATA 'Lapinou\surveillance-projets.log'
$script:monitored = @()
$script:monitorStates = @{}
$script:dashboard = $null
$script:monitorTimer = $null
function Save-MonitorProjects {
    $tmp = $script:monitorFile+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    try {
        $json=ConvertTo-Json -InputObject @($script:monitored) -Depth 4
        [IO.File]::WriteAllText($tmp,$json,[Text.UTF8Encoding]::new($false))
        if(Test-Path -LiteralPath $script:monitorFile){[IO.File]::Replace($tmp,$script:monitorFile,($script:monitorFile+'.bak'))}
        else{[IO.File]::Move($tmp,$script:monitorFile)}
    } finally {if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp -Force}}
}
function Get-MonitorType([string]$path){
    if(Test-Path -LiteralPath (Join-Path $path 'pubspec.yaml')){return 'Flutter'}
    if(Test-Path -LiteralPath (Join-Path $path 'package.json')){return 'Node / Web'}
    if(Test-Path -LiteralPath (Join-Path $path 'index.html')){return 'Web statique'}
    if(Test-Path -LiteralPath (Join-Path $path 'firebase.json')){return 'Firebase'}
    if(Test-Path -LiteralPath (Join-Path $path '.git')){return 'Git'}
    return 'Dossier'
}
function Add-MonitorProject([string]$path){
    $path=[IO.Path]::GetFullPath($path)
    if(@($script:monitored | Where-Object {$_.Path -eq $path}).Count){return}
    if($script:monitored.Count -ge 30){throw 'Limite de 30 projets surveilles.'}
    $script:monitored+= [pscustomobject]@{Name=(Split-Path $path -Leaf);Path=$path;Port=0}
}
function Import-MonitorProjects {
    if(Test-Path -LiteralPath $script:monitorFile){
        $loaded=Get-Content -LiteralPath $script:monitorFile -Raw | ConvertFrom-Json
        $script:monitored=@(foreach($p in @($loaded)){if($p -and $p.Path -and $p.Name){[pscustomobject]@{Name=[string]$p.Name;Path=[string]$p.Path;Port=[int]$p.Port}}})
    } elseif(Test-Path -LiteralPath $project -PathType Container){
        Add-MonitorProject $project
        Save-MonitorProjects
    }
}
function Write-MonitorLog([string]$message){
    try{
        if((Test-Path -LiteralPath $script:monitorLog) -and (Get-Item -LiteralPath $script:monitorLog).Length -gt 524288){Move-Item -LiteralPath $script:monitorLog -Destination ($script:monitorLog+'.old') -Force}
        Add-Content -LiteralPath $script:monitorLog -Encoding UTF8 -Value ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$message)
    }catch{}
}
function Get-MonitorBranch([string]$path){
    $git=Join-Path $path '.git'
    if(!(Test-Path -LiteralPath $git -PathType Container)){return '-'}
    $head=Join-Path $git 'HEAD'
    try{
        $ref=(Get-Content -LiteralPath $head -TotalCount 1).Trim()
        if($ref -match '^ref: refs/heads/(.+)$'){return $Matches[1]}
        if($ref -match '^[a-f0-9]{7,}$'){return 'HEAD detache'}
    }catch{}
    return '?'
}
function Refresh-MonitorProjects {
    if(!$script:dashboard -or $script:dashboard.IsDisposed){return}
    $selected=$null
    if($script:monitorList.SelectedItems.Count){$selected=[string]$script:monitorList.SelectedItems[0].Tag}
    # Une seule lecture des ports en ecoute. Aucun appel reseau ni demarrage automatique.
    $ports=$null
    try{$ports=@([Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveTcpListeners() | ForEach-Object {$_.Port})}catch{}
    $script:monitorList.BeginUpdate()
    try{
        $script:monitorList.Items.Clear()
        foreach($p in $script:monitored){
            $exists=Test-Path -LiteralPath $p.Path -PathType Container
            $type=if($exists){Get-MonitorType $p.Path}else{'-'}
            $branch=if($exists){Get-MonitorBranch $p.Path}else{'-'}
            $state=if(!$exists){'Dossier absent'}elseif($p.Port -eq 0){'Dossier OK'}elseif($null -eq $ports){'Port inconnu'}elseif($ports -contains $p.Port){'Port en ecoute'}else{'Port ferme'}
            $item=[Windows.Forms.ListViewItem]::new([string]$p.Name)
            $null=$item.SubItems.Add($type);$null=$item.SubItems.Add($branch)
            $null=$item.SubItems.Add($(if($p.Port){[string]$p.Port}else{'-'}))
            $null=$item.SubItems.Add($state);$null=$item.SubItems.Add([string]$p.Path)
            $item.Tag=[string]$p.Path
            $item.ForeColor=if($state -in @('Dossier OK','Port en ecoute')){[Drawing.Color]::DarkGreen}elseif($state -eq 'Port inconnu'){[Drawing.Color]::DarkOrange}else{[Drawing.Color]::Firebrick}
            $null=$script:monitorList.Items.Add($item)
            if($selected -eq $p.Path){$item.Selected=$true}
            if(!$script:monitorStates.ContainsKey($p.Path) -or $script:monitorStates[$p.Path] -ne $state){
                Write-MonitorLog ('{0} : {1} (port {2})' -f $p.Name,$state,$p.Port)
                $script:monitorStates[$p.Path]=$state
            }
        }
        $script:monitorInfo.Text=('Projets : {0} | Controle : {1} | Un port ouvert ne prouve pas que le bon serveur fonctionne.' -f $script:monitored.Count,(Get-Date -Format HH:mm:ss))
    }finally{$script:monitorList.EndUpdate()}
}
function Get-SelectedMonitor {
    if(!$script:monitorList.SelectedItems.Count){throw 'Selectionner un projet.'}
    $path=[string]$script:monitorList.SelectedItems[0].Tag
    return ($script:monitored | Where-Object {$_.Path -eq $path} | Select-Object -First 1)
}
function Monitor-Button([string]$text,[int]$x,[int]$w){
    $b=New-Object Windows.Forms.Button;$b.Text=$text;$b.SetBounds($x,370,$w,38)
    $b.BackColor=[Drawing.Color]::FromArgb(20,95,170);$b.ForeColor=[Drawing.Color]::White;$b.UseVisualStyleBackColor=$false;$b.FlatStyle='Flat'
    $script:dashboard.Controls.Add($b);return $b
}
function Show-MonitorError($err){[void][Windows.Forms.MessageBox]::Show([string]$err,'Lapinou')}
$script:crew=[ordered]@{
    Lapinou='Coordination'; Qwen='Programmation'; Louis='Audit'
    Benoit='Correction'; Bubblewrap='Tests isoles'; Livreur='Livraison'
}
$script:stepNames=@{
    project_preflight='Verification du projet'; planning='Planification'; workspace='Preparation du dossier'
    task_execution='Preparation'; programming='Programmation'; audit='Audit du code'
    testing='Tests isoles'; repair='Correction'; task_delivery='Commit local'
    task_completed='Tache validee'; task_no_changes='Aucun changement'; task_rejected='Tache refusee'
    integration='Integration locale'; plan_finished='Bilan des taches'; global_audit='Audit global'
    global_testing='Tests globaux'; delivery='Livraison classique'; consolidated_delivery='Livraison groupee'
    validated_local='Validation locale reussie'; validation_failed='Validation en echec'
    partial='Mission partielle'; rejected='Refus'; no_changes='Aucun changement'; completed='Termine'
    project_blocked='Mission bloquee'; blocked='Blocage'; failed='Echec'; retry_wait='Reprise programmee'
    manual_pause='Mission en pause'; recovery_required='Intervention requise'; report_sending='Envoi du rapport'; report_sent='Rapport envoye'
    report_pending='Rapport en attente'; generating='Generation'; executing='Execution'
    louis_audit='Audit'; counter_audit='Contre-audit'; benoit_correction='Correction'
    execution_returned='Fin du traitement'; technical_failure='Incident technique'; proposal_ready='Proposition locale'
}
function Read-AgentFile($name){
    $path=Join-Path $env:LOCALAPPDATA ("Lapinou\bridge-test\"+$name+'.json')
    try{
        $stream=[IO.File]::Open($path,'Open','Read',[IO.FileShare]'ReadWrite,Delete')
        try{
            if($stream.Length -gt 1048576){return}
            $reader=[IO.StreamReader]::new($stream)
            try{$reader.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop}finally{$reader.Dispose()}
        }finally{$stream.Dispose()}
    }catch{return}
}
function Format-AgentTime($stamp){
    [DateTimeOffset]::FromUnixTimeMilliseconds([long]([double]$stamp*1000)).LocalDateTime.ToString('dd/MM HH:mm:ss')
}
function Format-AgentDuration($seconds){
    $span=[TimeSpan]::FromSeconds([Math]::Max(0.0,[double]$seconds))
    if($span.TotalSeconds -lt 1){return '< 1 s'}
    '{0:00}:{1:00}:{2:00}' -f [Math]::Floor($span.TotalHours),$span.Minutes,$span.Seconds
}
function Get-AgentStep($a){
    $text=$script:stepNames[[string]$a.phase]
    if(!$text){$text=([string]$a.phase).Replace('_',' ')}
    if($a.phase -eq 'planning' -and $a.attempt -in 1,2,3){$text+=' / essai '+$a.attempt+'/3'}
    if($a.phase -eq 'planning' -and $a.attempt -eq 4){$text+=' / secours unique apres 3 essais'}
    $reason=switch([string]$a.planning_issue){
        'timeout' {'delai Ollama depasse'}
        'truncated' {'plan tronque'}
        'model' {'reponse du modele incomplete'}
        'connection' {'Ollama indisponible'}
        'format' {'format du plan incorrect'}
        'size' {'plan trop long ou vide'}
        'size_tasks' {'nombre de taches hors limites'}
        'size_instruction' {'instruction trop longue'}
        'size_reason' {'justification trop longue'}
        'setup' {'operation Git superflue'}
        'chain' {'dependances non justifiees'}
        'dependency' {'dependance invalide'}
        'interrupted' {'planification interrompue'}
        'budget' {'limite de planification atteinte'}
    }
    if($reason){$text+=' / '+$reason}
    if($a.task){$text+='  '+[char]0xB7+'  T'+[char]0xE2+'che '+$a.task+' (essai '+$a.attempt+')'}
    if($a.total -gt 0){$text+='  '+[char]0xB7+'  '+$a.completed+'/'+$a.total}
    $text
}
function Get-AgentView($b,$a,[bool]$alive,[double]$now){
    $view=@{Live=$false;Name='';Detail='';Elapsed='';Event=$null;Percent=-1;Headline='Passerelle non confirmee'}
    if(!$alive -or !$b){return $view}
    $view.Headline=switch($b.phase){
        'waiting' {'En attente de mission'}
        'polling' {'Recherche de missions'}
        'private_exchange' {'Verification des missions privees'}
        'generating' {'Generation en cours'}
        'report_delivery' {'Verification des rapports'}
        'retrying' {'Passerelle en attente de reprise'}
        'stopped' {'Passerelle arretee'}
        default {'Etat inconnu'}
    }
    if($a -and $a.pid -eq $b.pid -and $a.mission_id -match '^(MISSION|TEST)-[0-9]{1,32}$' -and
       $script:crew.Contains([string]$a.agent) -and $a.updated_at -le $now+2){
        $view.Live=$a.active -eq $true -and $b.phase -in @('private_exchange','report_delivery','generating') -and $a.updated_at -ge $b.updated_at
        if($view.Live -or (!$a.active -and $b.phase -eq 'waiting')){
            $view.Event=$a
            $view.Name=$a.agent
            $view.Detail=Get-AgentStep $a
            if($view.Live){
                $view.Elapsed=Format-AgentDuration ($now-$a.updated_at)
                $view.Headline=@($a.agent,$view.Detail,$view.Elapsed,$a.mission_id) -join ('  '+[char]0xB7+'  ')
            }else{
                $view.Headline='Dernier suivi  '+(Format-AgentTime $a.updated_at)+'  /  '+$a.agent+'  /  '+$view.Detail+'  /  '+$a.mission_id
            }
            if($a.total -gt 0 -and $a.completed -ge 0 -and $a.completed -le $a.total){
                $view.Percent=[int][Math]::Floor(100.0*$a.completed/$a.total)
            }
        }
    }
    if(!$view.Live -and $now-$b.updated_at -gt [Math]::Max(120.0,30.0+[double]$b.retry_seconds)){
        $view.Headline='Passerelle sans nouvelles depuis '+(Format-AgentDuration ($now-$b.updated_at))
        $view.Event=$null;$view.Name='';$view.Percent=-1
    }
    return $view
}
function Update-AgentHistory($view){
    $list=$script:historyList
    if(!$list -or $list.IsDisposed){return}
    $path=Join-Path $env:LOCALAPPDATA 'Lapinou\bridge-test\agent-history.json'
    $key=([IO.File]::GetLastWriteTimeUtc($path).Ticks.ToString())+'|'+$view.Live
    if($script:historyKey -eq $key){return}
    $snapshot=Read-AgentFile 'agent-history'
    if(!$snapshot){$script:historyNote.Text='Aucune trace disponible. Les prochaines activites apparaitront ici.';return}
    $events=@($snapshot.events)
    [array]::Reverse($events)
    $list.BeginUpdate()
    try{
        $list.Items.Clear()
        foreach($e in $events){
            $end='-';$elapsed='-'
            if($e.active){
                if($null -ne $e.ended_at){
                    $end=Format-AgentTime $e.ended_at
                    $elapsed=Format-AgentDuration ($e.ended_at-$e.updated_at)
                }elseif($view.Live -and $e.pid -eq $view.Event.pid -and $e.updated_at -eq $view.Event.updated_at){
                    $end='En cours'
                }else{$end='Fin inconnue'}
            }
            $row=[Windows.Forms.ListViewItem]::new((Format-AgentTime $e.updated_at))
            foreach($value in @($end,$elapsed,$e.agent,$e.mission_id,(Get-AgentStep $e))){
                $null=$row.SubItems.Add([string]$value)
            }
            $row.ToolTipText=$e.mission_id+' | '+$e.agent+' | '+(Get-AgentStep $e)
            $null=$list.Items.Add($row)
        }
        $script:historyNote.Text="Heure locale  /  $($events.Count) evenements sur 300 conserves  /  Les plus recents en premier"
        $script:historyKey=$key
    }finally{$list.EndUpdate()}
}
function Open-AgentHistory {
    if($script:historyWindow -and !$script:historyWindow.IsDisposed){
        $script:historyWindow.WindowState='Normal';$script:historyWindow.Activate();return
    }
    $win=$script:historyWindow=[Windows.Forms.Form]::new()
    $win.Text="Lapinou V$script:LapinouDisplayVersion - Historique des agents"
    $win.StartPosition='CenterParent'
    $win.ClientSize=[Drawing.Size]::new(990,480)
    $win.MinimumSize=[Drawing.Size]::new(650,300)
    $script:historyNote=New-DeskLabel $win '' 14 'Segoe UI Semibold'
    $script:historyNote.SetBounds(14,8,960,30)
    $script:historyNote.Anchor='Left,Right,Top'
    $list=$script:historyList=[Windows.Forms.ListView]::new()
    $list.SetBounds(14,46,962,420);$list.Anchor='Top,Bottom,Left,Right'
    $list.View='Details';$list.FullRowSelect=$true;$list.ShowItemToolTips=$true
    foreach($col in @(@('Debut',116),@('Fin',116),@('Duree',78),@('Agent',94),@('Mission',166),@('Etape / taches terminees',362))){
        $null=$list.Columns.Add([string]$col[0],[int]$col[1])
    }
    $win.Controls.Add($list)
    $script:historyKey=''
    Apply-LapinouWindowTheme $win
    Refresh-AgentDashboard
    $win.Show($form)
}
function Get-MissionNote([string]$id){
    if($id -cnotmatch '^(MISSION|TEST)-[0-9]{1,32}$'){return}
    $base=Join-Path $env:USERPROFILE 'Lapinou-Workspace'
    $file=Join-Path $base ($id+'.lock')
    if([IO.File]::Exists($file)){
        try{
            $handle=[IO.File]::Open($file,'Open','ReadWrite','ReadWrite')
            try{$handle.Lock(0,1);$handle.Unlock(0,1)}finally{$handle.Dispose()}
        }catch{return 'Mission verrouillee - lanceur local ou passerelle'}
    }
    if([IO.File]::Exists("$base\$id.resume")){return 'Demande de reprise en attente'}
    if([IO.File]::Exists("$base\$id.result")){
        $message=[IO.File]::ReadAllText("$base\$id.result")
        if($message.StartsWith('Reprise refusee')){return $message}
    }
}
function Get-LocalMissionTrace([string]$key){
    if($key -cnotmatch '^(MISSION|TEST)-[0-9]{1,32}$'){return}
    $dir=Join-Path $env:USERPROFILE 'Lapinou-Workspace\checkpoints'
    try{
        $file=Get-Item -LiteralPath "$dir\$key.json" -ErrorAction Stop
        if($file.Length -gt 8388608){return}
        $cp=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
        if($cp.mission_id -cne $key){return}
        $label=Get-MissionNote $key
        if(!$label -and $cp.finalization_report.status -and $script:stepNames.ContainsKey([string]$cp.finalization_report.status)){
            $label=$script:stepNames[[string]$cp.finalization_report.status]
        }
        if(!$label){$label=if($cp.manual_pause -eq $true){'Mission en pause'}else{'Intervention requise'}}
        if($cp.planning_exhausted -eq $true){$label+=' / Planification '+$cp.planning_attempts+'/3'}
        if($cp.planning_exhausted -eq $true -and $cp.planning_fallback_used -eq $true){$label+=' + secours utilise'}
        if($cp.error_type -cmatch '^[A-Za-z]{1,40}Error$'){$label+=' / incident precedent '+$cp.error_type}
        $tasks=@($cp.task_plan.PSObject.Properties|Where-Object {$_.Name -cmatch '^[A-Za-z0-9_-]{1,40}$'})
        if(!$tasks.Count -or $tasks.Count -gt 24){return $label}
        $done=@($tasks|Where-Object {$_.Value.status -eq 'completed'}).Count
        $label+=' / '+$done+'/'+$tasks.Count
        $hash=[Security.Cryptography.SHA256]::Create()
        $latest=[datetime]::MinValue
        $line=''
        try{
            foreach($task in $tasks){
                $bytes=[Text.Encoding]::UTF8.GetBytes($key+':'+$task.Name)
                $code=[BitConverter]::ToString($hash.ComputeHash($bytes)).Replace('-','').ToLowerInvariant().Substring(0,32)
                $child=Get-Item -LiteralPath "$dir\TASK-$code.json" -ErrorAction SilentlyContinue
                if(!$child -or $child.Length -gt 4194304 -or $child.LastWriteTime -le $latest){continue}
                $data=[IO.File]::ReadAllText($child.FullName)|ConvertFrom-Json
                if($data.mission_id -cne "TASK-$code" -or !$script:crew.Contains([string]$data.agent) -or
                   !$script:stepNames.ContainsKey([string]$data.stage)){continue}
                $latest=$child.LastWriteTime
                $line=' / derniere trace '+$latest.ToString('HH:mm:ss')+' / '+$task.Name+' / '+$data.agent+' / '+$script:stepNames[[string]$data.stage]
            }
        }finally{$hash.Dispose()}
        return $label+$line
    }catch{return}
}

function Request-MissionPause([string]$key){
    if($key -cnotmatch '^(MISSION|TEST)-[0-9]{1,32}$'){throw 'Identifiant de mission invalide.'}
    $base=Join-Path $env:USERPROFILE 'Lapinou-Workspace'
    $exchange=Join-Path $env:USERPROFILE 'Lapinou-Exchange'
    $inputFile=Get-Item -LiteralPath "$exchange\inbox\$key.json" -ErrorAction Stop
    if($inputFile.Length -gt 4000 -or ($inputFile.Attributes -band [IO.FileAttributes]::ReparsePoint)){
        throw 'Fichier de mission invalide.'
    }
    $m=[IO.File]::ReadAllText($inputFile.FullName)|ConvertFrom-Json
    if($m.id -cne $key -or $m.type -cne 'project_development_v1' -or
       [IO.File]::Exists("$exchange\outbox\$key.json") -or [IO.File]::Exists("$base\pending_reports\$key.json")){
        throw 'Mission terminee ou non eligible.'
    }
    $null=[IO.Directory]::CreateDirectory($base)
    if([IO.File]::Exists("$base\$key.resume")){throw 'Une reprise est deja demandee.'}
    $path=Join-Path $base ($key+'.pause')
    if(![IO.File]::Exists($path)){
        $stream=[IO.File]::Open($path,'CreateNew','Write','None')
        $stream.Dispose()
    }
}
function Show-MissionPause {
    $base=Join-Path $env:USERPROFILE 'Lapinou-Workspace'
    $exchange=Join-Path $env:USERPROFILE 'Lapinou-Exchange'
    $dialog=[Windows.Forms.Form]::new()
    $dialog.Text='Mettre une mission en pause'
    $dialog.ClientSize=[Drawing.Size]::new(610,205)
    $dialog.StartPosition='CenterParent'
    $choices=[Windows.Forms.ComboBox]::new()
    $choices.DropDownStyle='DropDownList';$choices.SetBounds(16,16,578,32)
    $note=[Windows.Forms.Label]::new();$note.SetBounds(16,59,578,83)
    $go=[Windows.Forms.Button]::new();$go.SetBounds(16,150,270,38);$go.Text='Mettre en pause'
    $back=[Windows.Forms.Button]::new();$back.SetBounds(310,150,284,38);$back.Text='Fermer';$back.DialogResult='Cancel'
    $dialog.Controls.AddRange(@($choices,$note,$go,$back))
    $items=@{}
    try{
        foreach($file in @(Get-ChildItem -LiteralPath "$exchange\inbox" -Filter '*.json' -File -ErrorAction SilentlyContinue)){
            $key=$file.BaseName
            if($key -cnotmatch '^(MISSION|TEST)-[0-9]{1,32}$' -or $file.Length -gt 4000 -or
               ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
               [IO.File]::Exists("$exchange\outbox\$key.json") -or [IO.File]::Exists("$base\pending_reports\$key.json")){continue}
            try{
                $m=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
                if($m.id -cne $key -or $m.type -cne 'project_development_v1' -or $m.project -cnotmatch '^[a-z0-9_-]{1,64}$'){continue}
                $items[$key]=$m.project
                $null=$choices.Items.Add($key)
            }catch{continue}
        }
        if(!$choices.Items.Count){throw 'Aucune mission de developpement en attente.'}
        $choices.Add_SelectedIndexChanged({
            $key=[string]$choices.SelectedItem
            $go.Enabled=![IO.File]::Exists("$base\$key.pause")
            $note.Text=if($go.Enabled){"Projet $($items[$key]). La pause prend effet avant la prochaine tache. La tache en cours peut se terminer. Les autres missions restent disponibles."}
                else{"Pause deja demandee pour $($items[$key]). Utiliser Verifier et reprendre apres confirmation de la pause."}
        })
        $a=Read-AgentFile 'activity'
        $choices.SelectedIndex=[Math]::Max(0,$choices.Items.IndexOf([string]$a.mission_id))
        $go.Add_Click({
            try{
                $key=[string]$choices.SelectedItem
                Request-MissionPause $key
                $go.Enabled=$false
                $note.Text="Pause demandee pour $key. La passerelle doit la confirmer. Aucune relance automatique de cette mission."
            }catch{$note.Text=$_.Exception.Message}
        })
        Apply-LapinouWindowTheme $dialog
        [void]$dialog.ShowDialog($script:dashboard)
    }finally{$dialog.Dispose()}
}

function Show-MissionResume {
    $base=Join-Path $env:USERPROFILE 'Lapinou-Workspace'
    $exchange=Join-Path $env:USERPROFILE 'Lapinou-Exchange'
    $dialog=[Windows.Forms.Form]::new()
    $dialog.Text='Verifier et reprendre une mission'
    $dialog.ClientSize=[Drawing.Size]::new(610,242)
    $dialog.StartPosition='CenterParent'
    $choices=[Windows.Forms.ComboBox]::new()
    $choices.DropDownStyle='DropDownList';$choices.SetBounds(16,16,578,32)
    $note=[Windows.Forms.Label]::new();$note.SetBounds(16,59,578,68)
    $approve=[Windows.Forms.CheckBox]::new()
    $approve.SetBounds(16,125,578,42)
    $approve.Text='Autoriser le profil local CMR47 sur refonte-permissions-v2 (Node 22/24 sous Ubuntu et Bubblewrap, sans reseau). Profil conserve pour ce projet.'
    $go=[Windows.Forms.Button]::new();$go.SetBounds(16,186,270,38);$go.Text='Verifier et reprendre'
    $back=[Windows.Forms.Button]::new();$back.SetBounds(310,186,284,38);$back.Text='Fermer';$back.DialogResult='Cancel'
    $dialog.Controls.AddRange(@($choices,$note,$approve,$go,$back))
    $items=@{}
    try{
        foreach($file in @(Get-ChildItem -LiteralPath "$base\checkpoints" -Filter '*.json' -File -ErrorAction SilentlyContinue)){
            $key=$file.BaseName
            if($key -cnotmatch '^(MISSION|TEST)-[0-9]{1,32}$' -or
                [IO.File]::Exists("$exchange\outbox\$key.json") -or
                [IO.File]::Exists("$base\pending_reports\$key.json")){continue}
            try{
                $hash=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                $cp=[IO.File]::ReadAllText($file.FullName)|ConvertFrom-Json
                $m=[IO.File]::ReadAllText("$exchange\inbox\$key.json")|ConvertFrom-Json
                if($cp.stage -ne 'recovery_required' -or ($cp.technical_failures -lt 5 -and $cp.planning_exhausted -ne $true -and $cp.manual_pause -ne $true) -or
                    $m.id -cne $key -or $cp.mission_id -cne $key -or $m.type -ne 'project_development_v1'){continue}
                $items[$key]=@{Project=$m.project;Error=$cp.error_type;Hash=$hash;Count=$cp.technical_failures}
                $null=$choices.Items.Add($key)
            }catch{continue}
        }
        if(!$choices.Items.Count){throw 'Aucune mission en pause sans rapport. Consulter aussi le journal des agents.'}
        $choices.Add_SelectedIndexChanged({
            $key=[string]$choices.SelectedItem
            $item=$items[$key]
            $note.Text="$($item.Project) - $($item.Error) - $($item.Count) incidents. Controle du depot, du modele et des tests avant toute reprise locale."
            $approve.Checked=$false
            $approve.Visible=($item.Project -ceq 'cmr47')
            $lock=Get-MissionNote $key
            if($lock){$note.Text+=" "+$lock}
        })
        $choices.SelectedIndex=0
        $go.Add_Click({
            try{
                $key=[string]$choices.SelectedItem
                $item=$items[$key]
                $state=Read-AgentFile 'status'
                $proc=Get-Process -Id ([int]$state.pid) -ErrorAction SilentlyContinue
                if(!$proc -or $proc.ProcessName -ne 'pythonw' -or $state.phase -ne 'waiting' -or
                   [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-$state.updated_at -gt 120){throw 'Attendre que la passerelle soit disponible.'}
                $lock=Get-MissionNote $key
                if($lock -and !$lock.StartsWith('Reprise refusee')){throw $lock}
                if($item.Project -ceq 'cmr47'){
                    if(!$approve.Checked){throw 'Confirmer le profil de tests CMR47.'}
                    $profileFile=Join-Path $env:LOCALAPPDATA 'Lapinou\cmr47-node-v2.json'
                    $config='{"profile":"cmr47-node-v2","branch":"refonte-permissions-v2"}'
                    if(![IO.File]::Exists($profileFile)){
                        $writer=[IO.File]::Open($profileFile,'CreateNew','Write','None')
                        try{$bytes=[Text.Encoding]::ASCII.GetBytes($config);$writer.Write($bytes,0,$bytes.Length)}finally{$writer.Dispose()}
                    }
                    if([IO.File]::ReadAllText($profileFile).Trim() -cne $config){throw 'Profil existant different. Aucun remplacement.'}
                }
                $temp=Join-Path $base ([guid]::NewGuid().ToString('N')+'.tmp')
                try{
                    [IO.File]::WriteAllText($temp,$item.Hash,[Text.Encoding]::ASCII)
                    [IO.File]::Move($temp,"$base\$key.resume")
                }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
                $go.Enabled=$false
                $note.Text='Demande enregistree pour '+$key+'. Suivre les controles dans la menagerie.'
            }catch{$note.Text=$_.Exception.Message}
        })
        Apply-LapinouWindowTheme $dialog
        [void]$dialog.ShowDialog($script:dashboard)
    }finally{$dialog.Dispose()}
}

function Refresh-AgentDashboard {
    $b=Read-AgentFile 'status'
    $a=Read-AgentFile 'activity'
    $alive=$false
    if($b.pid -gt 0){
        $proc=Get-Process -Id ([int]$b.pid) -ErrorAction SilentlyContinue
        $alive=$proc -and $proc.ProcessName -eq 'pythonw'
    }
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()/1000.0
    $v=Get-AgentView $b $a $alive $now
    if($v.Event -and $a.phase -in @('recovery_required','manual_pause')){
        $note=Get-LocalMissionTrace $a.mission_id
        if($note){$v.Detail=$note;$v.Headline=$a.mission_id+' / '+$note}
    }
    $d=$script:desk
    $d.LiveTitle.Text=$v.Headline
    $signal=if($v.Event){' | PID '+$a.pid+' | Signal '+(Format-AgentTime $a.updated_at)}else{''}
    $d.Tips.SetToolTip($d.LiveTitle,($v.Headline+$signal))
    $d.LiveTitle.ForeColor=if($v.Live){$d.Palette.OK}else{$d.Palette.Ink}
    $d.LiveTrack.Visible=$v.Percent -ge 0
    $d.LiveBar.Width=[int]($d.LiveTrack.ClientSize.Width*[Math]::Max(0,$v.Percent)/100)
    $d.LiveBar.AccessibleName="Taches terminees : $($v.Percent) %"
    foreach($name in $script:crew.Keys){
        $label=$d.Crew[$name]
        $working=$v.Live -and $name -eq $v.Name
        $label.ForeColor=if($working){$d.Palette.OK}else{$d.Palette.Soft}
        $label.BackColor=if($working){$d.Palette.Hover}else{$d.Palette.Panel}
        $label.Text=if($working){[string][char]0x25CF+' '+$name}else{$name}
    }
    Update-AgentHistory $v
    $list=$script:agentList
    if(!$list -or $list.IsDisposed){return}
    $fragments=''
    if($v.Live -and $v.Name -in @('Qwen','Louis','Benoit')){
        $p=Read-AgentFile 'ollama-progress'
        if($p.pid -eq $a.pid -and $p.started_at -ge $a.updated_at){
            $fragments=switch($p.phase){
                'waiting_first' {' | Attente du premier fragment'}
                'first_timeout' {' | Delai initial depasse'}
                'stream_stalled' {' | Flux interrompu'}
                'generating' {' | '+$p.fragments+' fragments'}
                'stream_finished' {' | '+$p.fragments+' fragments recus'}
                default {''}
            }
        }
    }
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach($name in $script:crew.Keys){
            $state=if($alive){'En attente'}else{'Non confirme'}
            $detail=$mission=$duration='-'
            if($name -eq $v.Name){
                $mission=$a.mission_id
                $detail=$v.Detail+$fragments
                if($v.Live){
                    $state='En cours'
                    $duration=$v.Elapsed
                }else{
                    $state='Dernier evenement'
                    if($a.phase -in @('retry_wait','recovery_required','manual_pause','report_pending')){$state=$v.Detail}
                }
            }
            $row=[Windows.Forms.ListViewItem]::new($name)
            foreach($value in @($script:crew[$name],$state,$mission,$detail,$duration)){
                $null=$row.SubItems.Add([string]$value)
            }
            $row.ToolTipText=$name+' | '+$mission+' | '+$detail
            if($name -eq $v.Name){$row.ToolTipText+=$signal}
            $null=$list.Items.Add($row)
        }
    }finally{$list.EndUpdate()}
}
function Open-LapinouDashboard {
    if($script:dashboard -and !$script:dashboard.IsDisposed){$script:dashboard.Show();$script:dashboard.WindowState='Normal';$script:dashboard.Activate();return}
    Import-MonitorProjects
    $script:dashboard=New-Object Windows.Forms.Form
    $script:dashboard.Text='Lapinou V4.12.6 - Surveillance des projets et agents';$script:dashboard.ClientSize=[Drawing.Size]::new(1000,710)
    $script:dashboard.StartPosition='CenterScreen';$script:dashboard.FormBorderStyle='FixedDialog';$script:dashboard.MaximizeBox=$false
    $script:dashboard.BackColor=[Drawing.Color]::FromArgb(24,27,34);$script:dashboard.ForeColor=[Drawing.Color]::White
    $heading=New-Object Windows.Forms.Label;$heading.SetBounds(18,12,960,34);$heading.Text='SURVEILLANCE MULTIPROJET';$heading.Font=[Drawing.Font]::new('Segoe UI',20);$heading.ForeColor=[Drawing.Color]::Orange;$script:dashboard.Controls.Add($heading)
    $script:monitorList=New-Object Windows.Forms.ListView;$script:monitorList.SetBounds(18,60,964,300);$script:monitorList.View='Details';$script:monitorList.FullRowSelect=$true;$script:monitorList.MultiSelect=$false;$script:monitorList.HideSelection=$false
    foreach($col in @(@('Projet',140),@('Type',110),@('Branche',110),@('Port',70),@('Etat',140),@('Dossier',380))){$null=$script:monitorList.Columns.Add([string]$col[0],[int]$col[1])}
    $script:dashboard.Controls.Add($script:monitorList)
    $add=Monitor-Button 'Ajouter dossier' 18 143
    $discover=Monitor-Button 'Detecter projets' 170 150
    $port=Monitor-Button 'Definir port' 329 130
    $open=Monitor-Button 'Ouvrir dossier' 468 140
    $remove=Monitor-Button 'Retirer' 617 110
    $log=Monitor-Button 'Journal' 736 110
    $reload=Monitor-Button 'Actualiser' 855 127
    $script:monitorInfo=New-Object Windows.Forms.Label;$script:monitorInfo.SetBounds(18,420,964,30);$script:dashboard.Controls.Add($script:monitorInfo)
    $add.Add_Click({try{$dlg=New-Object Windows.Forms.FolderBrowserDialog;try{if($dlg.ShowDialog($script:dashboard) -eq 'OK'){Add-MonitorProject $dlg.SelectedPath;Save-MonitorProjects;Refresh-MonitorProjects}}finally{$dlg.Dispose()}}catch{Show-MonitorError $_.Exception.Message}})
    $discover.Add_Click({try{
        $base=Join-Path $env:USERPROFILE 'StudioProjects'
        if(!(Test-Path -LiteralPath $base -PathType Container)){throw 'StudioProjects introuvable. Utiliser Ajouter dossier.'}
        foreach($dir in @(Get-ChildItem -LiteralPath $base -Directory)){if($script:monitored.Count -ge 30){break};if((Get-MonitorType $dir.FullName) -ne 'Dossier'){Add-MonitorProject $dir.FullName}}
        Save-MonitorProjects;Refresh-MonitorProjects
    }catch{Show-MonitorError $_.Exception.Message}})
    $port.Add_Click({try{
        $p=Get-SelectedMonitor
        $dialog=New-Object Windows.Forms.Form;$dialog.Text='Port local TCP';$dialog.ClientSize=[Drawing.Size]::new(320,130);$dialog.StartPosition='CenterParent'
        $label=New-Object Windows.Forms.Label;$label.SetBounds(12,12,295,25);$label.Text='0 = pas de surveillance du port';$dialog.Controls.Add($label)
        $number=New-Object Windows.Forms.NumericUpDown;$number.SetBounds(12,42,295,25);$number.Minimum=0;$number.Maximum=65535;$number.Value=[Math]::Max(0,[Math]::Min(65535,[int]$p.Port));$dialog.Controls.Add($number)
        $ok=New-Object Windows.Forms.Button;$ok.Text='Enregistrer';$ok.SetBounds(12,80,140,32);$ok.DialogResult='OK';$dialog.Controls.Add($ok);$dialog.AcceptButton=$ok
        $cancel=New-Object Windows.Forms.Button;$cancel.Text='Annuler';$cancel.SetBounds(165,80,140,32);$cancel.DialogResult='Cancel';$dialog.Controls.Add($cancel);$dialog.CancelButton=$cancel
        try{Apply-LapinouWindowTheme $dialog;if($dialog.ShowDialog($script:dashboard) -eq 'OK'){$p.Port=[int]$number.Value;$script:monitorStates.Remove($p.Path);Save-MonitorProjects;Refresh-MonitorProjects}}finally{$dialog.Dispose()}
    }catch{Show-MonitorError $_.Exception.Message}})
    $open.Add_Click({try{$p=Get-SelectedMonitor;Invoke-Item -LiteralPath $p.Path}catch{Show-MonitorError $_.Exception.Message}})
    $remove.Add_Click({try{$p=Get-SelectedMonitor;if([Windows.Forms.MessageBox]::Show(('Retirer '+$p.Name+' de la surveillance ? Aucun fichier ne sera supprime.'),'Lapinou','YesNo','Question') -eq 'Yes'){$script:monitored=@($script:monitored|Where-Object {$_.Path -ne $p.Path});$script:monitorStates.Remove($p.Path);Save-MonitorProjects;Refresh-MonitorProjects}}catch{Show-MonitorError $_.Exception.Message}})
    $log.Add_Click({try{if(!(Test-Path -LiteralPath $script:monitorLog)){Write-MonitorLog 'Journal initialise.'};Start-Process notepad.exe -ArgumentList ('"'+$script:monitorLog+'"')}catch{Show-MonitorError $_.Exception.Message}})
    $reload.Add_Click({try{Refresh-MonitorProjects}catch{Show-MonitorError $_.Exception.Message}})
        $agentTitle = New-Object Windows.Forms.Label
    $agentTitle.SetBounds(18,455,344,30)
    $pause=Monitor-Button 'Pause mission' 368 128
    $pause.SetBounds(368,449,128,35)
    $pause.Add_Click({try{Show-MissionPause}catch{Show-MonitorError $_.Exception.Message}})
    $resume=Monitor-Button 'Verifier et reprendre' 756 226
    $resume.SetBounds(756,449,226,35)
    $resume.Add_Click({try{Show-MissionResume}catch{Show-MonitorError $_.Exception.Message}})
    $chat=Monitor-Button 'Discuter avec Qwen (F8)' 506 240
    $chat.SetBounds(506,449,240,35)
    $chat.Add_Click({Show-LapinouAi})
    $agentTitle.Text = 'MENAGERIE - ACTIVITE DES AGENTS'
    $agentTitle.Font = [Drawing.Font]::new('Segoe UI',12)
    $script:dashboard.Controls.Add($agentTitle)

    $script:agentList = New-Object Windows.Forms.ListView
    $script:agentList.SetBounds(18,490,964,190)
    $script:agentList.View = 'Details'
    $script:agentList.FullRowSelect = $true
    $script:agentList.ShowItemToolTips = $true

    foreach ($col in @(
        @('Agent',100),
        @('Fonction',110),
        @('Etat',138),
        @('Mission',165),
        @('Activite',336),
        @('Duree',82)
    )) {
        $null = $script:agentList.Columns.Add(
            [string]$col[0],[int]$col[1]
        )
    }

    $script:dashboard.Controls.Add($script:agentList)
    Refresh-AgentDashboard

$script:monitorTimer=New-Object Windows.Forms.Timer;$script:monitorTimer.Interval=10000
    $script:monitorTimer.Add_Tick({try{Refresh-MonitorProjects}catch{Write-MonitorLog $_.Exception.Message}})
    $script:dashboard.Add_FormClosed({if($script:monitorTimer){$script:monitorTimer.Stop();$script:monitorTimer.Dispose();$script:monitorTimer=$null};$script:dashboard=$null})
    Refresh-MonitorProjects;$script:monitorTimer.Start();Apply-LapinouWindowTheme $script:dashboard;$script:dashboard.Show($form)
}
$monitorButton=New-Object Windows.Forms.Button
$monitorButton.Add_Click({try{Open-LapinouDashboard}catch{Show-MonitorError $_.Exception.Message}})
$form.Controls.Add($monitorButton)
