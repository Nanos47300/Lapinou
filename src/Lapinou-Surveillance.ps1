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
function Refresh-AgentDashboard {
    if (!$script:agentList -or $script:agentList.IsDisposed) {
        return
    }

    $root = Join-Path $env:LOCALAPPDATA 'Lapinou\bridge-test'
    $a = $null
    $b = $null
    $p = $null

    try {
        $a = Get-Content "$root\activity.json" -Raw -ErrorAction Stop |
            ConvertFrom-Json
        $b = Get-Content "$root\status.json" -Raw -ErrorAction Stop |
            ConvertFrom-Json
    } catch {}

    try {
        $p = Get-Content "$root\ollama-progress.json" -Raw -ErrorAction Stop |
            ConvertFrom-Json
    } catch {}

    $alive = $false

    if ($b) {
        $process = Get-Process -Id ([int]$b.pid) -ErrorAction SilentlyContinue
        $alive = ($process -and $process.ProcessName -eq 'pythonw')
    }

    $agents = @(
        @('Lapinou','Coordination'),
        @('Qwen','Programmation'),
        @('Louis','Audit'),
        @('Benoit','Correction'),
        @('Bubblewrap','Tests isoles')
    )

    $script:agentList.BeginUpdate()

    try {
        $script:agentList.Items.Clear()

        foreach ($agent in $agents) {
            $name = $agent[0]
            $state = 'En attente'
            $detail = '-'
            $duration = '-'
            $mission = '-'

            if (!$alive) {
                $state = 'Non confirme'
            } elseif ($a -and
                      $a.pid -eq $b.pid -and
                      (($b.phase -eq 'private_exchange' -and $a.updated_at -ge $b.updated_at) -or
                       ($b.phase -eq 'waiting' -and $a.phase -in @('retry_wait','recovery_required','validated_local','partial','failed','validation_failed'))) -and
                      $a.agent -eq $name) {

                $mission = [string]$a.mission_id
                $detail = [string]$a.phase
                if ($a.task) {
                    $detail += ' | ' + $a.task + ' | ' + $a.completed + '/' + $a.total + ' | essai ' + $a.attempt
                }

                $duration = [string][Math]::Max(
                    0,
                    [Math]::Floor(
                        [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() -
                        [double]$a.updated_at
                    )
                ) + ' s'

                if ($a.active) {
                    $state = 'Phase en cours'
                } else {
                    $state = 'Inactif'
                }

                if ($a.phase -eq 'retry_wait') {
                    $state = 'Reprise programmee'
                }

                if ($a.phase -eq 'recovery_required') {
                    $state = 'Recuperation requise'
                }

                if ($p -and
                    $p.pid -eq $a.pid -and
                    $p.started_at -ge $a.updated_at -and
                    $a.phase -in @('programming','audit','repair','planning','global_audit')) {

                    $detail += ' | ' + $p.fragments + ' fragments'
                }
            }

            $item = [Windows.Forms.ListViewItem]::new($name)
            $null = $item.SubItems.Add($agent[1])
            $null = $item.SubItems.Add($state)
            $null = $item.SubItems.Add($mission)
            $null = $item.SubItems.Add($detail)
            $null = $item.SubItems.Add($duration)

            $null = $script:agentList.Items.Add($item)
        }
    } finally {
        $script:agentList.EndUpdate()
    }
}

function Open-LapinouDashboard {
    if($script:dashboard -and !$script:dashboard.IsDisposed){$script:dashboard.Show();$script:dashboard.WindowState='Normal';$script:dashboard.Activate();return}
    Import-MonitorProjects
    $script:dashboard=New-Object Windows.Forms.Form
    $script:dashboard.Text='Lapinou V4.12 - Surveillance des projets et agents';$script:dashboard.ClientSize=[Drawing.Size]::new(1000,710)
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
    $agentTitle.SetBounds(18,455,964,30)
    $agentTitle.Text = 'MENAGERIE - ACTIVITE DES AGENTS'
    $agentTitle.Font = [Drawing.Font]::new('Segoe UI',14)
    $script:dashboard.Controls.Add($agentTitle)

    $script:agentList = New-Object Windows.Forms.ListView
    $script:agentList.SetBounds(18,490,964,190)
    $script:agentList.View = 'Details'
    $script:agentList.FullRowSelect = $true

    foreach ($col in @(
        @('Agent',100),
        @('Fonction',140),
        @('Etat',165),
        @('Mission',190),
        @('Activite',250),
        @('Duree',100)
    )) {
        $null = $script:agentList.Columns.Add(
            [string]$col[0],[int]$col[1]
        )
    }

    $script:dashboard.Controls.Add($script:agentList)
    Refresh-AgentDashboard

$script:monitorTimer=New-Object Windows.Forms.Timer;$script:monitorTimer.Interval=10000
    $script:monitorTimer.Add_Tick({try{Refresh-MonitorProjects;Refresh-AgentDashboard}catch{Write-MonitorLog $_.Exception.Message}})
    $script:dashboard.Add_FormClosed({if($script:monitorTimer){$script:monitorTimer.Stop();$script:monitorTimer.Dispose();$script:monitorTimer=$null};$script:dashboard=$null})
    Refresh-MonitorProjects;$script:monitorTimer.Start();Apply-LapinouWindowTheme $script:dashboard;$script:dashboard.Show($form)
}
$monitorButton=New-Object Windows.Forms.Button
$monitorButton.Add_Click({try{Open-LapinouDashboard}catch{Show-MonitorError $_.Exception.Message}})
$form.Controls.Add($monitorButton)
