$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. "$PSScriptRoot\Lapinou-Theme.ps1"
$root = Join-Path $env:LOCALAPPDATA 'Lapinou'
$project = Join-Path $env:USERPROFILE 'StudioProjects\Cmr47'
$config = Join-Path $env:LOCALAPPDATA 'CMR47\local.json'
$mutex = [Threading.Mutex]::new($false,'Local\LapinouFlutter28')
$locked = $false
try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
if (!$locked) { $mutex.Dispose(); return }
$script:proc = $null
$script:outTask = $null
$script:errTask = $null
$script:appId = $null
$script:ready = $false
$script:pending = $null
$script:nextId = 0
$script:sdk = $null
$script:stopRequested = $false
$script:logPath = Join-Path $root 'flutter-v2.8.log'
$form = New-Object Windows.Forms.Form
$form.Text = "Lapinou V$script:LapinouDisplayVersion - Flutter / CMR47"
$form.ClientSize = [Drawing.Size]::new(760,540)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [Drawing.Color]::FromArgb(24,27,34)
$form.ForeColor = [Drawing.Color]::White
$form.MinimumSize = [Drawing.Size]::new(776,579)
$title = New-Object Windows.Forms.Label
$title.Text = 'HOT RELOAD / FLUTTER'
$title.Font = [Drawing.Font]::new('Segoe UI',20)
$title.ForeColor = [Drawing.Color]::Orange
$title.SetBounds(14,10,730,40)
$form.Controls.Add($title)
$state = New-Object Windows.Forms.Label
$state.SetBounds(15,55,730,38)
$state.TextAlign = 'MiddleCenter'
$state.BackColor = [Drawing.Color]::DarkOrange
$state.ForeColor = [Drawing.Color]::Black
$state.Text = 'AUCUNE SESSION PILOTEE'
$form.Controls.Add($state)
$devices = New-Object Windows.Forms.ComboBox
$devices.DropDownStyle = 'DropDownList'
$devices.SetBounds(15,105,475,30)
$form.Controls.Add($devices)
function New-Button($text,$x,$y,$w,$color) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text; $b.SetBounds($x,$y,$w,38)
    $b.FlatStyle = 'Flat'; $b.UseVisualStyleBackColor = $false
    $b.BackColor = $color; $b.ForeColor = [Drawing.Color]::White
    $b.Font = [Drawing.Font]::new('Segoe UI',10,[Drawing.FontStyle]::Bold)
    $form.Controls.Add($b); return $b
}
$blue = [Drawing.Color]::FromArgb(20,95,170)
$green = [Drawing.Color]::ForestGreen
$scan = New-Button 'Detecter USB / ADB' 500 100 245 $blue
$run = New-Button 'Demarrer debug' 15 150 175 $blue
$attach = New-Button 'Recuperer (attach)' 200 150 175 $blue
$reload = New-Button 'Hot reload' 385 150 175 $green
$restart = New-Button 'Hot restart' 570 150 175 $green
$stop = New-Button 'Arreter ma session' 15 198 235 ([Drawing.Color]::Firebrick)
$journal = New-Button 'Journal Flutter' 260 198 235 $blue
$sdkButton = New-Button 'Choisir Flutter SDK' 505 198 240 $blue
$log = New-Object Windows.Forms.TextBox
$log.SetBounds(15,250,730,245)
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Vertical'
$log.BackColor = [Drawing.Color]::FromArgb(35,40,49); $log.ForeColor = [Drawing.Color]::White
$log.Font = [Drawing.Font]::new('Consolas',10)
$log.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($log)
$hint = New-Object Windows.Forms.Label
$hint.SetBounds(15,502,730,32); $hint.Anchor = 'Bottom,Left,Right'
$hint.Text = 'Session Lapinou uniquement. Android Studio conserve le controle de ses propres sessions.'
$form.Controls.Add($hint)
function Write-Log([string]$message) {
    if ([string]::IsNullOrWhiteSpace($message)) { return }
    $line = ('{0} {1}' -f (Get-Date -Format 'HH:mm:ss'),$message)
    if ($log.TextLength -gt 100000) { $log.Text = $log.Text.Substring($log.TextLength - 50000) }
    $log.AppendText($line + "`r`n")
    try {
        if ((Test-Path -LiteralPath $script:logPath) -and (Get-Item -LiteralPath $script:logPath).Length -gt 2097152) {
            Move-Item -LiteralPath $script:logPath -Destination ($script:logPath + '.old') -Force
        }
        Add-Content -LiteralPath $script:logPath -Value $line -Encoding UTF8
    } catch { }
}
function Show-Error([string]$message) { Write-Log $message; [void][Windows.Forms.MessageBox]::Show($message,'Lapinou Flutter') }
function Set-State([string]$message,[Drawing.Color]$color) {
    $state.Text = $message; $state.BackColor = $color; $state.ForeColor = [Drawing.Color]::White
}
function Is-Running { return ($null -ne $script:proc -and !$script:proc.HasExited) }
function Update-Buttons {
    $active = Is-Running
    $run.Enabled = ($null -eq $script:proc); $attach.Enabled = $run.Enabled; $sdkButton.Enabled = $run.Enabled
    $reload.Enabled = $active -and $script:ready -and !$script:pending -and !$script:stopRequested
    $restart.Enabled = $reload.Enabled; $stop.Enabled = $active
}
function Find-Adb {
    $paths = @("$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe")
    if ($env:ANDROID_HOME) { $paths += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe') }
    if ($env:ANDROID_SDK_ROOT) { $paths += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe') }
    $cmd = Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $paths += $cmd.Source }
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p -PathType Leaf) { return $p } }
    throw 'ADB introuvable. Verifier Android SDK.'
}
function Scan-Devices {
    $previous = [string]$devices.SelectedItem
    $devices.Items.Clear()
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Find-Adb; $info.Arguments = 'devices -l'; $info.UseShellExecute = $false
    $info.CreateNoWindow = $true; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($info)
    try {
        $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
        if (!$p.WaitForExit(3500)) { $p.Kill(); throw 'ADB sans reponse. Reessayer ou verifier le cable.' }
        if (!$o.Wait(500) -or !$e.Wait(500)) { throw 'Lecture ADB incomplete.' }
        if ($p.ExitCode -ne 0) { throw ('ADB : ' + $e.Result) }
        foreach ($line in ($o.Result -split '\r?\n')) {
            if ($line -match '^([A-Za-z0-9._:-]+)\s+device(?:\s|$)') { [void]$devices.Items.Add($Matches[1]) }
            elseif ($line -match '\s+(unauthorized|offline)\b') { Write-Log $line }
        }
        if ($devices.Items.Contains($previous)) { $devices.SelectedItem = $previous }
        elseif ($devices.Items.Count -eq 1) { $devices.SelectedIndex = 0 }
        Write-Log ("ADB : {0} appareil(s) autorise(s)." -f $devices.Items.Count)
        if (!$devices.Items.Count) { Write-Log 'Brancher USB, deverrouiller le telephone, autoriser le debogage USB.' }
    } finally { $p.Dispose() }
}
function Select-Flutter {
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Title = 'Choisir flutter.bat dans le dossier bin du SDK Flutter'
    $dlg.Filter = 'Flutter (flutter.bat)|flutter.bat'
    try { if ($dlg.ShowDialog() -eq 'OK') { $script:sdk = $dlg.FileName; Write-Log "SDK : $script:sdk" } } finally { $dlg.Dispose() }
}
function Find-Flutter {
    if ($script:sdk -and (Test-Path -LiteralPath $script:sdk)) { return $script:sdk }
    $paths = @()
    $lp = Join-Path $project 'android\local.properties'
    if (Test-Path -LiteralPath $lp) {
        $line = Get-Content -LiteralPath $lp | Where-Object { $_ -match '^flutter\.sdk=' } | Select-Object -First 1
        if ($line) { $sdkRoot = ($line -replace '^flutter\.sdk=','').Replace('\\','\').Replace('\:',':'); $paths += (Join-Path $sdkRoot 'bin\flutter.bat') }
    }
    if ($env:FLUTTER_ROOT) { $paths += (Join-Path $env:FLUTTER_ROOT 'bin\flutter.bat') }
    $cmd = Get-Command flutter.bat -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { $paths += $cmd.Source }
    foreach ($p in $paths) { if (Test-Path -LiteralPath $p -PathType Leaf) { $script:sdk = $p; return $p } }
    Select-Flutter
    if (!$script:sdk) { throw 'SDK Flutter non selectionne.' }
    return $script:sdk
}
function Start-Session([string]$mode) {
    if ($script:proc) { return }
    if (!(Test-Path -LiteralPath (Join-Path $project 'pubspec.yaml'))) { throw 'Projet CMR47 introuvable.' }
    $processes = @(Get-CimInstance Win32_Process)
    $existing = @($processes | Where-Object { $_.Name -match '^dart(aotruntime)?\.exe$' -and $_.CommandLine -match 'flutter_tools' -and $_.CommandLine -match '\b(run|attach)\b' })
    if ($existing.Count) { throw 'Une session Flutter est deja active. Utiliser ses commandes dans Android Studio ou son terminal. Lapinou ne la prendra pas de force.' }
    # Eviter la course avec le moteur AutoDebug dont le code est independant.
    $engine = @($processes | Where-Object { $_.Name -eq 'powershell.exe' -and $_.CommandLine -match '(local_console|Lapinou-Moteur)\.ps1' })
    if ($engine.Count) {
        if (!(Test-Path -LiteralPath $config)) { throw 'Configuration moteur inconnue. Arreter le moteur avant de lancer une session pilotee.' }
        $c = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
        if ($c.AutoDebug -ne $false) { throw 'AutoDebug moteur actif : arreter le moteur depuis Lapinou (bouton rouge), puis relancer ici. Ne pas redemarrer le moteur pendant la session pilotee.' }
    }
    Scan-Devices
    $serial = [string]$devices.SelectedItem
    if ($serial -notmatch '^[A-Za-z0-9._:-]+$') { throw 'Selectionner un appareil Android autorise dans la liste.' }
    $flutter = Find-Flutter
    if ($flutter -match '[%"\r\n!]') { throw 'Chemin Flutter incompatible avec le lancement securise.' }
    $flags = if ($mode -eq 'run') { 'run --machine --debug' } else { 'attach --machine' }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $env:ComSpec
    $info.Arguments = '/d /v:off /s /c ""{0}" {1} -d {2}"' -f $flutter,$flags,$serial
    $info.WorkingDirectory = $project; $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $script:appId = $null; $script:ready = $false; $script:pending = $null; $script:stopRequested = $false
    $script:proc = [Diagnostics.Process]::Start($info)
    $script:outTask = $script:proc.StandardOutput.ReadLineAsync()
    $script:errTask = $script:proc.StandardError.ReadLineAsync()
    Set-State 'DEMARRAGE / ATTENTE DE FLUTTER' ([Drawing.Color]::DarkOrange)
    Write-Log "Flutter $mode : $serial. Attente du signal app.started."
    Update-Buttons
}
function Send-Command([string]$method,[hashtable]$parameters,[string]$label) {
    if (!(Is-Running)) { throw 'Session Flutter inactive.' }
    $script:nextId++
    $message = @{id=$script:nextId;method=$method;params=$parameters} | ConvertTo-Json -Compress -Depth 8
    $script:proc.StandardInput.WriteLine('[' + $message + ']')
    $script:proc.StandardInput.Flush()
    $script:pending = @{id=$script:nextId;label=$label}
    Write-Log "$label : demande envoyee."
    Update-Buttons
}
function Handle-Line([string]$line) {
    if (!$line.StartsWith('[')) { Write-Log $line; return }
    try { $messages = ConvertFrom-Json -InputObject $line -ErrorAction Stop } catch { Write-Log $line; return }
    foreach ($m in @($messages)) {
        switch ($m.event) {
            'app.start' { $script:appId = [string]$m.params.appId }
            'app.started' { $script:appId = [string]$m.params.appId; $script:ready = $true; Set-State 'SESSION DEBUG PRETE' $green; Write-Log 'Session prete. Hot reload disponible.' }
            'app.stop' { $script:ready = $false; Set-State 'SESSION TERMINEE' ([Drawing.Color]::Firebrick); Write-Log 'Flutter : application arretee ou detachee.' }
            'app.log' { Write-Log ([string]$m.params.log) }
            'app.progress' { Write-Log ([string]$m.params.message) }
            'app.warning' { Write-Log ([string]$m.params.warning) }
            'daemon.logMessage' { Write-Log ([string]$m.params.message) }
        }
        if ($script:pending -and $m.PSObject.Properties['id'] -and $m.id -eq $script:pending.id) {
            $label = $script:pending.label; $script:pending = $null
            if ($m.error) { Write-Log "$label : ECHEC $($m.error | ConvertTo-Json -Compress)"; Set-State "$label : ECHEC" ([Drawing.Color]::Firebrick) }
            elseif ($m.result -and $m.result.PSObject.Properties['code']) {
                Write-Log "$label : code $($m.result.code) - $($m.result.message)"
                if ($m.result.code -eq 0) { Set-State "$label : REUSSI" $green } else { Set-State "$label : ECHEC" ([Drawing.Color]::Firebrick) }
            } elseif ($m.result -eq $true) { Write-Log "$label : confirme par Flutter." }
            else { Write-Log "$label : resultat non confirme." }
        }
    }
}
function Pump-Session {
    if (!$script:proc) { return }
    for ($i=0; $i -lt 100 -and $script:outTask -and $script:outTask.IsCompleted; $i++) {
        $line = $script:outTask.GetAwaiter().GetResult(); $script:outTask = $null
        if ($null -ne $line) { Handle-Line $line; $script:outTask = $script:proc.StandardOutput.ReadLineAsync() }
    }
    for ($i=0; $i -lt 100 -and $script:errTask -and $script:errTask.IsCompleted; $i++) {
        $line = $script:errTask.GetAwaiter().GetResult(); $script:errTask = $null
        if ($null -ne $line) { Write-Log "STDERR : $line"; $script:errTask = $script:proc.StandardError.ReadLineAsync() }
    }
    if ($script:proc.HasExited -and !$script:outTask -and !$script:errTask) {
        $exit = $script:proc.ExitCode; $script:proc.Dispose(); $script:proc = $null
        $script:ready = $false; $script:pending = $null; $script:stopRequested = $false
        Set-State "SESSION TERMINEE (code $exit)" ([Drawing.Color]::DarkOrange)
        Write-Log "Processus termine : $exit. Rebrancher puis utiliser Recuperer ou Demarrer debug."
    }
    Update-Buttons
}
$scan.Add_Click({ try { Scan-Devices } catch { Show-Error $_.Exception.Message } })
$sdkButton.Add_Click({ try { Select-Flutter } catch { Show-Error $_.Exception.Message } })
$run.Add_Click({ try { Start-Session 'run' } catch { Show-Error $_.Exception.Message } })
$attach.Add_Click({ try { Start-Session 'attach' } catch { Show-Error $_.Exception.Message } })
$reload.Add_Click({ try { Send-Command 'app.restart' @{appId=$script:appId;fullRestart=$false;reason='manual'} 'Hot reload' } catch { Show-Error $_.Exception.Message } })
$restart.Add_Click({ try { Send-Command 'app.restart' @{appId=$script:appId;fullRestart=$true;reason='manual'} 'Hot restart' } catch { Show-Error $_.Exception.Message } })
$stop.Add_Click({
    try {
        if (!(Is-Running)) { return }
        if ($script:appId -and !$script:stopRequested) {
            Send-Command 'app.stop' @{appId=$script:appId} 'Arret'; $script:stopRequested = $true; Update-Buttons
        } elseif ([Windows.Forms.MessageBox]::Show('Interrompre uniquement le processus Flutter lance par ce panneau ? La compilation peut etre interrompue.','Lapinou','YesNo','Warning') -eq 'Yes') {
            if (Is-Running) { & "$env:SystemRoot\System32\taskkill.exe" /PID $script:proc.Id /T /F | Out-Null; Write-Log 'Arret force demande pour la session locale.' }
        }
    } catch { Show-Error $_.Exception.Message }
})
$journal.Add_Click({ if (!(Test-Path -LiteralPath $script:logPath)) { Write-Log 'Journal initialise.' }; Start-Process notepad.exe -ArgumentList ('"' + $script:logPath + '"') })
$timer = New-Object Windows.Forms.Timer; $timer.Interval = 250
$timer.Add_Tick({ try { Pump-Session } catch { Write-Log ('Lecture Flutter : ' + $_.Exception.Message); $script:outTask = $null; $script:errTask = $null; $script:ready = $false; Update-Buttons; Set-State 'LECTURE INTERROMPUE - ARRETER LA SESSION' ([Drawing.Color]::Firebrick) } })
$form.Add_FormClosing({ param($sender,$eventArgs) if ((Is-Running) -and $eventArgs.CloseReason -eq 'UserClosing') { $eventArgs.Cancel = $true; Show-Error 'Arreter la session depuis ce panneau avant de fermer.' } })
$form.Add_Shown({ try { Scan-Devices } catch { Write-Log $_.Exception.Message } })
try { Update-Buttons; $timer.Start(); Start-LapinouWindowThemes $form; [Windows.Forms.Application]::Run($form) }
finally { $timer.Dispose(); if ($script:proc) { $script:proc.Dispose() }; $mutex.ReleaseMutex(); $mutex.Dispose() }
