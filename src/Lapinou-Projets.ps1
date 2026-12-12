param([switch]$Smoke)
. "$PSScriptRoot\Lapinou-Processus.ps1"
$created=$false
$guard=[Threading.Mutex]::new($true,(Get-LapinouObjectName 'LapinouProjets'),[ref]$created)
if(!$created){$guard.Dispose();return}
try {
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$ErrorActionPreference = 'Stop'
$folder = "$env:LOCALAPPDATA\Lapinou"
$registry = Join-Path $folder "projets.json"

if (Test-Path $registry) {
    $script:projects = @([IO.File]::ReadAllText($registry) | ConvertFrom-Json | ForEach-Object {$_})
} else {
    $script:projects = @(
        [PSCustomObject]@{
            Name = "CMR47"
            Path = "$env:USERPROFILE\StudioProjects\Cmr47"
        }
    )
}

function Save-Projects {
    $json = ConvertTo-Json -InputObject @($script:projects) -Depth 10

    if (Test-Path $registry) {
        Copy-Item $registry "$registry.backup" -Force
    }

    [IO.File]::WriteAllText(
        $registry,
        $json,
        [Text.UTF8Encoding]::new($false)
    )
}

$window = New-Object Windows.Forms.Form
$window.Text = "Lapinou V4.7 - Gestion des projets"
$window.ClientSize = [Drawing.Size]::new(860,480)
$window.StartPosition = 'CenterScreen'
$window.BackColor = [Drawing.Color]::FromArgb(24,27,34)
$window.FormBorderStyle = 'FixedDialog'
$window.MaximizeBox = $false

$title = New-Object Windows.Forms.Label
$title.Text = "MES PROJETS"
$title.Font = [Drawing.Font]::new("Segoe UI",22)
$title.ForeColor = [Drawing.Color]::Orange
$title.Location = [Drawing.Point]::new(20,15)
$title.AutoSize = $true
$window.Controls.Add($title)

$list = New-Object Windows.Forms.ListBox
$list.Location = [Drawing.Point]::new(20,75)
$list.Size = [Drawing.Size]::new(255,320)
$list.BackColor = [Drawing.Color]::FromArgb(35,40,49)
$list.ForeColor = [Drawing.Color]::White
$list.Font = [Drawing.Font]::new("Segoe UI",12)
$window.Controls.Add($list)

$info = New-Object Windows.Forms.TextBox
$info.Location = [Drawing.Point]::new(295,75)
$info.Size = [Drawing.Size]::new(545,320)
$info.Multiline = $true
$info.ReadOnly = $true
$info.ScrollBars = 'Vertical'
$info.BackColor = [Drawing.Color]::FromArgb(35,40,49)
$info.ForeColor = [Drawing.Color]::White
$info.Font = [Drawing.Font]::new("Consolas",10)
$window.Controls.Add($info)

function Get-SelectedProject {
    if ($list.SelectedIndex -ge 0) {
        return $script:projects[$list.SelectedIndex]
    }
}

function Refresh-Project {
    $p = Get-SelectedProject

    if (!$p) {
        $info.Text = "Selectionner un projet."
        return
    }

    $lines = @(
        "PROJET : $($p.Name)"
        "Dossier : $($p.Path)"
        ""
    )

    if (!(Test-Path -LiteralPath $p.Path -PathType Container)) {
        $info.Lines = [string[]]($lines + "Dossier introuvable.")
        return
    }

    if (Test-Path "$($p.Path)\pubspec.yaml") {
        $lines += "Type : Flutter"
        $lines += Get-Content "$($p.Path)\pubspec.yaml" |
            Where-Object { $_ -match '^version:' }
    }

    if (Test-Path "$($p.Path)\package.json") {
        $lines += "Type : JavaScript / Node.js"
        try {
            $pkg = Get-Content "$($p.Path)\package.json" -Raw |
                ConvertFrom-Json
            $lines += "Version : $($pkg.version)"
        } catch {
            $lines += "package.json non lisible."
        }
    }

    if (Test-Path "$($p.Path)\firebase.json") {
        $lines += "Firebase : configuration presente"
    }

    if (Test-Path "$($p.Path)\index.html") {
        $lines += "Portail HTML : present"
    }

    $lines += ""

    if (Test-Path "$($p.Path)\.git") {
        try {
            $lines += "=== GIT ==="
            $git=(Get-Command git.exe -CommandType Application | Select-Object -First 1).Source
            $prefix='--no-optional-locks -C "'+$p.Path+'" '
            $lines+=@(Invoke-LapinouTool $git ($prefix+'status --short --branch'))
            $lines+=''
            $lines+=@(Invoke-LapinouTool $git ($prefix+'log -1 --oneline'))
        } catch {
            $lines += $_.Exception.Message
        }
    } else {
        $lines += "Aucun depot Git detecte a la racine."
    }

    $info.Lines = [string[]]$lines
}

function Refresh-Projects {
    $list.Items.Clear()

    foreach ($p in $script:projects) {
        [void]$list.Items.Add($p.Name)
    }

    if ($list.Items.Count -gt 0) {
        $list.SelectedIndex = 0
    }
}

function New-ProjectButton {
    param($text,$x,$width,$color)

    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.Location = [Drawing.Point]::new($x,415)
    $b.Size = [Drawing.Size]::new($width,42)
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

$add = New-ProjectButton "Ajouter un projet" 20 200 ([Drawing.Color]::Orange)

$add.Add_Click({
    $dialog = New-Object Windows.Forms.FolderBrowserDialog

    try {
        $dialog.Description = "Choisir le dossier du projet"

        if ($dialog.ShowDialog() -eq 'OK') {
            $path = $dialog.SelectedPath

            if (@($script:projects | Where-Object {
                $_.Path -eq $path
            }).Count -gt 0) {
                [void][Windows.Forms.MessageBox]::Show(
                    "Ce projet existe deja."
                )
                return
            }

            $script:projects += [PSCustomObject]@{
                Name = Split-Path $path -Leaf
                Path = $path
            }

            Save-Projects
            Refresh-Projects
            $list.SelectedIndex = $list.Items.Count - 1
        }
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    } finally {
        $dialog.Dispose()
    }
})

$open = New-ProjectButton "Ouvrir dossier" 235 185 ([Drawing.Color]::Gainsboro)

$open.Add_Click({
    $p = Get-SelectedProject
    if ($p -and (Test-Path -LiteralPath $p.Path)) {
        Invoke-Item -LiteralPath $p.Path
    }
})

$terminal = New-ProjectButton "Terminal" 435 185 ([Drawing.Color]::Gainsboro)

$terminal.Add_Click({
    $p = Get-SelectedProject
    if ($p -and (Test-Path -LiteralPath $p.Path)) {
        Start-Process powershell.exe `
            -ArgumentList "-NoLogo -NoProfile" `
            -WorkingDirectory $p.Path
    }
})

$refresh = New-ProjectButton "Actualiser" 635 205 ([Drawing.Color]::Gainsboro)
$refresh.Add_Click({ Refresh-Project })


$window.ClientSize = [Drawing.Size]::new(860,540)

function Edit-ProjectCommand {
    param([switch]$Execute,[string]$Category)

    $p = Get-SelectedProject

    if (!$p) {
        return
    }

    if ($p.Name -eq "CMR47") {
        [void][Windows.Forms.MessageBox]::Show(
            "Utiliser les commandes CMR47 du tableau de bord principal."
        )
        return
    }

    if (!(Test-Path -LiteralPath $p.Path -PathType Container)) {
        [void][Windows.Forms.MessageBox]::Show(
            "Dossier du projet introuvable."
        )
        return
    }

    $dialog = New-Object Windows.Forms.Form
    $dialog.Text = "Commandes - $($p.Name)"
    $dialog.ClientSize = [Drawing.Size]::new(630,280)
    $dialog.StartPosition = 'CenterParent'
    $dialog.BackColor = [Drawing.Color]::FromArgb(24,27,34)
    $dialog.ForeColor = [Drawing.Color]::White

    $label = New-Object Windows.Forms.Label
    $label.Text = "Choisir une commande"
    $label.Location = [Drawing.Point]::new(20,15)
    $label.AutoSize = $true
    $dialog.Controls.Add($label)

    $type = New-Object Windows.Forms.ComboBox
    $type.Location = [Drawing.Point]::new(20,40)
    $type.Size = [Drawing.Size]::new(590,30)
    $type.DropDownStyle = 'DropDownList'

    foreach ($name in @(
        "Developpement",
        "Tests",
        "Compilation",
        "Publication",
        "Commande libre"
    )) {
        [void]$type.Items.Add($name)
    }

    $dialog.Controls.Add($type)

    $command = New-Object Windows.Forms.TextBox
    $command.Location = [Drawing.Point]::new(20,90)
    $command.Size = [Drawing.Size]::new(590,110)
    $command.Multiline = $true
    $command.ScrollBars = 'Vertical'
    $command.Font = [Drawing.Font]::new("Consolas",11)
    $command.ReadOnly = $Execute.IsPresent
    $dialog.Controls.Add($command)

    $type.Add_SelectedIndexChanged({
        $key = [string]$type.SelectedItem
        $command.Text = ""

        if ($p.PSObject.Properties['Commands'] -and $p.Commands) {
            $entry = $p.Commands.PSObject.Properties[$key]

            if ($entry) {
                $command.Text = [string]$entry.Value
            }
        }
    })

    $button = New-Object Windows.Forms.Button

    if ($Execute) {
        $button.Text = "EXECUTER"
    } else {
        $button.Text = "ENREGISTRER"
    }

    $button.Location = [Drawing.Point]::new(20,220)
    $button.Size = [Drawing.Size]::new(280,40)
    $button.BackColor = [Drawing.Color]::Orange
    $button.ForeColor = [Drawing.Color]::Black
    $button.UseVisualStyleBackColor = $false
    $button.Font = [Drawing.Font]::new(
        "Segoe UI",12,[Drawing.FontStyle]::Bold
    )

    $button.Add_Click({
        try {
            $key = [string]$type.SelectedItem
            $value = $command.Text

            if ($Execute) {
                if ([string]::IsNullOrWhiteSpace($value)) {
                    throw "Aucune commande configuree."
                }

                $answer = [Windows.Forms.MessageBox]::Show(
                    "Executer cette commande ?`n`nProjet : $($p.Name)`nDossier : $($p.Path)`n`n$value",
                    "Confirmation Lapinou",
                    "YesNo",
                    "Warning"
                )

                if ($answer -ne 'Yes') {
                    return
                }

                                if ($key -eq "Publication") {

                    $payload = [Convert]::ToBase64String(
                        [Text.Encoding]::Unicode.GetBytes($value)
                    )

                    $wrapper = @"
`$ErrorActionPreference = 'Stop'

try {
    Write-Host "=== CONTROLE AVANT PUBLICATION ===" -ForegroundColor Cyan

    `$root = git rev-parse --show-toplevel

    if (`$LASTEXITCODE -ne 0) {
        throw "Depot Git introuvable."
    }

    `$rootPath = (Resolve-Path -LiteralPath `$root).Path
    `$currentPath = (Get-Location).Path

    if (`$rootPath -ne `$currentPath) {
        throw "Selectionner la racine du depot."
    }

    `$branch = git branch --show-current

    if (`$LASTEXITCODE -ne 0 -or `$branch -notin @('main','master')) {
        throw "Publication refusee : branche non officielle."
    }

    `$changes = @(git status --porcelain)

    if (`$LASTEXITCODE -ne 0 -or `$changes.Count -gt 0) {
        throw "Publication refusee : modifications locales."
    }

    `$refspec = "refs/heads/`${branch}:refs/remotes/origin/`$branch"
    git fetch origin `$refspec

    if (`$LASTEXITCODE -ne 0) {
        throw "Recuperation GitHub impossible."
    }

    `$local = git rev-parse HEAD

    if (`$LASTEXITCODE -ne 0) {
        throw "Commit local introuvable."
    }

    `$remote = git rev-parse "origin/`$branch"

    if (`$LASTEXITCODE -ne 0 -or `$local -ne `$remote) {
        throw "Publication refusee : depot non synchronise."
    }

    Write-Host "CONTROLES GIT OK" -ForegroundColor Green

    `$text = [Text.Encoding]::Unicode.GetString(
        [Convert]::FromBase64String('$payload')
    )

    Write-Host "`$text" -ForegroundColor Yellow

    if ((Read-Host "Ecrire PUBLIER pour confirmer") -cne "PUBLIER") {
        Write-Host "Publication annulee."
        return
    }

    `$changes = @(git status --porcelain)

    if (`$LASTEXITCODE -ne 0 -or `$changes.Count -gt 0) {
        throw "Le depot a change. Publication annulee."
    }

    `$LASTEXITCODE = 0
    & ([scriptblock]::Create(`$text))

    if (`$LASTEXITCODE -ne 0) {
        throw "La commande a retourne une erreur."
    }

    Write-Host "Commande terminee. Verifier le resultat." -ForegroundColor Cyan

} catch {
    Write-Host `$_.Exception.Message -ForegroundColor Red
}
"@

                    $value = $wrapper
                }

$encoded = [Convert]::ToBase64String(
                    [Text.Encoding]::Unicode.GetBytes($value)
                )

                Start-Process powershell.exe `
                    -WorkingDirectory $p.Path `
                    -ArgumentList (
                        "-NoLogo -NoProfile -NoExit -EncodedCommand $encoded"
                    )
            } else {
                if (!$p.PSObject.Properties['Commands']) {
                    $p | Add-Member -NotePropertyName Commands `
                        -NotePropertyValue ([PSCustomObject]@{})
                }

                if (!$p.Commands) {
                    $p.Commands = [PSCustomObject]@{}
                }

                $p.Commands | Add-Member `
                    -NotePropertyName $key `
                    -NotePropertyValue $value -Force

                Save-Projects

                [void][Windows.Forms.MessageBox]::Show(
                    "Commande enregistree."
                )
            }

            $dialog.Close()

        } catch {
            [void][Windows.Forms.MessageBox]::Show(
                $_.Exception.Message
            )
        }
    })

    $dialog.Controls.Add($button)

    if ($Category -and $type.Items.Contains($Category)) {
    $type.SelectedItem = $Category
    $type.Enabled = $false
} else {
    $type.SelectedIndex = 0
}

    try {
        [void]$dialog.ShowDialog($window)
    } finally {
        $dialog.Dispose()
    }
}

$configure = New-ProjectButton `
    "Configurer les commandes" 20 400 `
    ([Drawing.Color]::Orange)

$configure.Location = [Drawing.Point]::new(20,475)

$configure.Add_Click({
    Edit-ProjectCommand
})

$execute = New-ProjectButton `
    "Executer une commande" 440 400 `
    ([Drawing.Color]::Gainsboro)

$execute.Location = [Drawing.Point]::new(440,475)

$execute.Add_Click({
    Edit-ProjectCommand -Execute
})


$window.ClientSize = [Drawing.Size]::new(860,600)

$actionsButton = New-ProjectButton `
    "SURVEILLER GITHUB ACTIONS" 20 820 `
    ([Drawing.Color]::Orange)

$actionsButton.Location = [Drawing.Point]::new(20,530)

$actionsButton.Add_Click({
    try {
        $p = Get-SelectedProject
        if (!$p) { return }

        $remote=Invoke-LapinouTool (Get-Command git.exe -CommandType Application | Select-Object -First 1).Source ('-C "{0}" remote get-url origin' -f $p.Path)

        if ($remote -notmatch '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+?)(?:\.git)?/?$') {
            throw "Depot GitHub non reconnu."
        }

        $repo = $Matches[1]
        $path = "$env:LOCALAPPDATA\Lapinou\Lapinou-Actions.ps1"

        (Start-LapinouScript $path ('-Repo "{0}"' -f $repo)).Dispose()
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})


$window.ClientSize = [Drawing.Size]::new(860,660)

$serverButton = New-ProjectButton `
    "GERER LE SERVEUR LOCAL" 20 820 `
    ([Drawing.Color]::LightGreen)

$serverButton.Location = [Drawing.Point]::new(20,590)

$serverButton.Add_Click({
    try {
        $p = Get-SelectedProject
        if (!$p) { return }

        if (!(Test-Path -LiteralPath $p.Path -PathType Container)) {
            throw "Dossier projet introuvable."
        }

        $path = "$env:LOCALAPPDATA\Lapinou\Lapinou-Serveurs.ps1"

        (Start-LapinouScript $path ('-ProjectPath "{0}"' -f $p.Path)).Dispose()
    } catch {
        [void][Windows.Forms.MessageBox]::Show(
            $_.Exception.Message
        )
    }
})


$window.ClientSize = [Drawing.Size]::new(860,720)

$compileButton = New-ProjectButton `
    "COMPILER LE PROJET" 20 400 `
    ([Drawing.Color]::FromArgb(20,95,170))

$compileButton.ForeColor = [Drawing.Color]::White
$compileButton.Location = [Drawing.Point]::new(20,650)

$compileButton.Add_Click({
    Edit-ProjectCommand -Execute -Category "Compilation"
})

$publishButton = New-ProjectButton `
    "PUBLIER LE PROJET" 440 400 `
    ([Drawing.Color]::Orange)

$publishButton.Location = [Drawing.Point]::new(440,650)

$publishButton.Add_Click({
    Edit-ProjectCommand -Execute -Category "Publication"
})

$list.Add_SelectedIndexChanged({ Refresh-Project })

Refresh-Projects
if($Smoke){
    if($list.Items.Count -ne 2 -or $list.Items[1] -ne 'Projet B'){throw 'Liste projets incorrecte'}
    $window.Opacity=0
    $window.ShowInTaskbar=$false
    $window.Add_Shown({$window.Close()})
}
[Windows.Forms.Application]::Run($window)
} catch {Write-LapinouWatchLog ('Mes projets : '+$_.Exception.Message);throw}
finally {$guard.ReleaseMutex();$guard.Dispose()}
