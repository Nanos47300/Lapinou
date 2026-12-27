param([string]$Preview)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$before=$env:LOCALAPPDATA
$env:LOCALAPPDATA=Join-Path $env:TEMP ('LAgents-'+[guid]::NewGuid().ToString('N'))
$root=Join-Path $env:LOCALAPPDATA 'Lapinou\bridge-test'
$null=New-Item -ItemType Directory -Force -Path $root
$form=[Windows.Forms.Form]::new()
$tray=[Windows.Forms.NotifyIcon]::new()
$status=[Windows.Forms.TextBox]::new()
$status.Multiline=$true
function Write-LapinouWatchLog($line){Write-Output $line}
function Get-Process($Id,$ErrorAction){[pscustomobject]@{ProcessName='pythonw'}}
try {
    . "$PSScriptRoot\..\src\Lapinou-Theme.ps1"
    . "$PSScriptRoot\..\src\Lapinou-Surveillance.ps1"
    $fallback=Get-AgentStep ([pscustomobject]@{phase='planning';attempt=4})
    if($fallback -notlike '*secours unique*' -or $fallback -like '*4/3*'){throw 'Affichage du secours incorrect'}
    foreach($key in 'projectsButton','flutterButton','buildButton','repairButton','updateButton','reduce','contextButton','refresh','journal','start','restartButton','stopButton'){
        Set-Variable -Name $key -Value (New-DeskButton)
    }
    foreach($key in 'lightEngine','lightOllama','lightReload','lightUsb','lightFlutter','lightJournal'){
        $l=[Windows.Forms.Label]::new();$l.Name=$key
        Set-Variable -Name $key -Value $l
    }
    Initialize-LapinouTheme
    $d=$script:desk
    $d.RunnerStatus.Text='GitHub  /  En attente de travail'
    $d.RunnerStatus.ForeColor=$d.Palette.OK
    $lights=@('MOTEUR ACTIF','OLLAMA / IA ACTIF','AUTODEBUG : PAUSE WEB','ADB : NON REQUIS (WEB)','FLUTTER : NON REQUIS (WEB)','JOURNAL OK')
    for($i=0;$i -lt 6;$i++){
        $d.Lights[$i].Tag=if($i -in 0,1,5){'OK'}else{'NEUTRAL'}
        $d.Lights[$i].Text=$lights[$i]
    }
    $now=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $b=@{phase='private_exchange';pid=7;updated_at=$now-80}
    $a=@{mission_id='TEST-41201';pid=7;updated_at=$now-10;task='2';attempt=1;phase='audit';agent='Louis';active=$true;completed=1;total=2}
    $b|ConvertTo-Json|Set-Content "$root\status.json" -Encoding ASCII
    $a|ConvertTo-Json|Set-Content "$root\activity.json" -Encoding ASCII
    $past=@{mission_id='TEST-41201';pid=7;updated_at=$now-50;ended_at=$now-10;phase='programming';agent='Qwen';active=$true}
    @{events=@($past,$a)}|ConvertTo-Json -Depth 4|Set-Content "$root\agent-history.json" -Encoding ASCII
    $script:historyList=[Windows.Forms.ListView]::new()
    $script:historyNote=[Windows.Forms.Label]::new()
    $script:agentList=[Windows.Forms.ListView]::new()
    Update-LapinouOverview @('GIT : verifier la branche de travail.') 'Android'
    foreach($mode in Get-LapinouThemeNames){
        Set-DeskMode $mode
        $form.Size=$form.MinimumSize
        Resize-LapinouDesk
        Refresh-AgentDashboard
        if($d.LiveTitle.Text -notmatch 'Louis.*1/2' -or $d.LiveBar.Width -ne $d.Live.Width/2){throw 'Live progress'}
        if($d.Crew.Count -ne 6 -or $script:agentList.Items.Count -ne 6){throw 'Missing agents'}
        if($script:historyList.Items.Count -ne 2 -or $script:historyList.Items[1].SubItems[2].Text -ne '00:00:40'){throw 'History'}
        foreach($btn in $d.Buttons){if(!$btn.Parent.ClientRectangle.Contains($btn.Bounds)){throw $btn.Text}}
        foreach($btn in $d.Buttons){if($btn.Tag.Role -eq 'Rail' -and $form.Controls.GetChildIndex($btn) -gt $form.Controls.GetChildIndex($d.Rail)){throw 'Hidden button'}}
        foreach($card in $d.Cards.Values){if($d.Live.Bounds.IntersectsWith($card.Panel.Bounds)){throw 'Overlapping cards'}}
        if($d.Live.Bounds.IntersectsWith($d.Report.Bounds)){throw 'Overlapping report'}
    }
    if($Preview){
        # Render as a detached control, without opening a desktop window.
        $form.TopLevel=$false
        $form.FormBorderStyle='None'
        $form.Visible=$true
        $form.ClientSize=[Drawing.Size]::new(1016,648)
        Resize-LapinouDesk
        Set-DeskMode 'Industriel'
        Refresh-AgentDashboard
        $image=[Drawing.Bitmap]::new($form.Width,$form.Height)
        try{
            $form.DrawToBitmap($image,$form.ClientRectangle)
            # DrawToBitmap paints sibling controls in reverse z-order.
            foreach($btn in $d.Buttons){if($btn.Tag.Role -eq 'Rail'){$btn.DrawToBitmap($image,$btn.Bounds)}}
            $image.Save($Preview,[Drawing.Imaging.ImageFormat]::Png)
        }finally{$image.Dispose()}
    }
    $b.pid=8
    if((Get-AgentView $b $a $true $now).Live){throw 'Stale PID'}
    $b.pid=7;$b.phase='waiting'
    if((Get-AgentView $b $a $true $now).Live){throw 'Stale activity'}
    $b.phase='report_delivery';$a.agent='Livreur';$a.phase='report_sending'
    if(!(Get-AgentView $b $a $true $now).Live){throw 'Missing delivery'}
    if((Get-AgentView $b $a $false $now).Live){throw 'Dead process'}
    $oldHome=$env:USERPROFILE
    try {
        $env:USERPROFILE=$env:LOCALAPPDATA
        $inbox=Join-Path $env:USERPROFILE 'Lapinou-Exchange\inbox'
        $null=New-Item -ItemType Directory -Force -Path $inbox
        $file=Join-Path $inbox 'TEST-12345.json'
        @{id='TEST-12345';type='project_development_v1';project='demo'}|ConvertTo-Json|Set-Content $file -Encoding ASCII
        Request-MissionPause 'TEST-12345'
        Request-MissionPause 'TEST-12345'
        if(![IO.File]::Exists("$env:USERPROFILE\Lapinou-Workspace\TEST-12345.pause")){throw 'Pause request absent'}
        if((Get-AgentStep @{phase='manual_pause'}) -ne 'Mission en pause'){throw 'Missing pause status'}
        try{Request-MissionPause '../outside';throw 'Invalid key accepted'}catch{if($_.Exception.Message -ne 'Identifiant de mission invalide.'){throw}}
    }finally{
        $env:USERPROFILE=$oldHome
        foreach($dir in 'Lapinou-Exchange','Lapinou-Workspace'){
            $path=Join-Path $env:LOCALAPPDATA $dir
            if([IO.Directory]::Exists($path)){[IO.Directory]::Delete($path,$true)}
        }
    }
    Write-Output 'PASS 9 themes, layout, 6 agents, timeline, progress, stale state and delivery'
}finally{
    $env:LOCALAPPDATA=$before
    $form.Dispose();$tray.Dispose()
    foreach($file in 'status.json','activity.json','agent-history.json'){[IO.File]::Delete((Join-Path $root $file))}
    [IO.Directory]::Delete($root)
    [IO.Directory]::Delete((Split-Path $root))
    [IO.Directory]::Delete((Split-Path (Split-Path $root)))
}
