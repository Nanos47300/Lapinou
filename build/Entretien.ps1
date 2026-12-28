# Automatic, archive-only retention for a successfully switched local bridge.
# No user workspaces, mission data or arbitrary backup folders are ever touched.
function Assert-LapinouRetentionDirectory([string]$path) {
    if (!(Test-Path -LiteralPath $path -PathType Container)) {
        throw "Dossier de conservation absent."
    }
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw "Redirection de dossier interdite."
    }
}

function Test-LapinouRetentionEngine([string]$directory,[string]$revision) {
    try {
        Assert-LapinouRetentionDirectory $directory
        $name = Split-Path $directory -Leaf
        if ($revision -cnotmatch '^[a-f0-9]{40}$' -or
            $name -cnotmatch ('^4\.12(?:\.\d+)?-' + $revision.Substring(0,12) + '$')) {
            return $false
        }
        $manifestPath = Join-Path $directory 'manifest.json'
        if (!(Test-Path -LiteralPath $manifestPath -PathType Leaf)) { return $false }
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($manifest.commit -cne $revision -or
            $manifest.component -ne 'Lapinou-Moteur' -or
            @($manifest.files).Count -lt 1) { return $false }
        $seen = @{}
        foreach ($entry in $manifest.files) {
            $relative = [string]$entry.path
            if ($relative -cnotmatch '^bridge/[A-Za-z0-9_]+\.py$' -or
                $seen.ContainsKey($relative)) { return $false }
            $seen[$relative] = $true
            $file = Join-Path $directory $relative
            if (!(Test-Path -LiteralPath $file -PathType Leaf)) { return $false }
            $item = Get-Item -LiteralPath $file -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                $item.Length -ne [long]$entry.bytes -or
                (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -cne
                    [string]$entry.sha256) { return $false }
        }
        return $true
    } catch { return $false }
}

function Test-LapinouRetentionBackup([string]$directory) {
    try {
        Assert-LapinouRetentionDirectory $directory
        $verified = Join-Path $directory 'verified.json'
        if (!(Test-Path -LiteralPath $verified -PathType Leaf)) { return $false }
        $map = Get-Content -LiteralPath $verified -Raw -ErrorAction Stop | ConvertFrom-Json
        $names = @($map.PSObject.Properties.Name)
        $entries = @(Get-ChildItem -LiteralPath $directory -Force)
        if (!$names.Count -or $entries.Count -ne $names.Count + 1) { return $false }
        foreach ($file in $entries) {
            if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                return $false
            }
            if ($file.Name -ne 'verified.json' -and (
                $file.Name -notin $names -or
                (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash -cne
                    [string]$map.($file.Name)
            )) { return $false }
        }
        return $true
    } catch { return $false }
}

function Invoke-LapinouRetention {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [Parameter(Mandatory=$true)]$BridgePlan,
        [Parameter(Mandatory=$true)][string]$Engine,
        [Parameter(Mandatory=$true)][string]$Revision,
        [switch]$Simulation
    )
    # A bridge update must have already passed its first waiting cycle.
    if ($BridgePlan.Offline -or $env:LAPINOU_TEST_ID) { return }
    $versions = Join-Path $Root 'Moteur\Versions'
    $switches = Join-Path $Root 'Moteur\Bascules'
    $backups = Join-Path $Root 'Sauvegardes'
    foreach ($path in @($Root,$versions,$switches,$backups)) {
        Assert-LapinouRetentionDirectory $path
    }
    $oldEngine = [string]$BridgePlan.Old.WorkingDirectory
    $oldSwitch = [string]$BridgePlan.Previous
    $newSwitch = [string]$BridgePlan.Folder
    $enginePrefix = [IO.Path]::GetFullPath($versions).TrimEnd('\') + '\'
    $switchPrefix = [IO.Path]::GetFullPath($switches).TrimEnd('\') + '\'
    foreach ($candidate in @($Engine,$oldEngine)) {
        if (![IO.Path]::GetFullPath($candidate).StartsWith(
            $enginePrefix,[StringComparison]::OrdinalIgnoreCase) -or
            (Split-Path $candidate -Parent).TrimEnd('\') -ine $versions.TrimEnd('\')) {
            throw 'Moteur hors repertoire gere.'
        }
    }
    foreach ($candidate in @($newSwitch,$oldSwitch)) {
        if (![IO.Path]::GetFullPath($candidate).StartsWith(
            $switchPrefix,[StringComparison]::OrdinalIgnoreCase) -or
            (Split-Path $candidate -Parent).TrimEnd('\') -ine $switches.TrimEnd('\')) {
            throw 'Bascule hors repertoire gere.'
        }
    }
    if ($Engine -ieq $oldEngine -or $newSwitch -ieq $oldSwitch) {
        throw 'Ancien moteur ou ancienne bascule indistingable.'
    }
    Assert-LapinouRetentionDirectory $newSwitch
    Assert-LapinouRetentionDirectory $oldSwitch
    $oldBoot = Get-Content -LiteralPath (Join-Path $oldSwitch 'boot.json') -Raw | ConvertFrom-Json
    $boot = Get-Content -LiteralPath (Join-Path $newSwitch 'boot.json') -Raw | ConvertFrom-Json
    $state = Get-Content -LiteralPath (Join-Path $Root 'bridge-test\status.json') -Raw | ConvertFrom-Json
    $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($boot.commit -cne $Revision -or
        [IO.File]::ReadAllText((Join-Path $newSwitch 'active')).Trim() -cne $Revision -or
        [IO.File]::ReadAllText((Join-Path $oldSwitch 'active')).Trim() -cne $oldBoot.commit -or
        $state.pid -ne $boot.pid -or
        $state.phase -ne 'waiting' -or $state.error -or
        $stamp - [double]$state.updated_at -gt 20 -or
        $stamp - [double]$state.updated_at -lt -2) {
        throw 'Premier cycle du nouveau moteur non valide.'
    }
    if (!(Test-LapinouRetentionEngine $Engine $Revision) -or
        !(Test-LapinouRetentionEngine $oldEngine ([string]$oldBoot.commit))) {
        throw 'Moteur actuel ou moteur de secours non verifie.'
    }
    $task = Get-ScheduledTask -TaskPath '\' -TaskName 'Lapinou-Passerelle'
    $entry = Join-Path $newSwitch 'demarrer412.py'
    if ($task.State -ne 'Running' -or @($task.Actions).Count -ne 1 -or
        $task.Actions[0].WorkingDirectory -ine $Engine -or
        $task.Actions[0].Arguments -cne ('-I -B "'+$entry+'"')) {
        throw 'Cible du planificateur non conforme.'
    }
    $rollback = [xml](Get-Content -LiteralPath (Join-Path $newSwitch 'avant.xml') -Raw)
    $oldEntry = Join-Path $oldSwitch 'demarrer412.py'
    if ($rollback.Task.Actions.Exec.WorkingDirectory -ine $oldEngine -or
        $rollback.Task.Actions.Exec.Arguments -cne ('-I -B "'+$oldEntry+'"')) {
        throw 'Configuration de retour arriere incoherente.'
    }
    if (!(Test-Path -LiteralPath (Join-Path $oldSwitch 'avant.xml') -PathType Leaf)) {
        throw 'Sauvegarde precedente manquante.'
    }

    $keepVersions = @((Split-Path $Engine -Leaf),(Split-Path $oldEngine -Leaf))
    $keepSwitches = @((Split-Path $newSwitch -Leaf),(Split-Path $oldSwitch -Leaf))
    $candidates = @()
    foreach ($directory in @(Get-ChildItem -LiteralPath $versions -Directory -Force)) {
        if ($directory.Name -notin $keepVersions -and
            $directory.Name -cmatch '^4\.12(?:\.\d+)?-[a-f0-9]{12}$' -and
            !($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            $candidates += [PSCustomObject]@{ Type='Versions'; Item=$directory }
        }
    }
    foreach ($directory in @(Get-ChildItem -LiteralPath $switches -Directory -Force)) {
        if ($directory.Name -notin $keepSwitches -and
            $directory.Name -cmatch '^[a-f0-9]{32}$' -and
            !($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
            (Test-Path -LiteralPath (Join-Path $directory.FullName 'avant.xml') -PathType Leaf)) {
            $candidates += [PSCustomObject]@{ Type='Bascules'; Item=$directory }
        }
    }
    $valid = @(Get-ChildItem -LiteralPath $backups -Directory -Force |
        Where-Object { $_.Name -cmatch '^Valide-\d{17}-[a-f0-9]{8}$' -and
            (Test-LapinouRetentionBackup $_.FullName) } |
        Sort-Object Name -Descending)
    foreach ($directory in @($valid | Select-Object -Skip 3)) {
        $candidates += [PSCustomObject]@{ Type='Sauvegardes'; Item=$directory }
    }
    if ($Simulation) {
        return $candidates | ForEach-Object {
            [PSCustomObject]@{Type=$_.Type;Dossier=$_.Item.FullName}
        }
    }
    $archive = Join-Path $Root ('Archives\Auto-'+(Get-Date -Format 'yyyyMMdd-HHmmssfff')+
        '-'+[guid]::NewGuid().ToString('N').Substring(0,8))
    $moved = @()
    try {
        if ($candidates.Count) {
            $null = New-Item -ItemType Directory -Path $archive -Force
            foreach ($candidate in $candidates) {
                $destination = Join-Path (Join-Path $archive $candidate.Type) $candidate.Item.Name
                $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
                if (Test-Path -LiteralPath $destination) { throw 'Conflit de destination.' }
                Move-Item -LiteralPath $candidate.Item.FullName -Destination $destination -ErrorAction Stop
                $moved += [PSCustomObject]@{Source=$candidate.Item.FullName;Destination=$destination}
            }
        }
        $result = [ordered]@{
            timestamp=(Get-Date).ToUniversalTime().ToString('o')
            status='archived'
            active_engine=(Split-Path $Engine -Leaf)
            recovery_engine=(Split-Path $oldEngine -Leaf)
            archived_count=$moved.Count
            archived_versions=@($candidates | Where-Object Type -eq 'Versions').Count
            archived_switches=@($candidates | Where-Object Type -eq 'Bascules').Count
            archived_backups=@($candidates | Where-Object Type -eq 'Sauvegardes').Count
            archive=if($moved.Count){$archive}else{''}
            deleted_count=0
        }
        $statusFile = Join-Path $Root 'entretien.json'
        $tmp = $statusFile+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
        try {
            [IO.File]::WriteAllText($tmp,($result | ConvertTo-Json -Depth 4),
                [Text.UTF8Encoding]::new($false))
            if (Test-Path -LiteralPath $statusFile) {
                [IO.File]::Replace($tmp,$statusFile,[Management.Automation.Language.NullString]::Value)
            } else {
                [IO.File]::Move($tmp,$statusFile)
            }
        } finally {
            if (Test-Path -LiteralPath $tmp) { [IO.File]::Delete($tmp) }
        }
        return [PSCustomObject]$result
    } catch {
        # Restore the original layout on a failed move or status write.
        foreach ($entry in @($moved | Sort-Object { $_.Destination.Length } -Descending)) {
            if (Test-Path -LiteralPath $entry.Destination) {
                Move-Item -LiteralPath $entry.Destination -Destination $entry.Source -ErrorAction Stop
            }
        }
        throw
    }
}
