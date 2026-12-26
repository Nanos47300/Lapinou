param(
    [Parameter(Mandatory=$true)]
    [string]$ProjectPath
)

. "$PSScriptRoot\Lapinou-Processus.ps1"
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
. "$PSScriptRoot\Lapinou-Theme.ps1"

$ErrorActionPreference = 'Stop'

$ProjectPath = (Resolve-Path -LiteralPath $ProjectPath).Path
$name = Split-Path $ProjectPath -Leaf
$folder = "$env:LOCALAPPDATA\Lapinou"

$sha = [Security.Cryptography.SHA256]::Create()
try {
    $id = [BitConverter]::ToString(
        $sha.ComputeHash(
            [Text.Encoding]::UTF8.GetBytes(
                $ProjectPath.ToLowerInvariant()
            )
        )
    ).Replace('-','')
} finally {
    $sha.Dispose()
}

$root = Join-Path $folder "Serveurs\$id"

New-Item -ItemType Directory -Path $root -Force |
    Out-Null

$settingsFile = Join-Path $root "serveur.json"
$stateFile = Join-Path $root "etat.json"

$mutex = [Threading.Mutex]::new(
    $false,"Local\LapinouServeur-$id"
)

try {
    $locked = $mutex.WaitOne(0)
} catch [Threading.AbandonedMutexException] {
    $locked = $true
}

if (!$locked) {
    $mutex.Dispose()
    [void][Windows.Forms.MessageBox]::Show(
        "Le gestionnaire de ce serveur est deja ouvert."
    )
    return
}

$window = New-Object Windows.Forms.Form
$window.Text = "Lapinou V$script:LapinouDisplayVersion - Serveur - $name"
$window.ClientSize = [Drawing.Size]::new(760,470)
$window.StartPosition = 'CenterScreen'
$window.BackColor = [Drawing.Color]::FromArgb(24,27,34)
$window.ForeColor = [Drawing.Color]::White
$window.FormBorderStyle = 'FixedDialog'
$window.MaximizeBox = $false

$title = New-Object Windows.Forms.Label
$title.Text = "SERVEUR - $name"
$title.Location = [Drawing.Point]::new(20,15)
$title.AutoSize = $true
$title.Font = [Drawing.Font]::new("Segoe UI",22)
$title.ForeColor = [Drawing.Color]::Orange
$window.Controls.Add($title)

$label = New-Object Windows.Forms.Label
$label.Text = "Commande de demarrage"
$label.Location = [Drawing.Point]::new(20,75)
$label.AutoSize = $true
$window.Controls.Add($label)

$command = New-Object Windows.Forms.TextBox
$command.Location = [Drawing.Point]::new(20,100)
$command.Size = [Drawing.Size]::new(720,80)
$command.Multiline = $true
$command.Font = [Drawing.Font]::new("Consolas",11)
$window.Controls.Add($command)

$portLabel = New-Object Windows.Forms.Label
$portLabel.Text = "Port local"
$portLabel.Location = [Drawing.Point]::new(20,200)
$portLabel.AutoSize = $true
$window.Controls.Add($portLabel)

$port = New-Object Windows.Forms.NumericUpDown
$port.Location = [Drawing.Point]::new(150,195)
$port.Size = [Drawing.Size]::new(120,30)
$port.Minimum = 1
$port.Maximum = 65535
$port.Value = 8080
$window.Controls.Add($port)

$light = New-Object Windows.Forms.Label
$light.Location = [Drawing.Point]::new(20,245)
$light.Size = [Drawing.Size]::new(720,45)
$light.TextAlign = 'MiddleCenter'
$light.Font = [Drawing.Font]::new(
    "Segoe UI",13,[Drawing.FontStyle]::Bold
)
$window.Controls.Add($light)

function Save-ServerSettings {
    @{
        Command = $command.Text
        Port = [int]$port.Value
        ProjectPath = $ProjectPath
    } | ConvertTo-Json |
        Set-Content $settingsFile -Encoding UTF8
}

if (Test-Path $settingsFile) {
    $saved = Get-Content $settingsFile -Raw |
        ConvertFrom-Json

    $command.Text = [string]$saved.Command
    $port.Value = [int]$saved.Port
} else {
    $registry = Join-Path $folder "projets.json"

    if (Test-Path $registry) {
        $p = Get-Content $registry -Raw |
            ConvertFrom-Json |
            Where-Object { $_.Path -eq $ProjectPath } |
            Select-Object -First 1

        if ($p -and $p.Commands) {
            $command.Text = [string]$p.Commands.Developpement
        }
    }
}

function Get-ServerProcess {
    if (!(Test-Path $stateFile)) {
        return
    }

    try {
        $state = Get-Content $stateFile -Raw |
            ConvertFrom-Json

        $proc = Get-Process -Id $state.Pid `
            -ErrorAction SilentlyContinue

        if ($proc -and
            $proc.ProcessName -eq "powershell" -and
            [string]$proc.StartTime.ToUniversalTime().Ticks `
                -eq [string]$state.StartTicks) {
            return $proc
        }
    } catch {
        return
    }
}

function Test-ServerPort {
    $listeners = [Net.NetworkInformation.IPGlobalProperties]::
        GetIPGlobalProperties().GetActiveTcpListeners()

    return (@($listeners | Where-Object {
        $_.Port -eq [int]$port.Value
    }).Count -gt 0)
}

function Refresh-Server {
    try {
        $proc = Get-ServerProcess
        $occupied = Test-ServerPort

        if ($proc -and $occupied) {
            $light.Text = "PROCESSUS ACTIF - PORT EN ECOUTE"
            $light.BackColor = [Drawing.Color]::ForestGreen
        } elseif ($proc) {
            $light.Text = "PROCESSUS ACTIF - PORT NON DISPONIBLE"
            $light.BackColor = [Drawing.Color]::DarkOrange
        } elseif ($occupied) {
            $light.Text = "PORT OCCUPE - SERVEUR NON GERE"
            $light.BackColor = [Drawing.Color]::DarkOrange
        } else {
            $light.Text = "SERVEUR ARRETE"
            $light.BackColor = [Drawing.Color]::Firebrick
        }

        $command.ReadOnly = [bool]$proc
        $port.Enabled = !$proc

    } catch {
        $light.Text = "ETAT INCONNU"
        $light.BackColor = [Drawing.Color]::DarkOrange
    }
}

function Start-Server {
    if (Get-ServerProcess) {
        throw "Ce serveur est deja actif."
    }

    if (Test-ServerPort) {
        throw "Ce port est deja utilise. Choisir un autre port."
    }

    if ([string]::IsNullOrWhiteSpace($command.Text)) {
        throw "Configurer une commande de demarrage."
    }

    $answer = [Windows.Forms.MessageBox]::Show(
        "Executer cette commande dans $ProjectPath ?`n`n$($command.Text)",
        "Lapinou - Demarrage",
        "YesNo",
        "Warning"
    )

    if ($answer -ne 'Yes') {
        return
    }

    Save-ServerSettings

    $stamp = Get-Date -Format yyyyMMdd-HHmmssfff
    $stdout = Join-Path $root "$stamp-sortie.log"
    $stderr = Join-Path $root "$stamp-erreurs.log"

    $encoded = [Convert]::ToBase64String(
        [Text.Encoding]::Unicode.GetBytes($command.Text)
    )

    # Redirect from inside the child, avoiding unread pipes on long-lived servers.
    $wrapper='$out=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String("'+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($stdout))+'"));'+
        '$err=[Text.Encoding]::Unicode.GetString([Convert]::FromBase64String("'+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($stderr))+'"));'+
        '& ([scriptblock]::Create([Text.Encoding]::Unicode.GetString([Convert]::FromBase64String("'+$encoded+'")))) 1> $out 2> $err'
    $proc=Start-LapinouChild (Join-Path $PSHOME 'powershell.exe') ('-NoLogo -NoProfile -NonInteractive -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($wrapper))) $ProjectPath

    try {
        @{
            Pid = $proc.Id
            StartTicks = [string]$proc.StartTime.ToUniversalTime().Ticks
            StandardOutput = $stdout
            StandardError = $stderr
        } | ConvertTo-Json |
            Set-Content $stateFile -Encoding UTF8
    } catch {
        throw "Processus termine ou etat non enregistre. Consulter les journaux."
    }

    Refresh-Server
}

function Stop-Server {
    $proc = Get-ServerProcess

    if (!$proc) {
        return $true
    }

    $answer = [Windows.Forms.MessageBox]::Show(
        "Arreter le serveur et ses processus enfants ?",
        "Lapinou",
        "YesNo",
        "Warning"
    )

    if ($answer -ne 'Yes') {
        return $false
    }

    $verified = Get-ServerProcess

    if (!$verified -or $verified.Id -ne $proc.Id) {
        throw "Le processus a change."
    }

    $null = & "$env:SystemRoot\System32\taskkill.exe" `
        /PID $verified.Id /T /F

    if ($LASTEXITCODE -ne 0) {
        throw "Arret impossible."
    }

    Refresh-Server
    return (!(Get-ServerProcess))
}

function New-ServerButton {
    param($text,$x,$y,$width,$color)

    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.Location = [Drawing.Point]::new($x,$y)
    $b.Size = [Drawing.Size]::new($width,50)
    $b.BackColor = $color
    $b.ForeColor = [Drawing.Color]::Black
    $b.UseVisualStyleBackColor = $false
    $b.FlatStyle = 'Flat'
    $b.Font = [Drawing.Font]::new(
        "Segoe UI",11,[Drawing.FontStyle]::Bold
    )
    $window.Controls.Add($b)
    return $b
}

$start = New-ServerButton "DEMARRER" 20 310 230 `
    ([Drawing.Color]::LightGreen)

$start.Add_Click({
    try {
        Start-Server
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$stop = New-ServerButton "ARRETER" 265 310 230 `
    ([Drawing.Color]::Firebrick)

$stop.ForeColor = [Drawing.Color]::White

$stop.Add_Click({
    try {
        $null = Stop-Server
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$restart = New-ServerButton "REDEMARRER" 510 310 230 `
    ([Drawing.Color]::Orange)

$restart.Add_Click({
    try {
        if (Stop-Server) {
            Start-Server
        }
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})

$browser = New-ServerButton "OUVRIR PORTAIL" 20 380 230 `
    ([Drawing.Color]::Gainsboro)

$browser.Add_Click({
    Start-Process "http://localhost:$([int]$port.Value)"
})

$logs = New-ServerButton "JOURNAUX" 265 380 230 `
    ([Drawing.Color]::Gainsboro)

$logs.Add_Click({
    Invoke-Item -LiteralPath $root
})

$save = New-ServerButton "ENREGISTRER" 510 380 230 `
    ([Drawing.Color]::Gainsboro)

$save.Add_Click({
    try {
        Save-ServerSettings
        [void][Windows.Forms.MessageBox]::Show(
            "Configuration enregistree."
        )
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})


$window.ClientSize = [Drawing.Size]::new(760,530)

$reloadButton = New-ServerButton `
    "CONFIGURER LE HOT RELOAD" 20 450 720 `
    ([Drawing.Color]::FromArgb(100,45,160))

$reloadButton.ForeColor = [Drawing.Color]::White

$reloadButton.Add_Click({
    try {
        if (Get-ServerProcess) {
            throw "Arreter le serveur avant configuration."
        }

        $cmr = "$env:USERPROFILE\StudioProjects\Cmr47"

        if ($ProjectPath -eq $cmr) {
            throw "CMR47 utilise son propre moteur Flutter."
        }

        $vite = Join-Path $ProjectPath "node_modules\.bin\vite.cmd"

        if (Test-Path -LiteralPath $vite) {
            $safe = $vite.Replace("'","''")

            $command.Text = "& '$safe' --host 127.0.0.1 --port $([int]$port.Value) --strictPort"

            Save-ServerSettings
            return
        }

        $bs = Join-Path $ProjectPath "node_modules\.bin\browser-sync.cmd"

        if (!(Test-Path -LiteralPath $bs)) {
            $found = Get-Command browser-sync.cmd -ErrorAction SilentlyContinue

            if (!$found) {
                throw "Installer BrowserSync : npm.cmd install -g browser-sync"
            }

            $bs = $found.Source
        }

        $dialog = New-Object Windows.Forms.FolderBrowserDialog

        try {
            $dialog.Description = "Choisir uniquement le dossier public du portail"
            $dialog.SelectedPath = $ProjectPath

            if ($dialog.ShowDialog() -ne 'OK') {
                return
            }

            $root = $dialog.SelectedPath

            if (!(Test-Path (Join-Path $root "index.html"))) {
                throw "index.html introuvable."
            }

            $safeRoot = $root.Replace("'","''")
            $safeBS = $bs.Replace("'","''")
            $watch = $root.Replace('\','/').Replace("'","''") + '/**/*.{html,css,js,json}'

            $command.Text = "& '$safeBS' start --server '$safeRoot' --files '$watch' --listen 127.0.0.1 --port $([int]$port.Value) --no-ui --no-open --no-online --no-ghost-mode"

            Save-ServerSettings

        } finally {
            $dialog.Dispose()
        }

    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message,
            "Lapinou - Hot reload"
        )
    }
})

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({ Refresh-Server })

Refresh-Server
$timer.Start()

try {
    Start-LapinouWindowThemes $window
    [Windows.Forms.Application]::Run($window)
} finally {
    $timer.Stop()
    $timer.Dispose()
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
