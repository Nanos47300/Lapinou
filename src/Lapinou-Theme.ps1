# Windows PowerShell 5.1. Presentation only, no polling or child processes.
function Get-LapinouDisplayVersion {
    # Use the same version marker as the updater, even in a secondary window.
    $path=Join-Path $PSScriptRoot 'Lapinou-Interface.ps1'
    if([IO.File]::Exists($path)){
        $source=[IO.File]::ReadAllText($path)
        if($source -match '(?m)^\s*\$form\.Text\s*=\s*["'']Lapinou V(\d+\.\d+(?:\.\d+){0,2})\b'){
            return $Matches[1]
        }
    }
    return '?'
}
$script:LapinouDisplayVersion=Get-LapinouDisplayVersion
function New-DeskFont([float]$size,[string]$family='Segoe UI'){
    [Drawing.Font]::new($family,$size,[Drawing.FontStyle]::Regular,[Drawing.GraphicsUnit]::Pixel)
}
function New-DeskLabel($parent,$text,$size,$family='Segoe UI'){
    $l=[Windows.Forms.Label]::new()
    $l.Font=New-DeskFont $size $family
    $l.Text=$text
    $l.TextAlign='MiddleLeft'
    $l.UseMnemonic=$false
    $l.AutoEllipsis=$true
    $parent.Controls.Add($l)
    $l
}
function New-DeskButton {
    $b=[Windows.Forms.Button]::new()
    $form.Controls.Add($b)
    $b
}
function Set-DeskButton($b,$text,$glyph,$role){
    $b.Text=$text
    $b.Font=New-DeskFont 14 'Segoe UI'
    $b.UseVisualStyleBackColor=$false
    $b.FlatStyle='Flat'
    $b.FlatAppearance.BorderSize=1
    $b.Cursor='Hand'
    $b.Tag=@{Role=$role;Glyph=$glyph}
    $b.ImageAlign='MiddleLeft'
    $b.TextAlign='MiddleLeft'
    $b.TextImageRelation='ImageBeforeText'
    $b.Padding=[Windows.Forms.Padding]::new(10,0,0,0)
    $b.TabIndex=$script:desk.Buttons.Count
    [void]$script:desk.Buttons.Add($b)
}
function Set-DeskIcon($b){
    if(!$b.Tag.Glyph){return}
    $old=$b.Image
    $img=[Drawing.Bitmap]::new(30,24)
    $g=[Drawing.Graphics]::FromImage($img)
    $brush=[Drawing.SolidBrush]::new($b.ForeColor)
    $font=New-DeskFont 17 'Segoe MDL2 Assets'
    try {
        $g.TextRenderingHint='AntiAliasGridFit'
        $g.DrawString([string][char]$b.Tag.Glyph,$font,$brush,0,3)
        $b.Image=$img
    }finally{$g.Dispose();$brush.Dispose();$font.Dispose();if($old){$old.Dispose()}}
}

function New-DeskRabbit {
    $img=[Drawing.Bitmap]::new(192,192)
    $g=[Drawing.Graphics]::FromImage($img)
    $g.SmoothingMode='AntiAlias'
    $g.ScaleTransform(3,3)
    $cream=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#FFF4DE'))
    $ink=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#182337'))
    $orange=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#FFAD68'))
    $pink=[Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#F89176'))
    $pen=[Drawing.Pen]::new($ink,1.65)
    $pen.StartCap=$pen.EndCap='Round'
    try{
        $g.FillEllipse($orange,1,6,62,56)
        foreach($side in -1,1){
            $state=$g.Save()
            $g.TranslateTransform(32+8*$side,23)
            $g.RotateTransform($side*17)
            $g.FillEllipse($ink,-8,-24,16,39)
            $g.FillEllipse($cream,-6,-22,12,36)
            $g.FillEllipse($pink,-3,-17,6,26)
            $g.Restore($state)
        }
        $g.FillEllipse($ink,9,21,46,39)
        $g.FillEllipse($cream,11,23,42,35)
        foreach($x in 23,41){
            $g.FillEllipse($ink,$x-2,36,4,6)
            $g.FillEllipse($pink,$x-4,43,8,3)
            $g.FillEllipse($cream,$x-1,37,1.5,1.5)
        }
        $g.FillEllipse($ink,29,42,6,4)
        $g.DrawArc($pen,26,43,6,6,5,150)
        $g.DrawArc($pen,32,43,6,6,25,150)
        $g.DrawLine($pen,7,43,15,44)
        $g.DrawLine($pen,8,49,15,47)
        $g.DrawLine($pen,49,44,57,43)
        $g.DrawLine($pen,49,47,56,49)
    }finally{foreach($o in $g,$cream,$ink,$orange,$pink,$pen){$o.Dispose()}}
    $img
}

# Preserve the exact captions consumed by diagnostics and watchdog logic.
function New-LapinouLight([string]$name){
    $model=[Windows.Forms.Label]::new()
    $model.Name=$name
    $model.Visible=$false
    $form.Controls.Add($model)
    $model
}
function Set-LapinouLight($label,[string]$caption,[string]$level){
    $label.Text=$caption
    $label.Tag=$level
    if($script:desk){Update-DeskLight $label}
}
function Update-DeskLight($label){
    $d=$script:desk
    $card=$d.Cards[$label.Name]
    $value=$d.States[$label.Text]
    if(!$value){$value=$label.Text}
    $card.Value.Text=$value
    $color=$d.Palette[$label.Tag]
    $card.Value.ForeColor=$color
    $card.Dot.ForeColor=$color
    $card.Panel.AccessibleName=$card.Title.Text+' : '+$value
}

# Shared presentation preferences. No external process, network or service.
function Get-LapinouThemeNames { @('Classique','Ocean','Foret','Cyber','Industriel','Lumiere','Carbone','Nuit','Jour') }
function Get-LapinouThemeFile { Join-Path $env:LOCALAPPDATA 'Lapinou\theme.txt' }
function Read-LapinouTheme {
    try {
        $choice=[IO.File]::ReadAllText((Get-LapinouThemeFile)).Trim()
        if($choice -in (Get-LapinouThemeNames)){return $choice}
    } catch {}
    'Classique'
}
function Get-LapinouPalette([string]$mode) {
    $light=$mode -in @('Jour','Lumiere')
    $colors=if($light){
        @{Base='#EDF1F6';Panel='#FFFFFF';Ink='#192940';Soft='#52647A';Line='#CFD9E4';OK='#04745E';OFF='#B42F47';UNKNOWN='#955100';NEUTRAL='#586B80';Accent='#A64709';Tint='#FFEAD7';Hover='#DEE7F1';Danger='#FFE9EC';Rail='#E0E7EF';White='#192940';Gray='#52647A';Orange='#F4B47D';Nav='#CCD8E6';OnAccent='#192940'}
    } else {
        @{Base='#101826';Panel='#1B293D';Ink='#F5F7FC';Soft='#B4C4D8';Line='#304058';OK='#62E4B7';OFF='#FF909B';UNKNOWN='#FFC170';NEUTRAL='#ADC0D9';Accent='#FFB170';Tint='#402F2A';Hover='#304560';Danger='#412936';Rail='#0C1320';White='#F6F8FD';Gray='#A8BAD2';Orange='#FFAE6B';Nav='#223249';OnAccent='#101826'}
    }
    $variant=switch($mode){
        'Classique'   {@('#1A1D23','#272D37','#14171C','#3B4656','#F2A34B','#463226','#343E4D')}
        'Ocean'       {@('#102532','#193747','#0A1B27','#345565','#67E8E2','#20494D','#254B5D')}
        'Foret'       {@('#14251E','#22382D','#0D1D16','#395346','#92E5A9','#294B35','#304E3D')}
        'Cyber'       {@('#20182F','#312540','#160F23','#514063','#D4AEFF','#4B335F','#49395D')}
        'Industriel'  {@('#24282C','#343A40','#191D21','#535E67','#FFC078','#58412D','#47515B')}
        'Carbone'     {@('#141414','#252525','#0B0B0B','#454545','#D7DCE2','#383838','#363636')}
        'Lumiere'     {@('#F7F5F1','#FFFFFF','#E9E5DD','#CCC5B9','#86521B','#F4E8D8','#D9D3CA')}
    }
    if($variant){
        $keys=@('Base','Panel','Rail','Line','Accent','Tint','Hover')
        for($i=0;$i -lt $keys.Count;$i++){$colors[$keys[$i]]=$variant[$i]}
        $colors.Nav=$colors.Hover
        $colors.Orange=if($light){'#EBC69E'}else{$colors.Accent}
    }
    $p=@{}
    foreach($key in $colors.Keys){$p[$key]=[Drawing.ColorTranslator]::FromHtml($colors[$key])}
    $p
}
function Set-LapinouThemePreference([string]$mode){
    if($mode -notin (Get-LapinouThemeNames)){throw 'Theme inconnu'}
    $file=Get-LapinouThemeFile
    $temp=$file+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
    $backup=$temp+'.bak'
    try {
        [IO.File]::WriteAllText($temp,$mode)
        if([IO.File]::Exists($file)){[IO.File]::Replace($temp,$file,$backup)}
        else{[IO.File]::Move($temp,$file)}
    }finally{
        foreach($path in $temp,$backup){if([IO.File]::Exists($path)){[IO.File]::Delete($path)}}
    }
}
function Get-LapinouThemeRole($control){
    $text=([string]$control.Text).Trim()
    if($text -match '^(Arreter|Arr\u00eater|Retirer|Supprimer|Effacer|Annuler une publication)'){return 'Stop'}
    if($text -match '^(Demarrer|D\u00e9marrer|Ajouter|Enregistrer|Appliquer|Publier|Installer|Valider)'){return 'Primary'}
    'Normal'
}
function Set-LapinouControlTheme($control,$p){
    if($control.IsDisposed){return}
    if($control -is [Windows.Forms.Form]){
        $control.BackColor=$p.Base;$control.ForeColor=$p.Ink
        $control.Text=$control.Text -replace '(?i)^Lapinou(?= -)',"Lapinou V$script:LapinouDisplayVersion"
    }elseif($control -is [Windows.Forms.Button]){
        $control.UseVisualStyleBackColor=$false
        $control.FlatStyle='Flat'
        $control.FlatAppearance.BorderSize=1
        $control.FlatAppearance.BorderColor=$p.Line
        $control.FlatAppearance.MouseOverBackColor=$p.Hover
        $control.FlatAppearance.MouseDownBackColor=$p.Line
        switch(Get-LapinouThemeRole $control){
            'Primary' {$control.BackColor=$p.Orange;$control.ForeColor=$p.OnAccent}
            'Stop' {$control.BackColor=$p.Danger;$control.ForeColor=$p.OFF}
            default {$control.BackColor=$p.Panel;$control.ForeColor=$p.Ink}
        }
    }elseif($control -is [Windows.Forms.Label]){
        # Keep explicit diagnostic/status backgrounds and their contrast.
        if($control.BackColor.Name -notin @('Firebrick','ForestGreen','DarkOrange','DarkGreen','Red','Green','Orange','OrangeRed')){
            $control.ForeColor=if($control.Font.SizeInPoints -ge 16){$p.Accent}else{$p.Ink}
        }
    }elseif($control -is [Windows.Forms.TextBoxBase] -or $control -is [Windows.Forms.ListControl] -or $control -is [Windows.Forms.ListView] -or $control -is [Windows.Forms.TreeView] -or $control -is [Windows.Forms.NumericUpDown]){
        $control.BackColor=$p.Panel;$control.ForeColor=$p.Ink
    }elseif($control -is [Windows.Forms.DataGridView]){
        $control.BackgroundColor=$p.Panel;$control.GridColor=$p.Line
        $control.EnableHeadersVisualStyles=$false
        foreach($style in @($control.DefaultCellStyle,$control.ColumnHeadersDefaultCellStyle,$control.RowHeadersDefaultCellStyle)){
            $style.BackColor=$p.Panel;$style.ForeColor=$p.Ink
            $style.SelectionBackColor=$p.Hover;$style.SelectionForeColor=$p.Ink
        }
    }elseif($control -is [Windows.Forms.Panel] -or $control -is [Windows.Forms.GroupBox] -or $control -is [Windows.Forms.TabPage] -or $control -is [Windows.Forms.TabControl] -or $control -is [Windows.Forms.CheckBox] -or $control -is [Windows.Forms.RadioButton]){
        $control.BackColor=$p.Base;$control.ForeColor=$p.Ink
    }
    foreach($child in $control.Controls){Set-LapinouControlTheme $child $p}
}
function Apply-LapinouWindowTheme($window,[string]$mode=(Read-LapinouTheme)){
    Set-LapinouControlTheme $window (Get-LapinouPalette $mode)
}
function Start-LapinouWindowThemes($owner,[bool]$dashboard=$false){
    if($script:lapinouThemeTimer){return}
    $script:lapinouThemeOwner=$owner
    $script:lapinouThemeDashboard=$dashboard
    $script:lapinouThemeApplied=@{}
    $script:lapinouThemeLast=''
    $script:lapinouThemeTimer=[Windows.Forms.Timer]::new()
    $script:lapinouThemeTimer.Interval=1000
    $script:lapinouThemeTimer.Add_Tick({
        try {
            $mode=Read-LapinouTheme
            if($script:lapinouThemeDashboard -and $script:desk.Mode -ne $mode){Set-DeskMode $mode}
            $open=@([Windows.Forms.Application]::OpenForms)
            $alive=@{}
            foreach($window in $open){
                if(!$window -or $window.IsDisposed -or ($script:lapinouThemeDashboard -and [object]::ReferenceEquals($window,$script:lapinouThemeOwner))){continue}
                if($script:lapinouThemeApplied[$window] -ne $mode){Apply-LapinouWindowTheme $window $mode}
                $alive[$window]=$mode
            }
            $script:lapinouThemeApplied=$alive
        }catch{}
    })
    if(!$dashboard){Apply-LapinouWindowTheme $owner}
    $owner.Add_Disposed({
        if($script:lapinouThemeTimer){$script:lapinouThemeTimer.Stop();$script:lapinouThemeTimer.Dispose();$script:lapinouThemeTimer=$null}
        $script:lapinouThemeApplied=@{}
    })
    $script:lapinouThemeTimer.Start()
}
function Show-LapinouThemeMenu {
    $menu=$script:desk.ThemeMenu
    foreach($item in $menu.Items){$item.Checked=$item.Text -eq $script:desk.Mode}
    $menu.Show($script:desk.Theme,[Drawing.Point]::new(0,$script:desk.Theme.Height))
}

function Set-DeskMode([string]$mode){
    $d=$script:desk
    $d.Mode=$mode
    $p=Get-LapinouPalette $mode
    $d.Palette=$p
    $form.BackColor=$p.Base
    $form.ForeColor=$p.Ink
    $d.Rail.BackColor=$p.Rail
    $d.Brand.ForeColor=$p.White
    foreach($item in $d.Version,$d.Tools,$d.System){$item.ForeColor=$p.Gray}
    $d.Theme.Text=([regex]::Unescape("Th\u00e8me   "))+$mode
    $d.Theme.Tag.Glyph=0xE790
    $d.Project.ForeColor=$p.Accent
    $d.Summary.BackColor=$p.Panel
    $d.ThemeMenu.BackColor=$p.Panel
    $d.ThemeMenu.ForeColor=$p.Ink
    foreach($item in $d.ThemeMenu.Items){$item.BackColor=$p.Panel;$item.ForeColor=$p.Ink}
    $d.CheckedAt.ForeColor=$p.Soft
    $d.Rule.BackColor=$p.Line
    $d.RailRule.BackColor=$p.Nav
    $d.Report.BackColor=$status.BackColor=$p.Panel
    $d.Live.BackColor=$p.Panel
    $d.LiveTrack.BackColor=$p.Line
    $d.LiveBar.BackColor=$p.OK
    $d.LiveTitle.ForeColor=$p.Ink
    foreach($label in $d.Crew.Values){$label.ForeColor=$p.Soft;$label.BackColor=$p.Panel}
    $status.ForeColor=$p.Ink
    foreach($card in $d.Cards.Values){
        $card.Panel.BackColor=$p.Panel
        $card.Title.ForeColor=$p.Soft
        $card.Icon.ForeColor=$p.Soft
        if($card.Model.Tag){Update-DeskLight $card.Model}
    }
    foreach($b in $d.Buttons){
        $b.FlatAppearance.BorderColor=$p.Line
        $b.FlatAppearance.MouseOverBackColor=$p.Hover
        $b.FlatAppearance.MouseDownBackColor=$p.Line
        switch($b.Tag.Role){
            'Rail' {
                $b.BackColor=$p.Rail
                $b.ForeColor=$p.White
                $b.FlatAppearance.MouseOverBackColor=$p.Nav
                $b.FlatAppearance.MouseDownBackColor=$p.Line
            }
            'Primary' {
                $b.BackColor=$p.Orange
                $b.ForeColor=$p.OnAccent
                $b.FlatAppearance.MouseOverBackColor=$p.Orange
                $b.FlatAppearance.MouseDownBackColor=$p.Hover
            }
            'Stop' {$b.BackColor=$p.Danger;$b.ForeColor=$p.OFF}
            'Mode' {$b.BackColor=$p.Tint;$b.ForeColor=$p.Accent}
            default {$b.BackColor=$p.Panel;$b.ForeColor=$p.Ink}
        }
        Set-DeskIcon $b
    }
    Show-DeskReport $d.Details
    Update-DeskRows
}

function Show-DeskReport([bool]$details){
    $d=$script:desk
    $d.Details=$details
    $status.Visible=$details
    $d.Summary.Visible=!$details
    foreach($button in $d.Simple,$d.Full){
        $selected=($button -eq $d.Full) -eq $details
        $button.ForeColor=if($selected){$d.Palette.Accent}else{$d.Palette.Soft}
        $button.BackColor=if($selected){$d.Palette.Tint}else{$d.Palette.Panel}
    }
}
function Update-DeskRows {
    $d=$script:desk
    $top=0
    foreach($row in $d.Rows){
        $row.Bullet.ForeColor=if($d.Clear){$d.Palette.OK}else{$d.Palette.UNKNOWN}
        $row.Text.ForeColor=$d.Palette.Ink
        $w=[Math]::Max(100,$d.Summary.ClientSize.Width-50)
        $size=[Windows.Forms.TextRenderer]::MeasureText($row.Text.Text,$row.Text.Font,[Drawing.Size]::new($w,1000),'WordBreak,NoPrefix')
        $h=[Math]::Max(32,$size.Height+10)
        $row.Bullet.SetBounds(0,$top,24,32)
        $row.Text.SetBounds(28,$top,$w,$h)
        $top+=$h+2
    }
}
function Update-LapinouOverview($issues,$context){
    $d=$script:desk
    $d.CheckedAt.Text=([regex]::Unescape('Dernier contr\u00f4le   '))+(Get-Date -Format 'HH:mm:ss')
    $contextButton.AccessibleDescription=if($context -eq 'Web'){'Passer en mode Android'}else{'Passer en mode Web'}
    $signature=$issues -join [char]10
    if($d.Last -ceq $signature){return}
    $d.Last=$signature
    $d.Clear=$issues.Count -eq 1 -and $issues[0] -like 'Aucune anomalie*'
    $d.Simple.Text=if($d.Clear){([regex]::Unescape('Synth\u00e8se'))}else{([regex]::Unescape('\u00c0 v\u00e9rifier  ('))+$issues.Count+')'}
    $d.Summary.SuspendLayout()
    try{
        foreach($row in $d.Rows){$row.Bullet.Dispose();$row.Text.Dispose()}
        $d.Summary.AutoScrollPosition=[Drawing.Point]::Empty
        $d.Rows=@(foreach($issue in $issues){
            $text=$issue
            foreach($key in $d.French.Keys){$text=$text.Replace($key,$d.French[$key])}
            $bullet=New-DeskLabel $d.Summary '' 16 'Segoe MDL2 Assets'
            $bullet.Text=if($d.Clear){[char]0xE73E}else{[char]0xE7BA}
            $line=New-DeskLabel $d.Summary $text 15
            @{Bullet=$bullet;Text=$line}
        })
        Update-DeskRows
    }finally{$d.Summary.ResumeLayout($true)}
}
function Resize-LapinouDesk {
    $d=$script:desk
    if(!$d -or $form.WindowState -eq 'Minimized'){return}
    $width=$form.ClientSize.Width
    $height=$form.ClientSize.Height
    $x=254
    $w=$width-$x-26
    $d.Rail.SetBounds(0,0,228,$height)
    $d.RailRule.SetBounds(20,$height-112,188,1)
    $d.Theme.SetBounds(10,$height-101,208,42)
    $reduce.SetBounds(10,$height-56,208,42)
    $contextButton.SetBounds($width-320,29,148,42)
    $refresh.SetBounds($width-162,29,136,42)
    $gap=12
    $cell=[Math]::Floor(($w-2*$gap)/3)
    for($i=0;$i -lt 6;$i++){
        $card=$d.Cards[$d.Lights[$i].Name]
        $col=$i%3
        $left=$col*($cell+$gap)
        $cw=if($col -eq 2){$w-$left}else{$cell}
        $card.Panel.SetBounds($x+$left,82+([Math]::Floor($i/3)*64),$cw,57)
        $card.Icon.SetBounds(12,4,24,21)
        $card.Title.SetBounds(37,4,$cw-44,21)
        $card.Dot.SetBounds(12,26,19,27)
        $card.Value.SetBounds(33,24,$cw-38,29)
    }
    $d.Live.SetBounds($x,212,$w,81)
    $d.LiveTitle.SetBounds(12,5,$w-155,30)
    $d.History.SetBounds($w-130,5,120,31)
    $cw=[Math]::Floor(($w-20)/6)
    $col=0
    foreach($key in $script:crew.Keys){
        $d.Crew[$key].SetBounds(10+$cw*$col,40,$cw-2,30)
        $col++
    }
    $d.LiveTrack.SetBounds(0,77,$w,4)
    $d.Report.SetBounds($x,302,$w,$height-436)
    $d.CheckedAt.SetBounds($w-232,13,214,32)
    $d.Rule.SetBounds(18,56,$w-36,1)
    foreach($box in $status,$d.Summary){$box.SetBounds(18,68,$w-36,$d.Report.Height-82)}
    $d.RunnerStatus.SetBounds($x,$height-123,$w-359,42)
    $d.RunnerStart.SetBounds($width-378,$height-123,180,42)
    $d.RunnerJobs.SetBounds($width-188,$height-123,162,42)
    $d.EngineTitle.SetBounds($x,$height-70,146,44)
    $start.SetBounds($width-502,$height-70,146,44)
    $restartButton.SetBounds($width-346,$height-70,170,44)
    $stopButton.SetBounds($width-166,$height-70,140,44)
    Update-DeskRows
}

function Initialize-LapinouTheme {
    $script:desk=$d=@{Buttons=[Collections.ArrayList]::new();Cards=@{};Rows=@();Details=$false
        Lights=@($lightEngine,$lightOllama,$lightReload,$lightUsb,$lightFlutter,$lightJournal)
        File=(Join-Path $PSScriptRoot 'theme.txt')
        States=@{
            'MOTEUR ACTIF'='En marche';'MOTEUR ARRETE'=([regex]::Unescape('Arr\u00eat\u00e9'));'MOTEUR INCONNU'=([regex]::Unescape('\u00c9tat inconnu'))
            'OLLAMA / IA ACTIF'='Disponible';'OLLAMA INDISPONIBLE'='Indisponible';'OLLAMA : VERIFICATION'=([regex]::Unescape('V\u00e9rification\u2026'))
            'AUTODEBUG : PAUSE WEB'='En pause';'AUTODEBUG ON'=([regex]::Unescape('Activ\u00e9'));'AUTODEBUG OFF'=([regex]::Unescape('D\u00e9sactiv\u00e9'));'AUTODEBUG ?'=([regex]::Unescape('\u00c9tat inconnu'))
            'ADB : NON REQUIS (WEB)'='Non requis';'ADB CONNECTE'=([regex]::Unescape('Connect\u00e9'));'ADB DECONNECTE'=([regex]::Unescape('D\u00e9connect\u00e9'))
            'ADB NON AUTORISE'=([regex]::Unescape('Non autoris\u00e9'));'ADB HORS LIGNE'='Hors ligne';'ADB SANS REPONSE'=([regex]::Unescape('Sans r\u00e9ponse'))
            'ADB INTROUVABLE'='Introuvable';'ERREUR ADB'='Erreur';'ETAT ADB INCONNU'=([regex]::Unescape('\u00c9tat inconnu'))
            'FLUTTER : NON REQUIS (WEB)'='Non requis';'FLUTTER ACTIF - A VERIFIER'=([regex]::Unescape('Actif \u00e0 v\u00e9rifier'))
            'FLUTTER ARRETE'=([regex]::Unescape('Arr\u00eat\u00e9'));'FLUTTER INCONNU'=([regex]::Unescape('\u00c9tat inconnu'))
            'JOURNAL OK'='Disponible';'PAS DE JOURNAL'='Absent';'JOURNAL ?'=([regex]::Unescape('\u00c9tat inconnu'))
        }
        French=@{
            'MOTEUR : utiliser Demarrer le moteur.'=([regex]::Unescape('Moteur  \u00b7  Cliquez sur D\u00e9marrer pour lancer le moteur.'))
            'Aucune anomalie detectee par les controles disponibles.'=([regex]::Unescape('Aucune anomalie d\u00e9tect\u00e9e par les contr\u00f4les disponibles.'))
            'OLLAMA : API locale indisponible.'=([regex]::Unescape('Ollama  \u00b7  Le service local ne r\u00e9pond pas.'))
            'GIT : sauvegarder les modifications avant synchronisation.'=([regex]::Unescape('Git  \u00b7  Enregistrez vos modifications avant la synchronisation.'))
            'CONFIG : fichier local.json inaccessible.'=([regex]::Unescape('Configuration  \u00b7  Impossible de lire le fichier local.json.'))
            'GIT : diagnostic du depot impossible.'=([regex]::Unescape('Git  \u00b7  Impossible de v\u00e9rifier le d\u00e9p\u00f4t local.'))
            'FLUTTER : aucune session run ou attach detectee.'=([regex]::Unescape('Flutter  \u00b7  Aucune session de d\u00e9bogage d\u00e9tect\u00e9e.'))
            'deverrouiller'=([regex]::Unescape('d\u00e9verrouiller'));'debrancher'=([regex]::Unescape('d\u00e9brancher'));'telephone'=([regex]::Unescape('t\u00e9l\u00e9phone'))
            'debogage'=([regex]::Unescape('d\u00e9bogage'));'cable'=([regex]::Unescape('c\u00e2ble'));'verifier'=([regex]::Unescape('v\u00e9rifier'));'verification'=([regex]::Unescape('v\u00e9rification'))
            'desactivee'=([regex]::Unescape('d\u00e9sactiv\u00e9e'));'depot'=([regex]::Unescape('d\u00e9p\u00f4t'));'differents'=([regex]::Unescape('diff\u00e9rents'));'trouve.'=([regex]::Unescape('trouv\u00e9.'))
            'Redemarrer'=([regex]::Unescape('Red\u00e9marrer'));' a confirmer'=([regex]::Unescape(' \u00e0 confirmer'));'repond'=([regex]::Unescape('r\u00e9pond'))
        }
    }
    $form.AutoScaleMode='None'
    $form.ClientSize=[Drawing.Size]::new(936,566)
    $form.MinimumSize=$form.Size
    $area=[Windows.Forms.Screen]::FromControl($form).WorkingArea
    $form.ClientSize=[Drawing.Size]::new([Math]::Min(1016,$area.Width-32),[Math]::Min(648,$area.Height-60))
    $d.Rail=[Windows.Forms.Panel]::new()
    $form.Controls.Add($d.Rail)

    $logo=[Windows.Forms.PictureBox]::new()
    $logo.Image=New-DeskRabbit
    $logo.SizeMode='Zoom'
    $logo.SetBounds(18,15,62,62)
    $d.Rail.Controls.Add($logo)
    $d.Logo=$logo
    # In-memory PNG icon, shared by the window and notification area.
    $png=[IO.MemoryStream]::new()
    $ico=[IO.MemoryStream]::new()
    $writer=[IO.BinaryWriter]::new($ico)
    try{
        $logo.Image.Save($png,[Drawing.Imaging.ImageFormat]::Png)
        $writer.Write([byte[]]@(0,0,1,0,1,0,192,192,0,0,1,0,32,0))
        $writer.Write([int]$png.Length)
        $writer.Write([int]22)
        $writer.Write($png.ToArray())
        $writer.Flush()
        $ico.Position=0
        $d.Icon=[Drawing.Icon]::new($ico,32,32)
        $form.Icon=$tray.Icon=$d.Icon
    }catch{Write-LapinouWatchLog 'Icone Windows par defaut.'}
    finally{$writer.Dispose();$png.Dispose()}
    $d.Brand=New-DeskLabel $d.Rail 'Lapinou' 27 'Segoe UI Semibold'
    $d.Brand.SetBounds(88,15,136,36)
    $d.Version=New-DeskLabel $d.Rail "VERSION  $script:LapinouDisplayVersion" 11 'Segoe UI Semibold'
    $d.Version.SetBounds(91,50,126,21)
    $d.Tools=New-DeskLabel $d.Rail 'ESPACE DE TRAVAIL' 12 'Segoe UI Semibold'
    $d.Tools.SetBounds(23,95,190,20)
    $d.System=New-DeskLabel $d.Rail 'MAINTENANCE' 12 'Segoe UI Semibold'
    $d.System.SetBounds(23,304,190,20)
    $d.RailRule=[Windows.Forms.Panel]::new()
    $d.Rail.Controls.Add($d.RailRule)
    $ai=New-DeskButton
    $ai.Add_Click({Show-LapinouAi})
    $d.Theme=New-DeskButton
    Set-DeskButton $projectsButton 'Mes projets' 0xE8B7 Rail
    Set-DeskButton $monitorButton 'Suivi des projets' 0xE9D9 Rail
    Set-DeskButton $flutterButton 'Tester avec Flutter' 0xE945 Rail
    Set-DeskButton $buildButton 'Compiler et publier' 0xE898 Rail
    Set-DeskButton $ai 'Assistant Ollama' 0xE8F2 Rail
    Set-DeskButton $repairButton ([regex]::Unescape('R\u00e9parer Lapinou')) 0xE90F Rail
    Set-DeskButton $updateButton ([regex]::Unescape('Mise \u00e0 jour Lapinou')) 0xE895 Rail
    Set-DeskButton $d.Theme ([regex]::Unescape('Th\u00e8me')) 0xE708 Rail
    Set-DeskButton $reduce ([regex]::Unescape('R\u00e9duire')) 0xE921 Rail
    $y=120
    foreach($b in $projectsButton,$monitorButton,$flutterButton,$buildButton,$ai,$repairButton,$updateButton){
        if($b -eq $ai){$y=328}
        $b.SetBounds(10,$y,208,40)
        $y+=41
    }
    $d.Rail.SendToBack()
    $d.ThemeMenu=[Windows.Forms.ContextMenuStrip]::new()
    foreach($name in (Get-LapinouThemeNames)){
        $item=[Windows.Forms.ToolStripMenuItem]::new($name)
        $item.Add_Click({
            param($sender,$eventArgs)
            try {
                Set-LapinouThemePreference $sender.Text
                Set-DeskMode $sender.Text
            } catch {Write-LapinouWatchLog ('Theme : '+$_.Exception.Message)}
        })
        [void]$d.ThemeMenu.Items.Add($item)
    }
    $d.Theme.Add_Click({Show-LapinouThemeMenu})
    $d.Project=New-DeskLabel $form 'CMR47' 13 'Segoe UI Semibold'
    $d.Project.SetBounds(255,14,140,21)
    $heading=New-DeskLabel $form 'Tableau de bord' 29 'Segoe UI Semibold'
    $heading.SetBounds(252,33,310,45)
    Set-DeskButton $contextButton 'Mode Web' 0xE8AB Mode
    Set-DeskButton $refresh 'Actualiser' 0xE72C Normal
    $labels=@('Moteur local','Ollama  /  IA','AutoDebug',([regex]::Unescape('T\u00e9l\u00e9phone  /  ADB')),'Flutter','Journal')
    $icons=@(0xE7E8,0xE8BD,0xEBE8,0xE8EA,0xE943,0xE8A5)
    for($i=0;$i -lt $d.Lights.Count;$i++){
        $model=$d.Lights[$i]
        $panel=[Windows.Forms.Panel]::new()
        $form.Controls.Add($panel)
        $card=@{Model=$model;Panel=$panel
            Title=(New-DeskLabel $panel $labels[$i] 15 'Segoe UI Semibold')
            Icon=(New-DeskLabel $panel ([char]$icons[$i]) 16 'Segoe MDL2 Assets')
            Value=(New-DeskLabel $panel '' 17 'Segoe UI Semibold')
            Dot=(New-DeskLabel $panel ([char]0x25CF) 16)
        }
        if($model -eq $lightOllama){
            $panel.Cursor='Hand'
            foreach($part in $panel,$card.Title,$card.Icon,$card.Value,$card.Dot){$part.Add_Click({Show-LapinouAi})}
        }
        $d.Cards[$model.Name]=$card
    }

    $d.Live=[Windows.Forms.Panel]::new()
    $form.Controls.Add($d.Live)
    $d.LiveTitle=New-DeskLabel $d.Live 'Activite des agents' 14 'Segoe UI Semibold'
    $d.Crew=@{}
    foreach($key in $script:crew.Keys){
        $label=New-DeskLabel $d.Live $key 14 'Segoe UI Semibold'
        $label.TextAlign='MiddleCenter'
        $label.Cursor='Hand'
        $label.Add_Click({Open-LapinouDashboard})
        $d.Crew[$key]=$label
    }
    $d.LiveTrack=[Windows.Forms.Panel]::new()
    $d.LiveTrack.Visible=$false
    $d.Live.Controls.Add($d.LiveTrack)
    $d.LiveBar=[Windows.Forms.Panel]::new()
    $d.LiveBar.SetBounds(0,0,0,4)
    $d.LiveTrack.Controls.Add($d.LiveBar)
    $d.History=New-DeskButton
    Set-DeskButton $d.History 'Historique' 0 Mode
    $d.History.TextAlign='MiddleCenter'
    $d.History.Padding=[Windows.Forms.Padding]::Empty
    $d.Live.Controls.Add($d.History)
    $d.History.Add_Click({Open-AgentHistory})
    $d.Report=[Windows.Forms.Panel]::new()
    $form.Controls.Add($d.Report)
    $d.Simple=New-DeskButton
    $d.Full=New-DeskButton
    Set-DeskButton $d.Simple ([regex]::Unescape('Synth\u00e8se')) 0 Tab
    Set-DeskButton $d.Full 'Diagnostic complet' 0 Tab
    Set-DeskButton $journal 'Journal' 0xE8A5 Normal
    foreach($b in $d.Simple,$d.Full,$journal){$d.Report.Controls.Add($b)}
    $d.Simple.SetBounds(14,11,132,34)
    $d.Full.SetBounds(153,11,162,34)
    $journal.SetBounds(322,11,114,34)
    $d.Simple.Add_Click({Show-DeskReport $false})
    $d.Full.Add_Click({Show-DeskReport $true})
    $d.CheckedAt=New-DeskLabel $d.Report '' 13
    $d.CheckedAt.TextAlign='MiddleRight'
    $d.Rule=[Windows.Forms.Panel]::new()
    $d.Report.Controls.Add($d.Rule)
    $d.Summary=[Windows.Forms.Panel]::new()
    $d.Summary.AutoScroll=$true
    $d.Report.Controls.Add($d.Summary)
    $d.Report.Controls.Add($status)
    $status.Font=New-DeskFont 14 Consolas
    $status.BorderStyle='None'
    $status.AccessibleName='Diagnostic complet'
    $d.RunnerStatus=New-DeskLabel $form 'GitHub' 16 'Segoe UI Semibold'
    $d.RunnerStart=New-DeskButton
    $d.RunnerJobs=New-DeskButton
    Set-DeskButton $d.RunnerStart 'Lancer GitHub' 0xE768 Primary
    Set-DeskButton $d.RunnerJobs ([regex]::Unescape('Voir les t\u00e2ches')) 0xE8A7 Normal
    $d.EngineTitle=New-DeskLabel $form 'Moteur local' 17 'Segoe UI Semibold'
    Set-DeskButton $start ([regex]::Unescape('D\u00e9marrer')) 0xE768 Primary
    Set-DeskButton $restartButton ([regex]::Unescape('Red\u00e9marrer')) 0xE777 Normal
    Set-DeskButton $stopButton ([regex]::Unescape('Arr\u00eater')) 0xE71A Stop
    $d.Tips=[Windows.Forms.ToolTip]::new()
    $d.Tips.InitialDelay=350
    $d.Tips.ReshowDelay=100
    $d.Tips.AutoPopDelay=16000
    $d.Tips.ShowAlways=$true
    $d.Tips.SetToolTip($d.History,'Horaires, missions et durees des 300 dernieres activites locales.')
    foreach($key in $script:crew.Keys){$d.Tips.SetToolTip($d.Crew[$key],$script:crew[$key]+' | Ouvrir le suivi des agents')}
    $d.Tips.SetToolTip($projectsButton,([regex]::Unescape('Choisir un projet, ouvrir ses fichiers ou ex\u00e9cuter ses commandes.')))
    $d.Tips.SetToolTip($monitorButton,([regex]::Unescape('Consulter les contr\u00f4les des projets surveill\u00e9s et leurs journaux.')))
    $d.Tips.SetToolTip($flutterButton,([regex]::Unescape('Tester les changements dans une session Flutter sans publier de version.')))
    $d.Tips.SetToolTip($buildButton,([regex]::Unescape('Choisir entre compiler une APK et publier le portail ou une APK officielle. Une confirmation sera demand\u00e9e.')))
    $d.Tips.SetToolTip($repairButton,([regex]::Unescape('Acc\u00e9der aux outils de diagnostic du moteur, du t\u00e9l\u00e9phone et des services locaux.')))
    $d.Tips.SetToolTip($updateButton,([regex]::Unescape('V\u00e9rifier les mises \u00e0 jour de Lapinou et retrouver les sauvegardes.')))
    $d.Tips.SetToolTip($refresh,([regex]::Unescape('Relire les \u00e9tats du PC et de GitHub sans red\u00e9marrer les services.')))
    $d.Tips.SetToolTip($d.Simple,([regex]::Unescape('Afficher uniquement les points \u00e0 v\u00e9rifier.')))
    $d.Tips.SetToolTip($d.Full,([regex]::Unescape('Afficher le diagnostic d\u00e9taill\u00e9 et le dernier contr\u00f4le du projet.')))
    $d.Tips.SetToolTip($journal,([regex]::Unescape('Ouvrir le journal de surveillance de Lapinou dans le Bloc-notes.')))
    $d.Tips.SetToolTip($d.RunnerStatus,([regex]::Unescape('Un travail en cours indique une t\u00e2che GitHub sur ce PC. En attente signifie que le service tourne sans t\u00e2che locale. Voir les t\u00e2ches confirme le r\u00e9sultat sur GitHub.')))
    $d.Tips.SetToolTip($d.RunnerStart,([regex]::Unescape('D\u00e9marrer Lapinou-D en arri\u00e8re-plan. Il pourra ex\u00e9cuter les t\u00e2ches CMR47 en attente, y compris les publications.')))
    $d.Tips.SetToolTip($d.RunnerJobs,([regex]::Unescape('Ouvrir GitHub Actions pour suivre les tests et les publications de CMR47.')))
    $d.Tips.SetToolTip($d.EngineTitle,([regex]::Unescape('Le moteur local synchronise le projet. Le service GitHub ci-dessus traite les t\u00e2ches en attente.')))
    $d.Tips.SetToolTip($start,([regex]::Unescape('Lancer la synchronisation locale et sa surveillance. Le service GitHub dispose de son propre bouton.')))
    $d.Tips.SetToolTip($restartButton,([regex]::Unescape('Arr\u00eater puis relancer le moteur local si aucun processus enfant ne travaille.')))
    $d.Tips.SetToolTip($stopButton,([regex]::Unescape('Arr\u00eater le moteur local et suspendre sa relance automatique. Le service GitHub reste ind\u00e9pendant.')))
    $d.Tips.SetToolTip($contextButton,'Basculer entre le portail Web et Android')
    $d.Tips.SetToolTip($d.Theme,([regex]::Unescape('Choisir un th\u00e8me pour toutes les fen\u00eatres')))
    $d.Tips.SetToolTip($ai,([regex]::Unescape('F8 pour ouvrir Ollama, F9 pour la m\u00e9moire locale')))
    $d.Tips.SetToolTip($reduce,'Masquer dans la zone de notification')
    foreach($button in $d.Buttons){$button.AccessibleDescription=$d.Tips.GetToolTip($button)}
    Set-DeskMode (Read-LapinouTheme)
    Start-LapinouWindowThemes $form $true
    Resize-LapinouDesk
    $form.Add_ClientSizeChanged({Resize-LapinouDesk})
    $form.Add_Disposed({
        $script:desk.ThemeMenu.Dispose()
        $script:desk.Tips.Dispose()
        $script:desk.Logo.Image.Dispose()
        foreach($b in $script:desk.Buttons){if($b.Image){$b.Image.Dispose()}}
    })
}
