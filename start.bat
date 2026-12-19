@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t = Get-Content -LiteralPath '%~f0' -Raw; Invoke-Expression ($t.Substring($t.IndexOf('#PS_'+'START') + 9))"
if errorlevel 1 pause
exit /b
#PS_START
$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = (Get-Location).Path
# The app's own version and the place it updates itself from
$global:appVersion = '2.1'
$global:appRepoRaw = 'https://raw.githubusercontent.com/kof-huskai/usb-ai/main/start.bat'
$global:selfPath = Join-Path $root 'start.bat'
if (-not (Test-Path -LiteralPath $global:selfPath)) {
    # the file was renamed: use the single .bat here that carries this program
    foreach ($bf in @(Get-ChildItem $root -Filter '*.bat' -ErrorAction SilentlyContinue)) {
        if ((Get-Content -LiteralPath $bf.FullName -Raw -ErrorAction SilentlyContinue) -match '#PS_START') { $global:selfPath = $bf.FullName; break }
    }
}

$mark = [string][char]0x25BA
$up   = [string][char]0x2191
$down = [string][char]0x2193
$dot  = [string][char]0x00B7
$bar  = ([string][char]0x2500) * 46

$global:vpad = 0
$global:lm = 0
$global:cw = 88
$global:sz = ''
$global:screen = ''
$global:pal = 'DarkYellow','DarkYellow','Yellow','White','Yellow','DarkYellow'
$global:frames = 0x280B,0x2819,0x2839,0x2838,0x283C,0x2834,0x2826,0x2827,0x2807,0x280F | ForEach-Object { [string][char]$_ }
# Gold gradient text: dark gold -> gold -> a wide white shine. With shift 0 the shine sits at the right end;
# with a growing shift it slides along the text (loading screens).
function Write-Rainbow($text, $shift) {
    $n = [math]::Max(1, $text.Length)
    $i = 0
    foreach ($c in $text.ToCharArray()) {
        $t = (($i / $n) + $shift * 0.06) % 1.0
        $col = 'White'
        if ($t -lt 0.25) { $col = 'DarkYellow' } elseif ($t -lt 0.6) { $col = 'Yellow' }
        Write-Host ([string]$c) -NoNewline -ForegroundColor $col
        $i++
    }
}

# Everything is drawn inside a centered block (width $global:cw, left margin $global:lm)
function Update-Layout {
    $W = [Console]::WindowWidth
    $global:cw = [math]::Max(30, [math]::Min(88, $W - 2))
    $global:lm = [math]::Max(0, [math]::Floor(($W - $global:cw) / 2))
    $global:sz = '' + $W + 'x' + [Console]::WindowHeight
}
function Test-Resized {
    return ($global:sz -ne ('' + [Console]::WindowWidth + 'x' + [Console]::WindowHeight))
}
# Vertical centering: call before Show-Header with the height of the screen
function Set-Block($height) {
    $global:vpad = [math]::Max(0, [math]::Floor(([Console]::WindowHeight - $height) / 2))
}
function Get-Centered($s) {
    $p = [math]::Max(0, [math]::Floor(($global:cw - $s.Length) / 2))
    return (' ' * $p) + $s
}
# Every line that starts at column 0 is moved to the left margin of the centered block
function Write-Host {
    param([Parameter(Position = 0)]$Object = '', $ForegroundColor, $BackgroundColor, [switch]$NoNewline)
    if ($global:lm -gt 0 -and [Console]::CursorLeft -eq 0) { [Console]::CursorLeft = $global:lm }
    $p = @{ Object = $Object; NoNewline = [bool]$NoNewline }
    if ($ForegroundColor) { $p.ForegroundColor = $ForegroundColor }
    if ($BackgroundColor) { $p.BackgroundColor = $BackgroundColor }
    Microsoft.PowerShell.Utility\Write-Host @p
}

# A key legend: gold key, gray label, e.g.  C ctx   T tools   X shell
# Labels are dropped from the end when the window is too narrow, so it never wraps.
function Write-KeyHint($segs, $w, $center = $false) {
    $labels = @()
    foreach ($sg in $segs) { $labels += [bool]$sg[1] }
    $need = 2
    for ($i = 0; $i -lt $segs.Count; $i++) {
        if ($i -gt 0) { $need += 2 }
        $need += $segs[$i][0].Length
        if ($labels[$i]) { $need += 1 + $segs[$i][1].Length }
    }
    for ($i = $segs.Count - 1; $i -ge 0 -and $need -gt $w; $i--) {
        if ($labels[$i]) { $labels[$i] = $false; $need -= 1 + $segs[$i][1].Length }
    }
    $lead = 2
    if ($center) { $lead = [math]::Max(0, [math]::Floor(($w - ($need - 2)) / 2)) }
    Write-Host (' ' * $lead) -NoNewline
    $used = $lead
    for ($i = 0; $i -lt $segs.Count; $i++) {
        if ($i -gt 0) { Write-Host '  ' -NoNewline; $used += 2 }
        Write-Host $segs[$i][0] -NoNewline -ForegroundColor Yellow
        $used += $segs[$i][0].Length
        if ($labels[$i]) {
            Write-Host (' ' + $segs[$i][1]) -NoNewline -ForegroundColor DarkGray
            $used += 1 + $segs[$i][1].Length
        }
    }
    Write-Host (''.PadRight([math]::Max(0, $w - $used)))
}

function Show-Header {
    Clear-Host
    $global:screen = 'page'
    Update-Layout
    for ($i = 0; $i -lt $global:vpad; $i++) { Write-Host '' }
    $global:vpad = 0
    Write-Host ''
    $t = 'Portable AI'
    Write-Host (' ' * [math]::Floor(($global:cw - $t.Length) / 2)) -NoNewline
    Write-Rainbow $t 0
    Write-Host ''
    Write-Host ('  ' + ([string][char]0x2500) * ($global:cw - 4)) -ForegroundColor DarkYellow
}


# Startup / waiting screen: centered, animated, redraws itself when the window is resized.
# Never throws: a drawing problem must not stop the program.
$global:ldTick = 0
function Draw-Loading($label, $detail, $frac) {
    try {
        $resized = ($global:sz -eq '') -or (Test-Resized)
        Update-Layout
        if ($resized -or $global:screen -ne 'loading') { Clear-Host; $global:screen = 'loading' }
        [Console]::CursorVisible = $false
        $w = $global:cw
        $top = [math]::Max(0, [math]::Floor(([Console]::WindowHeight - 8) / 2))
        $global:ldTick++
        $sh = [math]::Floor($global:ldTick / 2)

        $t = 'Portable AI'
        $lead = [math]::Floor(($w - $t.Length) / 2)
        [Console]::SetCursorPosition(0, $top)
        Write-Host (' ' * $lead) -NoNewline
        Write-Rainbow $t $sh
        Write-Host (' ' * ($w - $lead - $t.Length))

        [Console]::SetCursorPosition(0, $top + 1)
        Write-Host ('  ' + ([string][char]0x2500) * ($w - 4) + '  ') -ForegroundColor DarkYellow

        $lt = $label
        if ($lt.Length -gt ($w - 6)) { $lt = $lt.Substring(0, $w - 6) }
        $lead = [math]::Floor(($w - $lt.Length - 2) / 2)
        [Console]::SetCursorPosition(0, $top + 3)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $global:frames[$global:ldTick % 10] -NoNewline -ForegroundColor $global:pal[$sh % 6]
        Write-Host ' ' -NoNewline
        Write-Rainbow $lt $sh
        Write-Host (' ' * [math]::Max(0, $w - $lead - $lt.Length - 2))

        $bw = [math]::Max(10, [math]::Min(40, $w - 16))
        $fill = [math]::Floor([math]::Max(0, [math]::Min(1, $frac)) * $bw)
        $shown = [math]::Max(0, [math]::Min(1, $frac))
        if ($shown -lt 1 -and $shown -ge 0.995) { $shown = 0.999 }
        $pct = ('' + [math]::Round($shown * 100) + '%').PadLeft(5)
        $lead = [math]::Floor(($w - $bw - 5) / 2)
        [Console]::SetCursorPosition(0, $top + 5)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host (([string][char]0x2588) * $fill) -NoNewline -ForegroundColor Yellow
        Write-Host (([string][char]0x2591) * ($bw - $fill)) -NoNewline -ForegroundColor DarkYellow
        Write-Host $pct -NoNewline -ForegroundColor DarkGray
        Write-Host (' ' * [math]::Max(0, $w - $lead - $bw - 5))

        $dt = $detail
        if ($dt.Length -gt ($w - 4)) { $dt = $dt.Substring(0, $w - 4) }
        $lead = [math]::Floor(($w - $dt.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 7)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $dt -NoNewline -ForegroundColor DarkGray
        Write-Host (' ' * [math]::Max(0, $w - $lead - $dt.Length))
    } catch {}
}

# --- Unlock game: repeat the arrow sequence (3 rounds). Winning unlocks the big models. ---
function Draw-Game($status, $glyph, $gcolor, $foot, $round, $total) {
    try {
        $resized = ($global:sz -eq '') -or (Test-Resized)
        Update-Layout
        if ($resized -or $global:screen -ne 'game') { Clear-Host; $global:screen = 'game' }
        [Console]::CursorVisible = $false
        $w = $global:cw
        $top = [math]::Max(0, [math]::Floor(([Console]::WindowHeight - 13) / 2))
        $global:ldTick++
        $sh = [math]::Floor($global:ldTick / 2)
        $dash = [string][char]0x2500
        $lines = @()

        $t = 'Unlock game'
        $lead = [math]::Floor(($w - $t.Length) / 2)
        [Console]::SetCursorPosition(0, $top)
        Write-Host (' ' * $lead) -NoNewline
        Write-Rainbow $t $sh
        Write-Host (' ' * ($w - $lead - $t.Length))

        [Console]::SetCursorPosition(0, $top + 1)
        Write-Host ('  ' + $dash * ($w - 4) + '  ') -ForegroundColor DarkYellow

        $st = $status
        if ($st.Length -gt ($w - 4)) { $st = $st.Substring(0, $w - 4) }
        $lead = [math]::Floor(($w - $st.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 3)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $st -NoNewline -ForegroundColor Yellow
        Write-Host (' ' * [math]::Max(0, $w - $lead - $st.Length))

        # the box with the arrow
        $bw = 9
        $lead = [math]::Floor(($w - $bw) / 2)
        $edge = '+' + ('-' * ($bw - 2)) + '+'
        [Console]::SetCursorPosition(0, $top + 5)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $edge -NoNewline -ForegroundColor DarkYellow
        Write-Host (' ' * ($w - $lead - $bw))
        [Console]::SetCursorPosition(0, $top + 6)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host '|   ' -NoNewline -ForegroundColor DarkYellow
        Write-Host $glyph -NoNewline -ForegroundColor $gcolor
        Write-Host '   |' -NoNewline -ForegroundColor DarkYellow
        Write-Host (' ' * ($w - $lead - $bw))
        [Console]::SetCursorPosition(0, $top + 7)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $edge -NoNewline -ForegroundColor DarkYellow
        Write-Host (' ' * ($w - $lead - $bw))

        # round dots
        $full = [string][char]0x25CF
        $empty = [string][char]0x25CB
        $dots = ''
        for ($i = 1; $i -le $total; $i++) {
            if ($i -lt $round) { $dots += $full + ' ' } elseif ($i -eq $round) { $dots += $full + ' ' } else { $dots += $empty + ' ' }
        }
        $dots = $dots.TrimEnd()
        $lead = [math]::Floor(($w - $dots.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 9)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $dots -NoNewline -ForegroundColor Yellow
        Write-Host (' ' * [math]::Max(0, $w - $lead - $dots.Length))

        $ft = $foot
        if ($ft.Length -gt ($w - 4)) { $ft = $ft.Substring(0, $w - 4) }
        $lead = [math]::Floor(($w - $ft.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 11)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $ft -NoNewline -ForegroundColor DarkGray
        Write-Host (' ' * [math]::Max(0, $w - $lead - $ft.Length))
    } catch {}
}
function Wait-GameKey($status, $round, $total, $foot) {
    # waits for a key; redraws when the window is resized
    while (-not [Console]::KeyAvailable) {
        Start-Sleep -Milliseconds 40
        if (Test-Resized) { Draw-Game $status ' ' 'Yellow' $foot $round $total }
    }
    return [Console]::ReadKey($true)
}
function Play-Game {
    $total = 3
    $names = 'UpArrow', 'DownArrow', 'LeftArrow', 'RightArrow'
    $glyphs = @{ UpArrow = [string][char]0x2191; DownArrow = [string][char]0x2193; LeftArrow = [string][char]0x2190; RightArrow = [string][char]0x2192 }
    $global:sz = ''
    Draw-Game 'Win to unlock the big models' ' ' 'Yellow' 'Enter = start     Esc = back' 1 $total
    while ($true) {
        $k = Wait-GameKey 'Win to unlock the big models' 1 $total 'Enter = start     Esc = back'
        if ($k.Key -eq 'Escape') { return $false }
        if ($k.Key -eq 'Enter') { break }
    }
    for ($round = 1; $round -le $total; $round++) {
        $len = $round + 1
        $seq = @()
        for ($i = 0; $i -lt $len; $i++) { $seq += $names[(Get-Random -Maximum 4)] }
        $delay = [math]::Max(260, 600 - 70 * $round)
        Draw-Game ('Round ' + $round + ' of ' + $total + ' - watch the arrows') ' ' 'Yellow' 'Remember the order' $round $total
        Start-Sleep -Milliseconds 900
        foreach ($d in $seq) {
            Draw-Game ('Round ' + $round + ' of ' + $total + ' - watch the arrows') $glyphs[$d] 'Yellow' 'Remember the order' $round $total
            Start-Sleep -Milliseconds $delay
            Draw-Game ('Round ' + $round + ' of ' + $total + ' - watch the arrows') ' ' 'Yellow' 'Remember the order' $round $total
            Start-Sleep -Milliseconds 160
        }
        while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }
        $stat = 'Round ' + $round + ' of ' + $total + ' - your turn'
        Draw-Game $stat ' ' 'Yellow' 'Repeat the arrows     Esc = give up' $round $total
        $i = 0
        while ($i -lt $len) {
            $k = Wait-GameKey $stat $round $total 'Repeat the arrows     Esc = give up'
            $kn = [string]$k.Key
            if ($kn -eq 'Escape') { return $false }
            if ($names -notcontains $kn) { continue }
            if ($kn -eq $seq[$i]) {
                Draw-Game $stat $glyphs[$kn] 'Green' 'Repeat the arrows     Esc = give up' $round $total
                $i++
            } else {
                Draw-Game 'Wrong! The models stay locked.' 'X' 'Red' '' $round $total
                Start-Sleep -Milliseconds 1800
                return $false
            }
        }
        if ($round -lt $total) {
            Draw-Game 'Correct! Next round...' ' ' 'Green' '' $round $total
            Start-Sleep -Milliseconds 900
        }
    }
    Draw-Game 'You win! Big models are unlocked.' '*' 'Green' '' $total $total
    Start-Sleep -Milliseconds 2000
    return $true
}

# --- Ask before updating: [Update] [Cancel], left/right + Enter, gold gradient on Enter ---
function Draw-Confirm($title, $detail, $sel, $frame, $yes) {
    try {
        $resized = ($global:sz -eq '') -or (Test-Resized)
        Update-Layout
        if ($resized -or $global:screen -ne 'confirm') { Clear-Host; $global:screen = 'confirm' }
        [Console]::CursorVisible = $false
        $w = $global:cw
        $top = [math]::Max(0, [math]::Floor(([Console]::WindowHeight - 10) / 2))
        $global:ldTick++
        $sh = [math]::Floor($global:ldTick / 2)

        $t = 'Portable AI'
        $lead = [math]::Floor(($w - $t.Length) / 2)
        [Console]::SetCursorPosition(0, $top)
        Write-Host (' ' * $lead) -NoNewline
        Write-Rainbow $t $sh
        Write-Host (' ' * ($w - $lead - $t.Length))
        [Console]::SetCursorPosition(0, $top + 1)
        Write-Host ('  ' + ([string][char]0x2500) * ($w - 4) + '  ') -ForegroundColor DarkYellow

        $tt = $title
        if ($tt.Length -gt ($w - 4)) { $tt = $tt.Substring(0, $w - 4) }
        $lead = [math]::Floor(($w - $tt.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 3)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $tt -NoNewline -ForegroundColor Yellow
        Write-Host (' ' * [math]::Max(0, $w - $lead - $tt.Length))

        $dt = $detail
        if ($dt.Length -gt ($w - 4)) { $dt = $dt.Substring(0, $w - 4) }
        $lead = [math]::Floor(($w - $dt.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 4)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $dt -NoNewline -ForegroundColor DarkGray
        Write-Host (' ' * [math]::Max(0, $w - $lead - $dt.Length))

        if (-not $yes) { $yes = 'Update' }
        $words = $yes, 'Cancel'
        $pad = '    '
        $gap = 4
        $total = (2 * $pad.Length) * 2 + $words[0].Length + $words[1].Length + $gap
        $lead = [math]::Floor(($w - $total) / 2)
        $pulse = 'Yellow', 'White', 'Yellow', 'DarkYellow'
        [Console]::SetCursorPosition(0, $top + 6)
        Write-Host (' ' * $lead) -NoNewline
        for ($b = 0; $b -lt 2; $b++) {
            Write-Host $pad -NoNewline
            if ($b -eq $sel) {
                # one solid gold color, only behind the word (on Enter it pulses as a whole)
                $bg = 'Yellow'
                if ($frame -ge 0) { $bg = $pulse[$frame % 4] }
                Write-Host $words[$b] -NoNewline -ForegroundColor Black -BackgroundColor $bg
            } else {
                Write-Host $words[$b] -NoNewline -ForegroundColor DarkGray
            }
            Write-Host $pad -NoNewline
            if ($b -eq 0) { Write-Host (' ' * $gap) -NoNewline }
        }
        Write-Host (' ' * [math]::Max(0, $w - $lead - $total))

        $ft = ([string][char]0x2190) + '/' + ([string][char]0x2192) + ' choose    Enter confirm    Esc cancel'
        $lead = [math]::Floor(($w - $ft.Length) / 2)
        [Console]::SetCursorPosition(0, $top + 8)
        Write-Host (' ' * $lead) -NoNewline
        Write-Host $ft -NoNewline -ForegroundColor DarkGray
        Write-Host (' ' * [math]::Max(0, $w - $lead - $ft.Length))
    } catch {}
}
function Confirm-Update($title, $detail, $yes) {
    $sel = 0
    $global:sz = ''
    while ($true) {
        Draw-Confirm $title $detail $sel -1 $yes
        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 40
            if (Test-Resized) { break }
        }
        if (-not [Console]::KeyAvailable) { continue }
        $k = [Console]::ReadKey($true)
        $kn = [string]$k.Key
        if ($kn -eq 'LeftArrow') { $sel = 0 }
        elseif ($kn -eq 'RightArrow') { $sel = 1 }
        elseif ($kn -eq 'Tab') { $sel = 1 - $sel }
        elseif ($kn -eq 'Escape') { $sel = 1; break }
        elseif ($kn -eq 'Enter') {
            for ($f = 0; $f -lt 12; $f++) {
                Draw-Confirm $title $detail $sel $f $yes
                Start-Sleep -Milliseconds 55
            }
            break
        }
    }
    Clear-Host
    $global:sz = ''
    return ($sel -eq 0)
}

# --- A centered message screen: waits for a key, redraws when the window is resized ---
function Show-Notice($lines, $color) {
    if (-not $color) { $color = 'Yellow' }
    while ($true) {
        Set-Block (@($lines).Count + 7)
        Show-Header
        Write-Host ''
        foreach ($l in @($lines)) {
            Write-Host (Get-Centered ([string]$l)) -ForegroundColor $color
        }
        Write-Host ''
        Write-Host (Get-Centered 'Press any key') -ForegroundColor DarkGray
        [Console]::CursorVisible = $false
        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 60
            if (Test-Resized) { break }
        }
        if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); break }
    }
    [Console]::CursorVisible = $true
}

# --- A scrolling list: returns the chosen index, or -1 on Esc. Redraws itself on resize. ---
function Pick-List($title, $sub, $texts, $hint) {
    $texts = @($texts)
    $count = $texts.Count
    if ($count -eq 0) { return -1 }
    $sel = 0
    $first = 0
    $needFull = $true
    $rows = 5
    $base = 0
    while ($true) {
        if ($needFull -or (Test-Resized)) {
            $needFull = $false
            Update-Layout
            $rows = [math]::Max(3, [math]::Min([math]::Min(14, $count), [Console]::WindowHeight - 12))
            Set-Block ($rows + 8)
            Show-Header
            [Console]::CursorVisible = $false
            $res = $rows + 5
            1..$res | ForEach-Object { Write-Host '' }
            $base = [Console]::CursorTop - $res
        }
        $w = $global:cw
        if ($sel -lt $first) { $first = $sel }
        if ($sel -ge ($first + $rows)) { $first = $sel - $rows + 1 }
        [Console]::SetCursorPosition(0, $base)
        $tt = '  ' + $title
        if ($tt.Length -gt $w) { $tt = $tt.Substring(0, $w) }
        Write-Host ($tt.PadRight($w)) -ForegroundColor DarkYellow
        $st = '  ' + $sub
        if ($st.Length -gt $w) { $st = $st.Substring(0, $w) }
        Write-Host ($st.PadRight($w)) -ForegroundColor DarkGray
        for ($r = 0; $r -lt $rows; $r++) {
            $idx = $first + $r
            if ($idx -lt $count) {
                $tx = [string]$texts[$idx]
                if ($tx.Length -gt ($w - 6)) { $tx = $tx.Substring(0, $w - 6) }
                if ($idx -eq $sel) {
                    Write-Host (('  ' + $mark + ' ' + $tx).PadRight($w)) -ForegroundColor Yellow
                } else {
                    Write-Host (('    ' + $tx).PadRight($w)) -ForegroundColor DarkGray
                }
            } else {
                Write-Host (''.PadRight($w))
            }
        }
        Write-Host (''.PadRight($w))
        $ht = '  ' + ('' + ($sel + 1) + '/' + $count) + '    ' + $hint
        if ($ht.Length -gt $w) { $ht = $ht.Substring(0, $w) }
        Write-Host ($ht.PadRight($w)) -ForegroundColor DarkGray
        Write-Host (''.PadRight($w))

        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 50
            if (Test-Resized) { break }
        }
        if (-not [Console]::KeyAvailable) { continue }
        $k = [Console]::ReadKey($true)
        switch ([string]$k.Key) {
            'UpArrow'   { $sel = [math]::Max(0, $sel - 1) }
            'DownArrow' { $sel = [math]::Min($count - 1, $sel + 1) }
            'PageUp'    { $sel = [math]::Max(0, $sel - $rows) }
            'PageDown'  { $sel = [math]::Min($count - 1, $sel + $rows) }
            'Home'      { $sel = 0 }
            'End'       { $sel = $count - 1 }
            'Enter'     { [Console]::CursorVisible = $true; return $sel }
            'Escape'    { [Console]::CursorVisible = $true; return -1 }
        }
    }
}

# --- Read one line of text on a centered screen (empty = just Enter) ---
function Read-Line($title, $prompt) {
    Set-Block 8
    Show-Header
    Write-Host ''
    Write-Host (Get-Centered $title) -ForegroundColor Yellow
    Write-Host ''
    [Console]::CursorVisible = $true
    Write-Host ('  ' + $prompt + ' ') -NoNewline -ForegroundColor DarkGray
    $t = [Console]::ReadLine()
    if ($null -eq $t) { $t = '' }
    return $t.Trim()
}

# --- GGUF header reader (layers, KV heads, head size) ---
function Read-GgufValue($br, $t) {
    switch ($t) {
        0  { $br.ReadByte() }
        1  { $br.ReadSByte() }
        2  { $br.ReadUInt16() }
        3  { $br.ReadInt16() }
        4  { $br.ReadUInt32() }
        5  { $br.ReadInt32() }
        6  { $br.ReadSingle() }
        7  { $br.ReadByte() -ne 0 }
        8  { $len = $br.ReadUInt64(); [Text.Encoding]::UTF8.GetString($br.ReadBytes([int]$len)) }
        9  {
            $et = $br.ReadUInt32(); $cnt = $br.ReadUInt64()
            $list = New-Object System.Collections.ArrayList
            for ($i = 0; $i -lt $cnt; $i++) { [void]$list.Add((Read-GgufValue $br $et)) }
            , $list.ToArray()
        }
        10 { $br.ReadUInt64() }
        11 { $br.ReadInt64() }
        12 { $br.ReadDouble() }
    }
}

function Get-GgufInfo($path) {
    $info = @{}
    $br = $null
    try {
        $fs = [IO.File]::OpenRead($path)
        $br = New-Object IO.BinaryReader($fs)
        if ([Text.Encoding]::ASCII.GetString($br.ReadBytes(4)) -eq 'GGUF') {
            [void]$br.ReadUInt32(); [void]$br.ReadUInt64()
            $kvc = $br.ReadUInt64()
            for ($i = 0; $i -lt $kvc; $i++) {
                $klen = $br.ReadUInt64()
                $key = [Text.Encoding]::UTF8.GetString($br.ReadBytes([int]$klen))
                $t = $br.ReadUInt32()
                if ($key -like 'tokenizer.*') { break }
                $info[$key] = Read-GgufValue $br $t
            }
        }
    } catch {}
    if ($br) { $br.Close() }
    return $info
}

# Returns @{ BytesPerToken; MaxCtx } or $null when the header is not readable
function Get-KvProfile($path) {
    $info = Get-GgufInfo $path
    $arch = $info['general.architecture']
    if (-not $arch) { return $null }
    $layers = $info["$arch.block_count"]
    $emb    = $info["$arch.embedding_length"]
    $heads  = $info["$arch.attention.head_count"]
    $kvh    = $info["$arch.attention.head_count_kv"]
    $kl     = $info["$arch.attention.key_length"]
    $vl     = $info["$arch.attention.value_length"]
    $maxctx = $info["$arch.context_length"]
    $fai    = $info["$arch.full_attention_interval"]
    if (-not $layers -or -not $heads) { return $null }
    if ($heads -is [array]) { $heads = ($heads | Measure-Object -Maximum).Maximum }
    $attn = $layers
    if ($kvh -is [array]) {
        $attn = @($kvh | Where-Object { $_ -gt 0 }).Count
        $kvh = ($kvh | Measure-Object -Maximum).Maximum
    }
    if (-not $kvh) { $kvh = $heads }
    if ($fai) { $attn = [math]::Ceiling($layers / $fai) }
    if (-not $kl) { if (-not $emb) { return $null }; $kl = $emb / $heads }
    if (-not $vl) { $vl = $kl }
    return @{ BytesPerToken = [double]($attn * $kvh * ($kl + $vl) * 2); MaxCtx = $maxctx }
}

# --- llama.cpp updater (GitHub releases, Vulkan build) ---
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'
$cacheFile = Join-Path $root '.update-check'
$ghHeaders = @{ 'User-Agent' = 'portable-ai' }
# Optional proxy: put a line like http://127.0.0.1:10808 in proxy.txt next to this file
$netArgs = @{}
$proxyFile = Join-Path $root 'proxy.txt'
if (Test-Path $proxyFile) {
    $px = (Get-Content $proxyFile -TotalCount 1)
    if ($px) { $netArgs['Proxy'] = $px.Trim() }
}
$global:netErr = ''
$global:online = $null

# Is the internet (github.com) reachable? Checked once per start; after a failure, not again for 30 minutes.
function Test-Online {
    try {
        $r = [Net.WebRequest]::Create('https://github.com')
        $r.Method = 'HEAD'
        $r.Timeout = 3500
        if ($netArgs.ContainsKey('Proxy')) { $r.Proxy = New-Object Net.WebProxy($netArgs['Proxy']) }
        $resp = $r.GetResponse()
        $resp.Close()
        return $true
    } catch [Net.WebException] {
        if ($_.Exception.Response) { return $true }
        return $false
    } catch {
        return $false
    }
}
function Get-Online {
    if ($null -eq $global:online) {
        $ff = Join-Path $root '.update-fail'
        if ((Test-Path $ff) -and (((Get-Date) - (Get-Item $ff).LastWriteTime).TotalMinutes -lt 30)) {
            $global:online = $false
        } else {
            Draw-Loading 'Checking internet' 'looking for updates' 1
            $global:online = Test-Online
            if ($global:online) { Remove-Item $ff -Force -ErrorAction SilentlyContinue }
            else { Set-Content -Path $ff -Value ((Get-Date).ToString('o')) -ErrorAction SilentlyContinue }
        }
    }
    return $global:online
}

function Get-LatestRelease($force) {
    $failFile = Join-Path $root '.update-fail'
    # offline? do not make every start wait: after a failed check, skip checking for 30 minutes
    if (-not $force -and (Test-Path $failFile) -and (((Get-Date) - (Get-Item $failFile).LastWriteTime).TotalMinutes -lt 30)) { return $null }
    if (-not $force -and (Test-Path $cacheFile)) {
        $c = ((Get-Content $cacheFile -Raw).Trim()) -split '\|'
        if ($c.Count -ge 3) {
            $age = (Get-Date) - [datetime]::Parse($c[0])
            if ($age.TotalHours -lt 12 -and $age.TotalHours -ge 0) {
                $csz = 0
                if ($c.Count -ge 4) { $csz = [double]$c[3] }
                return [pscustomobject]@{ Tag = $c[1]; Url = $c[2]; Size = $csz }
            }
        }
    }
    if ($force) { $global:online = $null; $global:online = Test-Online }
    if (-not (Get-Online)) { $global:netErr = 'No internet connection.'; return $null }
    # llama.cpp publishes every build (bNNNN) as a pre-release, so /releases/latest points to an old release
    # without binaries. Look at the list of recent releases instead.
    try {
        $rels = Invoke-RestMethod -Uri 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=20' -TimeoutSec 5 -Headers $ghHeaders @netArgs
        foreach ($rel in $rels) {
            if ($rel.draft) { continue }
            if ($rel.tag_name -notmatch '^b\d+$') { continue }
            $asset = $rel.assets | Where-Object { $_.name -match '^llama-.*-bin-win-vulkan-x64\.zip$' } | Select-Object -First 1
            if ($asset) {
                Remove-Item $failFile -Force -ErrorAction SilentlyContinue
                Set-Content -Path $cacheFile -Value ((Get-Date).ToString('o') + '|' + $rel.tag_name + '|' + $asset.browser_download_url + '|' + $asset.size)
                return [pscustomobject]@{ Tag = $rel.tag_name; Url = $asset.browser_download_url; Size = [double]$asset.size }
            }
        }
    } catch { $global:netErr = $_.Exception.Message }
    # Fallback when api.github.com is blocked but github.com works: read the releases feed
    try {
        $atom = Invoke-WebRequest -Uri 'https://github.com/ggml-org/llama.cpp/releases.atom' -UseBasicParsing -TimeoutSec 5 -Headers $ghHeaders @netArgs
        $txt = $atom.Content
        if ($txt -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString($txt) }
        $tags = @([regex]::Matches($txt, 'releases/tag/(b\d+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
        if ($tags.Count -gt 0) {
            $tag = ($tags | Sort-Object { [int]($_ -replace '\D', '') } -Descending | Select-Object -First 1)
            $url = 'https://github.com/ggml-org/llama.cpp/releases/download/' + $tag + '/llama-' + $tag + '-bin-win-vulkan-x64.zip'
            Remove-Item $failFile -Force -ErrorAction SilentlyContinue
            Set-Content -Path $cacheFile -Value ((Get-Date).ToString('o') + '|' + $tag + '|' + $url)
            return [pscustomobject]@{ Tag = $tag; Url = $url; Size = 0 }
        }
    } catch { if (-not $global:netErr) { $global:netErr = $_.Exception.Message } }
    Set-Content -Path $failFile -Value ((Get-Date).ToString('o')) -ErrorAction SilentlyContinue
    return $null
}

# Download with a live progress bar (size, percent, speed). Can resume a partly downloaded file ($resume).
function Download-File($url, $dest, $label, $expected, $resume) {
    $existing = [long]0
    if ($resume -and (Test-Path $dest)) { $existing = [long](Get-Item $dest).Length }
    $req = [Net.HttpWebRequest]::Create($url)
    $req.UserAgent = 'portable-ai'
    $req.Timeout = 30000
    $req.ReadWriteTimeout = 30000
    if ($netArgs.ContainsKey('Proxy')) { $req.Proxy = New-Object Net.WebProxy($netArgs['Proxy']) }
    if ($existing -gt 0) { $req.AddRange($existing) }
    try {
        $resp = $req.GetResponse()
    } catch [Net.WebException] {
        # 416 = the file on disk is already complete
        if ($existing -gt 0 -and $_.Exception.Response -and ([int]$_.Exception.Response.StatusCode -eq 416)) { return }
        throw
    }
    $append = ($existing -gt 0 -and [int]$resp.StatusCode -eq 206)
    if (-not $append) { $existing = 0 }
    $total = [double]$resp.ContentLength
    if ($total -gt 0) { $total += $existing }
    $guess = $false
    if ($total -le 0) {
        # the server did not say how big the file is: use the size from the release info (or a rough guess)
        $guess = $true
        $total = [double]$expected
        if ($total -le 0) { $total = 45MB }
    }
    $in = $resp.GetResponseStream()
    if ($append) {
        $out = New-Object IO.FileStream($dest, [IO.FileMode]::Append, [IO.FileAccess]::Write)
    } else {
        $out = [IO.File]::Create($dest)
    }
    $t0 = Get-Date
    $last = $t0.AddSeconds(-1)
    $done = [double]$existing
    $detail = ''
    $readBuf = New-Object byte[] 262144
    $readTask = $null
    try {
        while ($true) {
            # Cancel: C or Esc while the transfer runs. The read is done in the background so a
            # key can be seen between two chunks (a plain Read would block for the whole chunk).
            if ([Console]::KeyAvailable) {
                $ck = [Console]::ReadKey($true)
                if ($ck.Key -eq 'Escape' -or $ck.Key -eq 'C') {
                    try { $req.Abort() } catch {}
                    Draw-Loading ($label + '  cancelled') 'the part you got is kept' ($done / [math]::Max(1, $total))
                    return $false
                }
            }
            if ($null -eq $readTask) { $readTask = $in.ReadAsync($readBuf, 0, $readBuf.Length) }
            if ($readTask.Wait(150)) {
                $n = $readTask.Result
                $readTask = $null
                if ($n -le 0) { break }
                $out.Write($readBuf, 0, $n)
                $done += $n
            }
            if (((Get-Date) - $last).TotalMilliseconds -ge 60) {
                $last = Get-Date
                $secs = [math]::Max(0.1, ($last - $t0).TotalSeconds)
                $frac = $done / $total
                if ($guess -and $done -gt $total) {
                    # the server did not say the size: grow the total so the bar keeps moving instead of sticking
                    $total = $done * 1.05
                    $frac = $done / $total
                }
                if ($frac -gt 0.99 -and $done -lt $total) { $frac = 0.99 }
                $tt = '{0:N1}' -f ($total / 1MB)
                if ($guess -and $done -gt $total) { $tt = '?' }
                $speed = ($done - $existing) / 1MB / $secs
                $detail = ('{0:N1} / {1} MB    {2:N1} MB/s    C = cancel' -f ($done / 1MB), $tt, $speed)
                Draw-Loading $label $detail $frac
            }
        }
    } catch {
        # a cancelled or dropped connection ends the loop; the part on disk stays (resume works)
        try { $req.Abort() } catch {}
    } finally {
        $out.Close()
        $in.Close()
        $resp.Close()
    }
    Draw-Loading $label ('{0:N1} MB  done' -f ($done / 1MB)) 1
    return $true
}

# C or Esc pressed? (consumes the key). Used while unpacking/installing so an update can be cancelled.
function Test-CancelKey {
    if (-not [Console]::KeyAvailable) { return $false }
    $ck = [Console]::ReadKey($true)
    return ($ck.Key -eq 'Escape' -or $ck.Key -eq 'C')
}
# Unpacks a zip file by file so a key press can cancel between two files. $false = cancelled.
function Expand-ZipCancelable($zipPath, $dest, $label) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $za = [IO.Compression.ZipFile]::OpenRead($zipPath)
    try {
        $cnt = $za.Entries.Count
        $i = 0
        foreach ($en in $za.Entries) {
            if (Test-CancelKey) { return $false }
            $i++
            if (($i % 8) -eq 0) { Draw-Loading $label ('please wait   ' + $i + ' / ' + $cnt + '   C = cancel') (0.5 + 0.3 * $i / [math]::Max(1, $cnt)) }
            $target = Join-Path $dest $en.FullName
            if ($en.Name -eq '') {
                [void][IO.Directory]::CreateDirectory($target)
            } else {
                $dir = Split-Path -Parent $target
                if (-not (Test-Path -LiteralPath $dir)) { [void][IO.Directory]::CreateDirectory($dir) }
                [IO.Compression.ZipFileExtensions]::ExtractToFile($en, $target, $true)
            }
        }
    } finally { $za.Dispose() }
    return $true
}
# Copies every file under $src into $dst, checking the cancel key between files. $false = cancelled.
function Copy-TreeCancelable($src, $dst, $label) {
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File)
    $i = 0
    foreach ($f in $files) {
        if (Test-CancelKey) { return $false }
        $i++
        if (($i % 12) -eq 0) { Draw-Loading $label ('please wait   ' + $i + ' / ' + $files.Count + '   C = cancel') (0.95 + 0.04 * $i / [math]::Max(1, $files.Count)) }
        $rel = $f.FullName.Substring($src.Length).TrimStart('\')
        $to = Join-Path $dst $rel
        $dir = Split-Path -Parent $to
        if (-not (Test-Path -LiteralPath $dir)) { [void][IO.Directory]::CreateDirectory($dir) }
        [IO.File]::Copy($f.FullName, $to, $true)
    }
    return $true
}

function Update-Llama($latest, $localZip) {
    $ErrorActionPreference = 'Stop'
    $zip = Join-Path $env:TEMP 'llama-update.zip'
    $tmp = Join-Path $env:TEMP 'llama-update'
    $new = Join-Path $root 'llama.new'
    $old = Join-Path $root 'llama.old'
    $ok = $false
    try {
        if (Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue) { throw 'Stop the running server first (Esc in the panel).' }
        if ($localZip) {
            $global:sz = ''
            Draw-Loading 'Using the local file' (Split-Path $localZip -Leaf) 1
            $zip = $localZip
        } else {
            $global:sz = ''
            Draw-Loading ('Downloading llama.cpp ' + $latest.Tag) 'connecting...' 0
            if (-not (Download-File $latest.Url $zip ('Downloading llama.cpp ' + $latest.Tag) $latest.Size $false)) {
                # cancelled: the part is kept, the next try continues it
                Clear-Host
                $global:sz = ''
                return
            }
        }
        Draw-Loading 'Unpacking' 'please wait' 0.5
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        if (-not (Expand-ZipCancelable $zip $tmp 'Unpacking')) {
            # cancelled: nothing installed, the downloaded zip is kept for the next try
            foreach ($d in @($tmp)) { if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue } }
            Clear-Host
            $global:sz = ''
            return
        }
        $exeFile = Get-ChildItem $tmp -Recurse -Filter 'llama-server.exe' | Select-Object -First 1
        if (-not $exeFile) { throw 'llama-server.exe was not found in the zip.' }
        Draw-Loading 'Installing' 'replacing the old llama.cpp' 0.95
        foreach ($d in @($new, $old)) { if (Test-Path $d) { Remove-Item $d -Recurse -Force } }
        New-Item -ItemType Directory -Path $new | Out-Null
        if (-not (Copy-TreeCancelable $exeFile.DirectoryName $new 'Installing')) {
            # cancelled: the new folder is thrown away; the old llama.cpp is untouched
            if (Test-Path $new) { Remove-Item $new -Recurse -Force -ErrorAction SilentlyContinue }
            Clear-Host
            $global:sz = ''
            return
        }
        if (Test-Path (Join-Path $root 'llama')) { Rename-Item -Path (Join-Path $root 'llama') -NewName 'llama.old' }
        Rename-Item -Path $new -NewName 'llama'
        if (Test-Path $old) { Remove-Item $old -Recurse -Force }
        $ok = $true
        $instTag = ''
        if ($latest) { $instTag = $latest.Tag } elseif (([string]$localZip) -match 'llama-(b\d+)-') { $instTag = $Matches[1] }
        if ($instTag) { Set-Content -Path (Join-Path $root '.llama-installed') -Value $instTag -ErrorAction SilentlyContinue }
        Draw-Loading 'Updated' 'llama.cpp is up to date' 1
    } catch {
        Show-Header
        Write-Host ''
        Write-Host ('  Update failed: ' + $_.Exception.Message) -ForegroundColor Red
        if ((Test-Path $old) -and -not (Test-Path (Join-Path $root 'llama'))) { Rename-Item -Path $old -NewName 'llama' }
        if (-not $localZip) {
            Write-Host '  Manual way: open https://github.com/ggml-org/llama.cpp/releases , take the newest bNNNN,' -ForegroundColor Yellow
            Write-Host '  download llama-bNNNN-bin-win-vulkan-x64.zip, put it next to start.bat, then press U.' -ForegroundColor Yellow
        }
    }
    if ($ok -and $localZip) { Remove-Item $localZip -Force -ErrorAction SilentlyContinue }
    foreach ($d in @($tmp, (Join-Path $env:TEMP 'llama-update.zip'))) { if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue } }
    if ($ok) { Start-Sleep -Seconds 2 } else { Start-Sleep -Seconds 6 }
    # wipe the whole screen so the next screen starts clean
    Clear-Host
    $global:sz = ''
}

# --- the app updates itself from the GitHub repo (start.bat) ---
# Reads the version line of the file on the repo, compares it with this one, and replaces
# start.bat (with a backup) after the user says yes.
function Get-AppLatest {
    if (-not (Get-Online)) { return $null }
    try {
        $r = Invoke-WebRequest -Uri $global:appRepoRaw -UseBasicParsing -TimeoutSec 8 -Headers $ghHeaders @netArgs
        $txt = $r.Content
        if ($txt -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString($txt) }
        $txt = [string]$txt
        if ($txt.IndexOf('#PS_START') -lt 0) { return $null }
        $ver = ''
        $m = [regex]::Match($txt, "\`$global:appVersion = '([^']+)'")
        if ($m.Success) { $ver = $m.Groups[1].Value }
        return [pscustomobject]@{ Ver = $ver; Text = $txt }
    } catch { return $null }
}
# $force: the user pressed U (always asks). $silent: at startup, only when the repo has a NEWER version.
function Update-App($force, $silent) {
    $latest = Get-AppLatest
    if (-not $latest) {
        if ($force) { Show-Notice @('Could not reach GitHub.', 'No internet, or the repo is not reachable.') 'Yellow' }
        return $false
    }
    $cur = $global:appVersion
    $isNew = $false
    if ($latest.Ver -and ([version]$latest.Ver -gt [version]$cur)) { $isNew = $true }
    if (-not $isNew -and -not $silent) {
        # same version number: the content may still differ (a small fix)
        $self = $global:selfPath
        if ($self -and (Test-Path -LiteralPath $self)) {
            $old = [IO.File]::ReadAllText($self)
            if ($old.TrimEnd() -ne $latest.Text.TrimEnd()) { $isNew = $true }
        }
    }
    if (-not $isNew) {
        if ($force) { Show-Notice @('The app is up to date.', ('Version ' + $cur)) 'Green' }
        return $false
    }
    $vTxt = $latest.Ver
    if (-not $vTxt) { $vTxt = 'newer' }
    if (-not $silent) {
        if (-not (Confirm-Update 'A new version of the app is available' ('you have ' + $cur + '   -   new: ' + $vTxt) 'Update')) { return $false }
    }
    $self = $global:selfPath
    if (-not $self -or -not (Test-Path -LiteralPath $self)) {
        Show-Notice @('Cannot find start.bat itself.', 'Put it back next to this window and try again.') 'Red'
        return $false
    }
    try {
        $bak = $self + '.bak'
        [IO.File]::WriteAllText($bak, [IO.File]::ReadAllText($self), (New-Object Text.UTF8Encoding $false))
        # write next to it first, then swap, so a failed download never leaves a half file
        $tmpNew = $self + '.new'
        [IO.File]::WriteAllText($tmpNew, $latest.Text, (New-Object Text.UTF8Encoding $false))
        Move-Item -LiteralPath $tmpNew -Destination $self -Force
        # the new version is in place: drop older backups (this one and any leftover)
        foreach ($b in @(Get-ChildItem (Split-Path -Parent $self) -Filter ((Split-Path -Leaf $self) + '.bak*') -ErrorAction SilentlyContinue)) {
            try { if ($b.LastWriteTime -lt (Get-Date).AddMinutes(-1)) { Remove-Item -LiteralPath $b.FullName -Force -ErrorAction SilentlyContinue } } catch {}
        }
        Show-Notice @('The app was updated.', ('Version ' + $vTxt), '', 'Start it again to use the new version.') 'Green'
        return $true
    } catch {
        Show-Notice @('The update failed:', $_.Exception.Message) 'Red'
        return $false
    }
}

# --- kiwix-tools: find, install, update ---
function Get-KiwixExe {
    $kd = Join-Path $root 'kiwix'
    if (-not (Test-Path $kd)) { return $null }
    return (Get-ChildItem $kd -Recurse -Filter 'kiwix-serve.exe' -ErrorAction SilentlyContinue | Select-Object -First 1)
}
# latest kiwix-tools for Windows: @{ Ver = '3.8.0'; File = 'kiwix-tools_win-x86_64-3.8.0.zip' } or $null (cached for 12 hours)
function Get-KiwixLatest {
    $chkFile = Join-Path $root '.kiwix-check'
    if (Test-Path $chkFile) {
        $c = ((Get-Content $chkFile -Raw).Trim()) -split '\|'
        if ($c.Count -ge 3) {
            $age = (Get-Date) - [datetime]::Parse($c[0])
            if ($age.TotalHours -lt 12 -and $age.TotalHours -ge 0) { return @{ Ver = $c[1]; File = $c[2] } }
        }
    }
    if (-not (Get-Online)) { return $null }
    try {
        Draw-Loading 'Checking kiwix-tools' 'latest version' 1
        $r = Invoke-WebRequest -Uri 'https://download.kiwix.org/release/kiwix-tools/' -UseBasicParsing -TimeoutSec 8 -Headers $ghHeaders @netArgs
        $txt = $r.Content
        if ($txt -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString($txt) }
        $best = $null
        foreach ($m in [regex]::Matches([string]$txt, 'href="(kiwix-tools_win-x86_64-(\d+\.\d+\.\d+)(?:-\d+)?\.zip)"')) {
            $v = [version]$m.Groups[2].Value
            if (-not $best -or $v -gt $best.V) { $best = @{ V = $v; File = $m.Groups[1].Value } }
        }
        if ($best) {
            Set-Content -Path $chkFile -Value ((Get-Date).ToString('o') + '|' + $best.V.ToString() + '|' + $best.File)
            return @{ Ver = $best.V.ToString(); File = $best.File }
        }
    } catch {}
    return $null
}
# downloads kiwix-tools and copies it into $destDir (creates it). Returns $true on success.
function Install-Kiwix($k, $destDir, $verb) {
    $zip = Join-Path $env:TEMP 'kiwix-update.zip'
    $tmp = Join-Path $env:TEMP 'kiwix-update'
    $ok = $false
    try {
        Stop-Wiki
        $global:sz = ''
        Draw-Loading ('Downloading kiwix-tools ' + $k.Ver) 'connecting...' 0
        if (-not (Download-File ('https://download.kiwix.org/release/kiwix-tools/' + $k.File) $zip ('Downloading kiwix-tools ' + $k.Ver) (25MB) $false)) {
            Show-Notice @('The download was cancelled.', 'Nothing was changed.') 'Yellow'
            return $false
        }
        Draw-Loading 'Unpacking' 'please wait' 0.5
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        if (-not (Expand-ZipCancelable $zip $tmp 'Unpacking')) {
            if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
            Clear-Host
            $global:sz = ''
            return $false
        }
        $nx = Get-ChildItem $tmp -Recurse -Filter 'kiwix-serve.exe' | Select-Object -First 1
        if (-not $nx) { throw 'kiwix-serve.exe was not found in the zip.' }
        Draw-Loading 'Installing' 'kiwix-tools' 0.95
        if (-not (Test-Path $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        if (-not (Copy-TreeCancelable $nx.DirectoryName $destDir 'Installing')) {
            Clear-Host
            $global:sz = ''
            return $false
        }
        Set-Content -Path (Join-Path $root '.kiwix-installed') -Value $k.Ver
        Draw-Loading 'Done' ('kiwix-tools ' + $k.Ver) 1
        Start-Sleep -Seconds 1
        $ok = $true
    } catch {
        Show-Notice @(('kiwix-tools ' + $verb + ' failed:'), $_.Exception.Message, '', 'Nothing was changed. You can try again from the Wikis screen (Z).') 'Red'
    }
    foreach ($d in @($tmp, $zip)) { if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue } }
    Clear-Host
    $global:sz = ''
    return $ok
}
# kiwix-tools missing: ask to install it. $manual = the user asked for it (always asks); otherwise asks once only.
function Offer-KiwixInstall($manual) {
    if (Get-KiwixExe) { return $true }
    $declF = Join-Path $root '.kiwix-install-declined'
    if (-not $manual -and (Test-Path $declF)) { return $false }
    if (-not (Get-Online)) {
        if ($manual) { Show-Notice @('No internet connection.', 'kiwix-tools cannot be downloaded now.') 'Yellow' }
        return $false
    }
    $k = Get-KiwixLatest
    if (-not $k) {
        if ($manual) { Show-Notice @('Could not reach download.kiwix.org.', 'Try again later.') 'Yellow' }
        return $false
    }
    if (Confirm-Update 'kiwix-tools is not installed' ('It is needed to use wikis (offline Wikipedia). Version ' + $k.Ver + ', about 25 MB.') 'Install') {
        return (Install-Kiwix $k (Join-Path $root 'kiwix') 'install')
    }
    if (-not $manual) { Set-Content -Path $declF -Value 'declined' -ErrorAction SilentlyContinue }
    return $false
}
# kiwix-tools installed: offer a newer version. $force = the user asked (ignores an earlier Cancel, says when up to date)
function Update-KiwixIfNeeded($force) {
    $exeK = Get-KiwixExe
    if (-not $exeK) { return }
    $k = Get-KiwixLatest
    if (-not $k) {
        if ($force) { Show-Notice @('Could not check for a new kiwix-tools.', 'No internet, or download.kiwix.org is not reachable.') 'Yellow' }
        return
    }
    $inst = [version]'0.0.0'
    $vo = & $exeK.FullName --version 2>&1 | Out-String
    if ($vo -match 'kiwix-serve\s+(\d+\.\d+\.\d+)') { $inst = [version]$Matches[1] }
    $instFile = Join-Path $root '.kiwix-installed'
    if (Test-Path $instFile) {
        $sv = (Get-Content $instFile -Raw).Trim()
        if ($sv -match '^\d+\.\d+\.\d+$' -and [version]$sv -gt $inst) { $inst = [version]$sv }
    }
    if ([version]$k.Ver -le $inst) {
        if ($force) { Show-Notice @('kiwix-tools is up to date.', ('Version ' + $inst.ToString())) 'Green' }
        return
    }
    $declK = Join-Path $root '.kiwix-declined'
    if (-not $force -and (Test-Path $declK) -and ((Get-Content $declK -Raw).Trim() -eq $k.Ver)) { return }
    if (-not (Confirm-Update ('New kiwix-tools ' + $k.Ver + ' is available') ('you have ' + $inst.ToString()) 'Update')) {
        if (-not $force) { Set-Content -Path $declK -Value $k.Ver -ErrorAction SilentlyContinue }
        return
    }
    [void](Install-Kiwix $k $exeK.DirectoryName 'update')
}

# --- Wikis (.zim files): search the Kiwix library and download ---
function Get-ZimFolder {
    $d = Join-Path $root 'kiwix'
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    return $d
}
function Format-Size($bytes) {
    if ($bytes -ge 1GB) { return ('{0:N1} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N0} MB' -f ($bytes / 1MB)) }
    if ($bytes -gt 0) { return ('{0:N0} KB' -f ($bytes / 1KB)) }
    return '? MB'
}
function Get-WebText($url) {
    $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20 -Headers $ghHeaders @netArgs
    $t = $r.Content
    if ($t -is [byte[]]) { $t = [Text.Encoding]::UTF8.GetString($t) }
    return [string]$t
}
# The official catalog (OPDS feed of library.kiwix.org)
function Get-ZimCatalog($lang, $query) {
    $url = 'https://library.kiwix.org/catalog/v2/entries?count=40'
    if ($lang) { $url += '&lang=' + $lang }
    if ($query) { $url += '&q=' + [Uri]::EscapeDataString($query) }
    $txt = Get-WebText $url
    $res = @()
    foreach ($m in [regex]::Matches($txt, '(?is)<entry>.*?</entry>')) {
        $e = $m.Value
        $link = ''
        $len = [double]0
        foreach ($lm in [regex]::Matches($e, '(?is)<link\b[^>]*>')) {
            $tag = $lm.Value
            if ($tag -match 'application/x-zim') {
                $h = [regex]::Match($tag, 'href="([^"]+)"')
                $l2 = [regex]::Match($tag, 'length="(\d+)"')
                if ($h.Success) { $link = $h.Groups[1].Value }
                if ($l2.Success) { $len = [double]$l2.Groups[1].Value }
                break
            }
        }
        if (-not $link) { continue }
        $url2 = $link -replace '\.meta4$', ''
        if ($url2 -notmatch '^https?://') { $url2 = 'https://library.kiwix.org' + $url2 }
        $title = [Net.WebUtility]::HtmlDecode(([regex]::Match($e, '(?is)<title>(.*?)</title>').Groups[1].Value)).Trim()
        $lg = ([regex]::Match($e, '(?is)<language>(.*?)</language>').Groups[1].Value).Trim()
        $file = ($url2 -split '/')[-1]
        $res += [pscustomobject]@{ Title = $title; Lang = $lg; Url = $url2; Size = $len; File = $file }
    }
    return $res
}
# Fallback when the catalog is not reachable: the file listing of download.kiwix.org/zim/<category>/
function Get-ZimListing($category, $query) {
    $base = 'https://download.kiwix.org/zim/' + $category + '/'
    $txt = Get-WebText $base
    $res = @()
    $seen = @{}
    foreach ($m in [regex]::Matches($txt, '(?is)href="([^"/]+\.zim)"[^<]*</a>(.{0,200}?)(?=<a |</pre>|</tr>|$)')) {
        $f = $m.Groups[1].Value
        $rest = $m.Groups[2].Value
        $sz = [double]0
        $sm = [regex]::Match($rest, '(\d+(?:\.\d+)?)\s*([KMGT])\b')
        if ($sm.Success) {
            $mult = @{ K = 1KB; M = 1MB; G = 1GB; T = 1TB }[$sm.Groups[2].Value]
            $sz = [double]$sm.Groups[1].Value * $mult
        }
        if ($query -and ($f -notlike ('*' + $query + '*'))) { continue }
        # keep only the newest file of each series (name without the date)
        $series = $f -replace '_\d{4}-\d{2}\.zim$', ''
        if ($seen.ContainsKey($series)) { continue }
        $seen[$series] = 1
        $res += [pscustomobject]@{ Title = ($f -replace '\.zim$', ''); Lang = ''; Url = ($base + $f); Size = $sz; File = $f }
    }
    return $res
}
function Save-Zim($z) {
    $dir = Get-ZimFolder
    $dest = Join-Path $dir $z.File
    if (Test-Path $dest) {
        Show-Notice @('This wiki is already downloaded:', $z.File) 'Yellow'
        return
    }
    $size = [double]$z.Size
    try {
        $drv = New-Object IO.DriveInfo($root.Substring(0, 1))
        if ($drv.DriveFormat -eq 'FAT32' -and $size -ge 4GB) {
            Show-Notice @('This drive is formatted as FAT32.', 'FAT32 cannot store files of 4 GB or more,', ('and this wiki is ' + (Format-Size $size) + '.'), '', 'Choose a smaller wiki (for example a "mini" or "nopic" one),', 'or format the drive as exFAT.') 'Red'
            return
        }
        $have = [double]0
        if (Test-Path ($dest + '.part')) { $have = [double](Get-Item ($dest + '.part')).Length }
        if ($size -gt 0 -and $drv.AvailableFreeSpace -lt (($size - $have) + 100MB)) {
            Show-Notice @('Not enough free space on this drive.', ('Needed: ' + (Format-Size $size) + '    Free: ' + (Format-Size $drv.AvailableFreeSpace))) 'Red'
            return
        }
    } catch {}
    if (-not (Confirm-Update ('Download ' + (Get-ZimLabel $z) + '?') ((Format-Size $size) + '  ->  kiwix folder') 'Download')) { return }
    try {
        $global:sz = ''
        Draw-Loading 'Downloading wiki' 'connecting...' 0
        if (-not (Download-File $z.Url ($dest + '.part') 'Downloading wiki' $size $true)) {
            Show-Notice @('The download was cancelled.', 'Start it again and it continues from where it stopped.') 'Yellow'
            return
        }
        Move-Item -LiteralPath ($dest + '.part') -Destination $dest -Force
        Clear-Host
        $global:sz = ''
        Show-Notice @('Download finished.', $z.File, '', 'It is found automatically. Turn on Wiki (W) in the menu to use it.') 'Green'
    } catch {
        Clear-Host
        $global:sz = ''
        Show-Notice @('The download was interrupted:', $_.Exception.Message, '', 'Start it again and it continues from where it stopped.') 'Red'
    }
}
function Invoke-ZimSearch($preset) {
    if (-not (Get-Online)) {
        Show-Notice @('No internet connection.', 'Wikis can only be searched and downloaded online.') 'Yellow'
        return
    }
    $langNames = 'Persian', 'English', 'Arabic', 'Turkish', 'Russian', 'German', 'French', 'Spanish', 'Chinese', 'Japanese', 'Hindi', 'Urdu', 'All languages'
    $langCodes = 'fas', 'eng', 'ara', 'tur', 'rus', 'deu', 'fra', 'spa', 'zho', 'jpn', 'hin', 'urd', ''
    $li = -1
    if ($preset) { $li = [array]::IndexOf($langCodes, $preset) }
    if ($li -lt 0) { $li = Pick-List 'Wikis: choose a language' 'Search the official Kiwix library' $langNames 'Enter select    Esc back' }
    if ($li -lt 0) { return }
    $q = Read-Line ('Search in ' + $langNames[$li] + ' wikis') 'Words (empty = show everything):'
    Draw-Loading 'Searching the Kiwix library' $q 0.5
    $res = @()
    $err = ''
    try { $res = @(Get-ZimCatalog $langCodes[$li] $q) } catch { $err = $_.Exception.Message }
    if ($res.Count -eq 0) {
        # catalog failed or empty: try the plain file listing, by category
        $cats = 'wikipedia', 'wikivoyage', 'wikibooks', 'wiktionary', 'wikiversity', 'wikiquote', 'wikisource', 'stack_exchange'
        $msg = 'Nothing found in the catalog. Try the file listing?'
        if ($err) { $msg = 'The catalog is not reachable. Use the file listing?' }
        $ci = Pick-List $msg 'Pick a category (the search words filter the file names)' $cats 'Enter select    Esc back'
        if ($ci -lt 0) { return }
        Draw-Loading 'Reading the file listing' $cats[$ci] 0.5
        try { $res = @(Get-ZimListing $cats[$ci] $q) } catch { $err = $_.Exception.Message }
    }
    if ($res.Count -eq 0) {
        $m2 = 'Nothing found.'
        if ($err) { $m2 = 'Could not reach the Kiwix servers: ' + $err }
        Show-Notice @($m2, 'Try other words, another language, or try again later.') 'Yellow'
        return
    }
    $texts = @()
    $haveNames = @{}
    foreach ($p in (Get-WikiInfo).Zims) { $haveNames[[IO.Path]::GetFileName($p).ToLowerInvariant()] = 1 }
    foreach ($z in $res) {
        $lg = ''
        if ($z.Lang) { $lg = '  [' + $z.Lang + ']' }
        $have = ''
        if ($haveNames.ContainsKey($z.File.ToLowerInvariant())) { $have = '   ' + ([string][char]0x2713) + ' saved' }
        $lab = Get-ZimLabel $z
        if ($lab.Length -gt 44) { $lab = $lab.Substring(0, 44) }
        $texts += ($lab.PadRight(46) + (Format-Size $z.Size).PadLeft(9) + $lg + $have)
    }
    while ($true) {
        $i = Pick-List ('Wikis: ' + $res.Count + ' found') 'Enter = download    Esc = back' $texts 'Enter download    Esc back'
        if ($i -lt 0) { return }
        Save-Zim $res[$i]
    }
}
# A label the console can show: RTL (Persian/Arabic) titles break alignment, so use the Latin file name for them.
function Get-ZimLabel($z) {
    $t = [string]$z.Title
    if ($t -notmatch '[^\x20-\x7E]') { return $t }
    $f = ([string]$z.File) -replace '\.zim$', '' -replace '_\d{4}-\d{2}$', ''
    return $f
}
function Show-ZimLibrary {
    while ($true) {
        $kx = Get-KiwixExe
        $wi = Get-WikiInfo
        $opts = @('Persian wikis (quick list)', 'Search and download wikis (.zim files)')
        if ($kx) { $opts += 'Update kiwix-tools' } else { $opts += 'Install kiwix-tools (needed to use wikis)' }
        $opts += 'Open the kiwix folder (your .zim files)'
        $opts += 'Back'
        $sub = (Get-WikiSummary $wi)
        if ($kx) { $sub = ('kiwix-tools ' + (Get-KiwixVersion $kx) + '  ' + $dot + '  ' + $sub) }
        $i = Pick-List 'Wikis (offline Wikipedia and more)' $sub $opts 'Enter select    Esc back'
        if ($i -lt 0 -or $i -eq 4) { return }
        if ($i -eq 0) { Invoke-ZimSearch 'fas' }
        elseif ($i -eq 1) { Invoke-ZimSearch }
        elseif ($i -eq 2) {
            if ($kx) { Update-KiwixIfNeeded $true } else { [void](Offer-KiwixInstall $true) }
        }
        elseif ($i -eq 3) { Start-Process explorer.exe (Get-ZimFolder) }
    }
}

# --- llama.cpp missing? Download it (or install a zip that lies next to start.bat) ---
if (-not (Test-Path (Join-Path $root 'llama\llama-server.exe'))) {
    $lz = Get-ChildItem $root -Filter 'llama-*-bin-win-vulkan-x64.zip' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($lz) {
        Update-Llama $null $lz.FullName
    } else {
        Remove-Item (Join-Path $root '.update-fail') -Force -ErrorAction SilentlyContinue
        $global:online = $null
        $rel0 = $null
        if (Get-Online) { $rel0 = Get-LatestRelease $true }
        if ($rel0) {
            $szTxt = ''
            if ($rel0.Size -gt 0) { $szTxt = '  -  download ' + [math]::Round($rel0.Size / 1MB) + ' MB' }
            if (Confirm-Update 'llama.cpp was not found' ('Download ' + $rel0.Tag + ' now?' + $szTxt) 'Install') {
                Update-Llama $rel0 $null
            }
        } else {
            Show-Header
            Write-Host ''
            Write-Host '  llama.cpp was not found (the llama folder is missing) and there is no internet.' -ForegroundColor Red
            Write-Host '  Connect to the internet and start again, or download the newest' -ForegroundColor Yellow
            Write-Host '  llama-bNNNN-bin-win-vulkan-x64.zip from https://github.com/ggml-org/llama.cpp/releases' -ForegroundColor Yellow
            Write-Host '  and put it next to start.bat.' -ForegroundColor Yellow
            Write-Host ''
        }
    }
    if (-not (Test-Path (Join-Path $root 'llama\llama-server.exe'))) {
        Write-Host '  Cannot continue without llama.cpp.' -ForegroundColor Red
        exit 1
    }
}

# --- Find models (the models folder is created when it is missing) ---
$modelsDir = Join-Path $root 'models'
$modelsNew = $false
if (-not (Test-Path $modelsDir)) {
    New-Item -ItemType Directory -Path $modelsDir -Force | Out-Null
    $modelsNew = $true
}
$files = @(Get-ChildItem $modelsDir -Filter *.gguf -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike 'mmproj*' } | Sort-Object Name)
if ($files.Count -eq 0) {
    if ($modelsNew) { Start-Process explorer.exe $modelsDir }
    Show-Notice @('No model found.', '', 'Put model files (.gguf) in the "models" folder next to start.bat,', 'then start the program again.', '', 'Models: huggingface.co  (search for "GGUF")') 'Yellow'
    Clear-Host
    exit 0
}

function Find-Mmproj($m) {
    $prefix = (($m.BaseName -split '[-_]') | Select-Object -First 2) -join '-'
    Get-ChildItem 'models' -Filter 'mmproj*.gguf' | Where-Object { $_.Name -like "*$prefix*" } | Select-Object -First 1
}


function Select-Option($title, $options, $start, $sub) {
    Set-Block ($options.Count + 9)
    Show-Header
    Write-Host ('  ' + $sub) -ForegroundColor Yellow
    Write-Host ''
    [Console]::CursorVisible = $false
    $h = $options.Count + 4
    1..$h | ForEach-Object { Write-Host '' }
    $t = [Console]::CursorTop - $h
    $w2 = $global:cw
    $s = $start
    $hint2 = "  $up/$down move    Enter select    Esc back"
    while ($true) {
        [Console]::SetCursorPosition(0, $t)
        Write-Host (('  ' + $title).PadRight($w2)) -ForegroundColor DarkYellow
        Write-Host (''.PadRight($w2))
        for ($i = 0; $i -lt $options.Count; $i++) {
            if ($i -eq $s) {
                Write-Host (('  ' + $mark + ' ' + $options[$i].Name).PadRight($w2)) -ForegroundColor Yellow
            } else {
                Write-Host (('    ' + $options[$i].Name).PadRight($w2)) -ForegroundColor DarkGray
            }
        }
        Write-Host (''.PadRight($w2))
        Write-Host ($hint2.PadRight($w2)) -ForegroundColor DarkGray
        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 80
            if (Test-Resized) { return (Select-Option $title $options $s $sub) }
        }
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow'   { $s = ($s - 1 + $options.Count) % $options.Count }
            'DownArrow' { $s = ($s + 1) % $options.Count }
            'Enter'     { [Console]::CursorVisible = $true; return $s }
            'Escape'    { [Console]::CursorVisible = $true; return -1 }
        }
    }
}


# --- Image generation (Z-Image-Turbo through stable-diffusion.cpp) ---
function Invoke-ImageGen {
    $model = [pscustomobject]@{ BaseName = 'Image generation (Z-Image)' }
    $dir = Join-Path $root 'models\image'
    $sd   = Get-ChildItem $dir -Recurse -File | Where-Object { $_.Name -in 'sd-cli.exe', 'sd.exe' } | Select-Object -First 1
    $diff = Get-ChildItem $dir -Recurse -Filter '*.gguf' | Where-Object { $_.Name -match 'z[_-]image' } | Select-Object -First 1
    $vae  = Get-ChildItem $dir -Recurse -Filter '*.safetensors' | Sort-Object { $_.Name -ne 'ae.safetensors' } | Select-Object -First 1
    $llm  = Get-ChildItem (Join-Path $root 'models') -Filter '*.gguf' | Where-Object { $_.Name -match 'Qwen3-4B-Instruct-2507' } | Sort-Object Name | Select-Object -First 1

    $missing = @()
    if (-not $sd)   { $missing += 'sd-cli.exe (stable-diffusion.cpp, Vulkan build) inside models\image' }
    if (-not $diff) { $missing += 'z_image_turbo-*.gguf inside models\image' }
    if (-not $vae)  { $missing += 'ae.safetensors inside models\image' }
    if (-not $llm)  { $missing += 'Qwen3-4B-Instruct-2507-*.gguf inside models' }
    if ($missing.Count -gt 0) {
        Show-Header
        Write-Host '  Image generation: missing files' -ForegroundColor Red
        foreach ($m in $missing) { Write-Host ('   - ' + $m) -ForegroundColor DarkGray }
        Write-Host ''
        Write-Host '  Press Enter to go back' -NoNewline; [void][Console]::ReadLine()
        return
    }

    $sizes = @(
        [pscustomobject]@{ Name = '512 x 512    fast';       W = 512;  H = 512 },
        [pscustomobject]@{ Name = '768 x 768';                W = 768;  H = 768 },
        [pscustomobject]@{ Name = '1024 x 1024  slow';        W = 1024; H = 1024 },
        [pscustomobject]@{ Name = '1024 x 512   wide';        W = 1024; H = 512 },
        [pscustomobject]@{ Name = '512 x 1024   tall';        W = 512;  H = 1024 }
    )
    $outDir = Join-Path $root 'outputs'
    if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir | Out-Null }

    while ($true) {
        Show-Header
        Write-Host '  Image generation (Z-Image-Turbo)' -ForegroundColor Green
        Write-Host '  Describe the image in English (works best). Empty line = back.' -ForegroundColor DarkGray
        Write-Host ''
        Write-Host '  Prompt: ' -NoNewline; $prompt = [Console]::ReadLine()
        if (-not $prompt -or -not $prompt.Trim()) { return }
        $prompt = $prompt.Replace('"', "'")

        $si = Select-Option 'Image size' $sizes 0 ''
        if ($si -lt 0) { return }
        $W = $sizes[$si].W; $H = $sizes[$si].H
        $out = Join-Path $outDir ('img_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.png')

        $a = @('--diffusion-model', $diff.FullName, '--vae', $vae.FullName, '--llm', $llm.FullName,
               '-p', $prompt, '--cfg-scale', '1.0', '--steps', '8',
               '--offload-to-cpu', '--diffusion-fa', '-H', "$H", '-W', "$W", '-o', $out)
        if ([math]::Max($W, $H) -ge 1024) { $a += '--vae-tiling' }

        Show-Header
        Write-Host ('  ' + $prompt) -ForegroundColor Green
        Write-Host ("  $W x $H  $dot  8 steps") -ForegroundColor DarkGray
        Write-Host ''
        & $sd.FullName @a
        Write-Host ''
        if (Test-Path $out) {
            Write-Host ('  Saved: ' + $out) -ForegroundColor Green
            Start-Process $out
        } else {
            Write-Host '  No image was produced. Read the messages above.' -ForegroundColor Red
        }
        Write-Host ''
        Write-Host '  Enter = another image, q = back to the menu: ' -NoNewline; $again = [Console]::ReadLine()
        if ($again -match '^[qQ]') { return }
    }
}


# --- Translation language panel (restarts the model with the chosen direction) ---
$global:langs = @(
    [pscustomobject]@{ Name = 'English';    Code = 'en' },
    [pscustomobject]@{ Name = 'Persian';    Code = 'fa' },
    [pscustomobject]@{ Name = 'Arabic';     Code = 'ar' },
    [pscustomobject]@{ Name = 'Turkish';    Code = 'tr' },
    [pscustomobject]@{ Name = 'Russian';    Code = 'ru' },
    [pscustomobject]@{ Name = 'German';     Code = 'de' },
    [pscustomobject]@{ Name = 'French';     Code = 'fr' },
    [pscustomobject]@{ Name = 'Spanish';    Code = 'es' },
    [pscustomobject]@{ Name = 'Italian';    Code = 'it' },
    [pscustomobject]@{ Name = 'Portuguese'; Code = 'pt' },
    [pscustomobject]@{ Name = 'Chinese';    Code = 'zh' },
    [pscustomobject]@{ Name = 'Japanese';   Code = 'ja' },
    [pscustomobject]@{ Name = 'Korean';     Code = 'ko' },
    [pscustomobject]@{ Name = 'Hindi';      Code = 'hi' },
    [pscustomobject]@{ Name = 'Urdu';       Code = 'ur' }
)
$global:langFile = Join-Path $root '.translate-lang'
$global:tplPath  = Join-Path $env:TEMP 'translategemma.jinja'
$global:srcIdx = 0
$global:tgtIdx = 1
if (Test-Path $global:langFile) {
    $sv = ((((Get-Content $global:langFile -TotalCount 1) + '')).Trim()) -split '>'
    if ($sv.Count -eq 2) {
        $ia = -1; $ib = -1
        for ($i = 0; $i -lt $global:langs.Count; $i++) {
            if ($global:langs[$i].Code -eq $sv[0]) { $ia = $i }
            if ($global:langs[$i].Code -eq $sv[1]) { $ib = $i }
        }
        if ($ia -ge 0 -and $ib -ge 0 -and $ia -ne $ib) { $global:srcIdx = $ia; $global:tgtIdx = $ib }
    }
}

function Write-TransTemplate($si, $ti) {
    $s = $global:langs[$si]
    $t = $global:langs[$ti]
    $tpl = @'
{{ bos_token }}{% for m in messages %}{% if m['role'] == 'user' %}<start_of_turn>user
You are a professional __SRC__ (__SC__) to __TGT__ (__TC__) translator. Your goal is to accurately convey the meaning and nuances of the original __SRC__ text while adhering to __TGT__ grammar, vocabulary, and cultural sensitivities.
Produce only the __TGT__ translation, without any additional explanations or commentary. Please translate the following __SRC__ text into __TGT__:


{{ m['content'] | trim }}<end_of_turn>
{% elif m['role'] == 'assistant' %}<start_of_turn>model
{{ m['content'] | trim }}<end_of_turn>
{% endif %}{% endfor %}{% if add_generation_prompt %}<start_of_turn>model
{% endif %}
'@
    $tpl = $tpl -replace "`r`n", "`n"
    $tpl = $tpl.Replace('__SRC__', $s.Name).Replace('__SC__', $s.Code).Replace('__TGT__', $t.Name).Replace('__TC__', $t.Code)
    [IO.File]::WriteAllText($global:tplPath, $tpl, (New-Object Text.UTF8Encoding $false))
    Set-Content -Path $global:langFile -Value ($s.Code + '>' + $t.Code)
}

$global:wikiScript = @'
param([int]$Port = 8082, [string]$Kiwix = 'http://127.0.0.1:8081')

function Get-Http($url) {
    $r = [Net.WebRequest]::Create($url)
    $r.Proxy = $null
    $r.Timeout = 30000
    $resp = $r.GetResponse()
    $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
    $t = $sr.ReadToEnd()
    $sr.Close()
    $resp.Close()
    return $t
}
function Clean-Text($s) {
    $s = [regex]::Replace($s, '(?is)<(script|style|head)[^>]*>.*?</\1>', ' ')
    $s = [regex]::Replace($s, '(?i)<br\s*/?>|</p>|</div>|</li>|</h\d>|</tr>', "`n")
    $s = [regex]::Replace($s, '<[^>]+>', ' ')
    $s = [Net.WebUtility]::HtmlDecode($s)
    $s = [regex]::Replace($s, '[ \t\r\f\v]+', ' ')
    $s = [regex]::Replace($s, '\s*\n\s*', "`n")
    return $s.Trim()
}
function Get-Books {
    $books = @()
    $t = Get-Http ($Kiwix + '/catalog/v2/entries?count=100')
    foreach ($m in [regex]::Matches($t, '(?is)<entry>.*?</entry>')) {
        $e = $m.Value
        $n = [regex]::Match($e, '(?is)<name>(.*?)</name>')
        $ti = [regex]::Match($e, '(?is)<title>(.*?)</title>')
        if ($n.Success) {
            $books += [pscustomobject]@{ Name = $n.Groups[1].Value.Trim(); Title = [Net.WebUtility]::HtmlDecode($ti.Groups[1].Value.Trim()) }
        }
    }
    return $books
}
function Normalize-Fa($s) {
    # Arabic yeh/kaf to Persian, half-space to space, strip diacritics
    $s = $s.Replace([string][char]0x064A, [string][char]0x06CC).Replace([string][char]0x0643, [string][char]0x06A9).Replace([string][char]0x200C, ' ')
    $s = [regex]::Replace($s, ('[' + [char]0x064B + '-' + [char]0x0652 + ']'), '')
    return $s.Trim()
}
function Search-Book($b, $q, $limit) {
    $res = @()
    $enc = [Uri]::EscapeDataString($q)
    try {
        $t = Get-Http ($Kiwix + '/search?content=' + [Uri]::EscapeDataString($b.Name) + '&pattern=' + $enc + '&pageLength=' + $limit + '&format=xml')
        foreach ($m in [regex]::Matches($t, '(?is)<item>.*?</item>')) {
            $it = $m.Value
            $title = [Net.WebUtility]::HtmlDecode(([regex]::Match($it, '(?is)<title>(.*?)</title>').Groups[1].Value)).Trim()
            $link = ([regex]::Match($it, '(?is)<link>(.*?)</link>').Groups[1].Value).Trim()
            $desc = Clean-Text ([regex]::Match($it, '(?is)<description>(.*?)</description>').Groups[1].Value)
            $link = [regex]::Replace($link, '^https?://[^/]+', '')
            if ($desc.Length -gt 300) { $desc = $desc.Substring(0, 300) + '...' }
            $res += [pscustomobject]@{ Title = $title; Link = $link; Desc = $desc; Book = $b.Name }
        }
        if ($res.Count -eq 0) {
            # older kiwix-serve builds answer with an HTML page instead of XML
            $t = Get-Http ($Kiwix + '/search?content=' + [Uri]::EscapeDataString($b.Name) + '&pattern=' + $enc + '&pageLength=' + $limit)
            foreach ($m in [regex]::Matches($t, '(?is)<a href="(/content/[^"]+)"[^>]*>(.*?)</a>')) {
                $res += [pscustomobject]@{ Title = (Clean-Text $m.Groups[2].Value); Link = $m.Groups[1].Value; Desc = ''; Book = $b.Name }
                if ($res.Count -ge $limit) { break }
            }
        }
    } catch {}
    return $res
}
function Invoke-Search($query, $book, $limit) {
    if (-not $limit -or $limit -lt 1) { $limit = 5 }
    if ($limit -gt 10) { $limit = 10 }
    $books = @(Get-Books)
    if ($book) { $books = @($books | Where-Object { $_.Name -eq $book }) }
    if ($books.Count -eq 0) { return 'No ZIM book found. Call wiki_books to see the available books.' }
    $norm = Normalize-Fa $query
    $variants = @($query.Trim())
    if ($norm -and $norm -ne $query.Trim()) { $variants += $norm }
    $all = @()
    $seen = @{}
    foreach ($q in $variants) {
        foreach ($b in $books) {
            foreach ($r in (Search-Book $b $q $limit)) {
                if (-not $seen.ContainsKey($r.Link)) { $seen[$r.Link] = 1; $all += $r }
            }
        }
        if ($all.Count -gt 0) { break }
    }
    $note = ''
    if ($all.Count -eq 0) {
        # nothing found for the whole phrase: try the longer single words
        $words = @($norm -split '\s+' | Where-Object { $_.Length -ge 3 } | Sort-Object Length -Descending | Select-Object -First 3)
        foreach ($wd in $words) {
            foreach ($b in $books) {
                foreach ($r in (Search-Book $b $wd 3)) {
                    if (-not $seen.ContainsKey($r.Link)) { $seen[$r.Link] = 1; $all += $r }
                }
            }
        }
        if ($all.Count -gt 0) { $note = "(No exact match for the whole phrase; these results are for single words of it.)`n" }
    }
    if ($all.Count -eq 0) { return 'No results. Try 1-2 short keywords, the base form of the word, or another spelling.' }
    $out = New-Object Text.StringBuilder
    if ($note) { [void]$out.Append($note) }
    foreach ($r in $all) {
        [void]$out.AppendLine('- ' + $r.Title + '  [book: ' + $r.Book + ']  path: ' + $r.Link)
        if ($r.Desc) { [void]$out.AppendLine('    ' + $r.Desc) }
    }
    return $out.ToString()
}
function Invoke-Read($path, $max) {
    if (-not $max -or $max -lt 500) { $max = 6000 }
    if ($max -gt 20000) { $max = 20000 }
    $p = [regex]::Replace($path, '^https?://[^/]+', '')
    if (-not $p.StartsWith('/')) { $p = '/' + $p }
    $t = Get-Http ($Kiwix + $p)
    $txt = Clean-Text $t
    if ($txt.Length -gt $max) { $txt = $txt.Substring(0, $max) + "`n...[truncated, article is longer]" }
    return $txt
}
function Invoke-Tool($name, $a) {
    if ($name -eq 'wiki_books') {
        $s = ''
        foreach ($b in (Get-Books)) { $s += '- ' + $b.Name + '  (' + $b.Title + ')' + "`n" }
        if (-not $s) { $s = 'No books.' }
        return $s
    }
    if ($name -eq 'wiki_search') { return (Invoke-Search ([string]$a.query) ([string]$a.book) ([int]$a.limit)) }
    if ($name -eq 'wiki_read') { return (Invoke-Read ([string]$a.path) ([int]$a.max_chars)) }
    throw ('Unknown tool: ' + $name)
}

$toolsJson = '[' +
 '{"name":"wiki_books","description":"List the offline ZIM books (Wikipedia etc.) that can be searched.","inputSchema":{"type":"object","properties":{}}},' +
 '{"name":"wiki_search","description":"Search the offline Wikipedia/ZIM library (full-text). Use 1-3 short keywords in the language of the books (e.g. Persian for Persian books), not a full question. If nothing is found, retry with other words or the base form. Then call wiki_read with a path and answer only from what the article says.","inputSchema":{"type":"object","properties":{"query":{"type":"string","description":"words to search for"},"book":{"type":"string","description":"optional: only this book (name from wiki_books)"},"limit":{"type":"integer","description":"results per book, default 5"}},"required":["query"]}},' +
 '{"name":"wiki_read","description":"Read an article as plain text. Use a path returned by wiki_search.","inputSchema":{"type":"object","properties":{"path":{"type":"string","description":"article path, e.g. /content/book/A/Title"},"max_chars":{"type":"integer","description":"max characters, default 6000"}},"required":["path"]}}' +
 ']'

function Handle-Rpc($body) {
    $req = $body | ConvertFrom-Json
    $hasId = $req.PSObject.Properties.Name -contains 'id'
    if (-not $hasId) { return $null }
    $idj = ConvertTo-Json -InputObject $req.id -Compress
    $m = [string]$req.method
    if ($m -eq 'initialize') {
        $pv = '2025-03-26'
        if ($req.params -and $req.params.protocolVersion) { $pv = [string]$req.params.protocolVersion }
        return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"protocolVersion":"' + $pv + '","capabilities":{"tools":{}},"serverInfo":{"name":"portable-wiki","version":"1.0"},"instructions":"Offline library. Search with short keywords in the language of the books, read the best article with wiki_read, and answer only from the text you read. Say so if the library has no answer."}}'
    }
    if ($m -eq 'ping') { return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{}}' }
    if ($m -eq 'tools/list') { return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"tools":' + $toolsJson + '}}' }
    if ($m -eq 'tools/call') {
        $err = 'false'
        try { $text = Invoke-Tool ([string]$req.params.name) $req.params.arguments }
        catch { $text = 'Error: ' + $_.Exception.Message; $err = 'true' }
        $tj = ConvertTo-Json -InputObject ([string]$text) -Compress
        return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"content":[{"type":"text","text":' + $tj + '}],"isError":' + $err + '}}'
    }
    return '{"jsonrpc":"2.0","id":' + $idj + ',"error":{"code":-32601,"message":"Method not found"}}'
}

function Send-Http($s, $status, $ctype, $text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $head = 'HTTP/1.1 ' + $status + "`r`nContent-Type: " + $ctype + "`r`nAccess-Control-Allow-Origin: *`r`nAccess-Control-Allow-Methods: POST, GET, DELETE, OPTIONS`r`nAccess-Control-Allow-Headers: Content-Type, Accept, Authorization, Mcp-Protocol-Version, Mcp-Session-Id, Last-Event-ID`r`nAccess-Control-Expose-Headers: Mcp-Session-Id`r`nAccess-Control-Allow-Private-Network: true`r`nAccess-Control-Max-Age: 600`r`nContent-Length: " + $bytes.Length + "`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $s.Write($hb, 0, $hb.Length)
    if ($bytes.Length -gt 0) { $s.Write($bytes, 0, $bytes.Length) }
    $s.Flush()
}

$latin = [Text.Encoding]::GetEncoding(28591)
$listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
$listener.Start()
while ($true) {
    $c = $listener.AcceptTcpClient()
    try {
        $s = $c.GetStream()
        $s.ReadTimeout = 15000
        $ms = New-Object IO.MemoryStream
        $buf = New-Object byte[] 65536
        $hdrEnd = -1
        while ($hdrEnd -lt 0) {
            $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $hdrEnd = $latin.GetString($ms.ToArray()).IndexOf("`r`n`r`n")
        }
        if ($hdrEnd -lt 0) { $c.Close(); continue }
        $all = $ms.ToArray()
        $head = $latin.GetString($all, 0, $hdrEnd)
        $method = ($head -split ' ')[0]
        $cl = 0
        $cm = [regex]::Match($head, '(?im)^Content-Length:\s*(\d+)')
        if ($cm.Success) { $cl = [int]$cm.Groups[1].Value }
        $bodyStart = $hdrEnd + 4
        while (($all.Length - $bodyStart) -lt $cl) {
            $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $all = $ms.ToArray()
        }
        $body = ''
        if ($cl -gt 0) { $body = [Text.Encoding]::UTF8.GetString($all, $bodyStart, [math]::Min($cl, $all.Length - $bodyStart)) }
        if ($method -eq 'POST') {
            $resp = $null
            try { $resp = Handle-Rpc $body } catch { $resp = '{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}' }
            if ($resp) { Send-Http $s '200 OK' 'application/json' $resp }
            else { Send-Http $s '202 Accepted' 'text/plain' '' }
        } elseif ($method -eq 'OPTIONS') {
            Send-Http $s '204 No Content' 'text/plain' ''
        } elseif ($method -eq 'DELETE') {
            Send-Http $s '200 OK' 'text/plain' ''
        } else {
            Send-Http $s '405 Method Not Allowed' 'text/plain' ''
        }
    } catch {
    } finally {
        try { $c.Close() } catch {}
    }
}
'@

$global:wikiProcs = @()
function Get-WikiInfo {
    $r = [pscustomobject]@{ Exe = $null; Zims = @() }
    $kd = Join-Path $root 'kiwix'
    if (Test-Path $kd) { $r.Exe = Get-ChildItem $kd -Recurse -Filter 'kiwix-serve.exe' -ErrorAction SilentlyContinue | Select-Object -First 1 }
    $z = @()
    foreach ($d in @('zim', 'kiwix')) {
        $p = Join-Path $root $d
        if (Test-Path $p) { $z += Get-ChildItem $p -Recurse -Filter '*.zim' -ErrorAction SilentlyContinue }
    }
    $mp = Join-Path $root 'models'
    if (Test-Path $mp) { $z += Get-ChildItem $mp -Filter '*.zim' -ErrorAction SilentlyContinue }
    $r.Zims = @($z | Select-Object -ExpandProperty FullName -Unique)
    return $r
}
# All options on one centered line: green when on, gray when off.
function Write-StatusRow($w) {
    $names = @('Agent', 'Tools', 'Wiki', 'Docs', 'Cache', 'History', 'Encrypt', 'Clean')
    $vars = @('agentOn', 'toolsOn', 'wikiOn', 'docsOn', 'cacheOn', 'histOn', 'encOn', 'cleanOn')
    $gap = 3
    $total = (($names -join '').Length) + $gap * ($names.Count - 1)
    if ($total -gt $w) { $gap = 2; $total = (($names -join '').Length) + $gap * ($names.Count - 1) }
    if ($total -gt $w) { $gap = 1; $total = (($names -join '').Length) + $gap * ($names.Count - 1) }
    $lead = [math]::Max(0, [math]::Floor(($w - $total) / 2))
    Write-Host (' ' * $lead) -NoNewline
    for ($ix = 0; $ix -lt $names.Count; $ix++) {
        $kc = 'DarkGray'
        if (Get-Variable -Name $vars[$ix] -Scope Global -ValueOnly) { $kc = 'Green' }
        Write-Host $names[$ix] -NoNewline -ForegroundColor $kc
        if ($ix -lt ($names.Count - 1)) { Write-Host (' ' * $gap) -NoNewline }
    }
    Write-Host (''.PadRight([math]::Max(0, $w - $lead - $total)))
}
# One short line about the saved wikis: "6 wiki(s) - 12.3 GB" (or "no wiki yet").
function Get-WikiSummary($wi) {
    if (-not $wi -or $wi.Zims.Count -eq 0) { return 'no wiki yet' }
    $bytes = [double]0
    foreach ($p in $wi.Zims) { $fi = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue; if ($fi) { $bytes += $fi.Length } }
    $n = $wi.Zims.Count
    $w = 'wiki(s)'
    if ($n -eq 1) { $w = 'wiki' }
    return ('' + $n + ' ' + $w + '  ' + $dot + '  ' + (Format-Size $bytes))
}
# The kiwix-tools version that kiwix-serve.exe reports ("3.8.0"), or '' when it does not say.
function Get-KiwixVersion($exeK) {
    if (-not $exeK) { return '' }
    $vo = & $exeK.FullName --version 2>&1 | Out-String
    if ($vo -match 'kiwix-serve\s+(\d+\.\d+\.\d+)') { return $Matches[1] }
    $instFile = Join-Path $root '.kiwix-installed'
    if (Test-Path $instFile) { $sv = (Get-Content $instFile -Raw).Trim(); if ($sv -match '^\d+\.\d+\.\d+$') { return $sv } }
    return ''
}
function Stop-Wiki {
    foreach ($id in $global:wikiProcs) { & taskkill /PID $id /T /F 2>&1 | Out-Null }
    $global:wikiProcs = @()
    # leftovers from a window that was closed with X
    Get-Process -Name 'kiwix-serve' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ($root + '\*') } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*portable-wiki-mcp.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}
function Start-Wiki($wi) {
    Stop-Wiki
    $script = Join-Path $env:TEMP 'portable-wiki-mcp.ps1'
    Set-Content -LiteralPath $script -Value $global:wikiScript -Encoding ASCII
    $zargs = '--address=127.0.0.1 --port=8081'
    foreach ($z in $wi.Zims) { $zargs += ' "' + $z + '"' }
    $k = Start-Process -FilePath $wi.Exe.FullName -ArgumentList $zargs -WindowStyle Hidden -PassThru
    $m = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $script + '"')) -WindowStyle Hidden -PassThru
    $global:wikiProcs = @($k.Id, $m.Id)
}

function Start-Server {
    # The server runs hidden; its output goes to a log file that the panel shows live
    $global:logFile = Join-Path $env:TEMP 'portable-ai-server.log'
    Remove-Item -LiteralPath $global:logFile -Force -ErrorAction SilentlyContinue
    $cl = '"' + $global:cmdLine + ' > "' + $global:logFile + '" 2>&1"'
    $global:p = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', $cl) -WindowStyle Hidden -PassThru
}

function Stop-Server {
    if ($global:p -and -not $global:p.HasExited) { & taskkill /PID $global:p.Id /T /F 2>&1 | Out-Null }
    for ($i = 0; $i -lt 50; $i++) {
        if (-not (Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue)) { break }
        Start-Sleep -Milliseconds 200
    }
}

# Last $n lines of the server log, each cut to $max characters
function Get-LogTail($n, $max) {
    $out = @()
    try {
        $fs = New-Object IO.FileStream($global:logFile, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $start = [math]::Max(0, $fs.Length - 24000)
        [void]$fs.Seek($start, [IO.SeekOrigin]::Begin)
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $txt = $sr.ReadToEnd()
        $sr.Close()
        $all = @($txt -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
        if ($start -gt 0 -and $all.Count -gt 1) { $all = $all[1..($all.Count - 1)] }
        foreach ($l in $all) {
            $l = ($l -replace '\x1b\[[0-9;]*[A-Za-z]', '') -replace "`t", ' '
            if ($l.Length -gt $max) { $l = $l.Substring(0, $max) }
            $out += $l
        }
    } catch {}
    if ($out.Count -gt $n) { $out = $out[($out.Count - $n)..($out.Count - 1)] }
    return $out
}

# One live screen: status, (translation language picker), and the server log underneath
function Show-Panel($isTrans) {
    $L = $global:langs
    $curS = $global:srcIdx
    $curT = $global:tgtIdx
    $col = 0
    $rows = 7
    $colw = 20
    $note = $global:panelNote
    $arrow = [string][char]0x2192
    $lr = ([string][char]0x2190) + '/' + $arrow
    $bar = [string][char]0x2500
    $state = 'loading'
    $tick = 0
    $t0 = Get-Date
    $opened = $false
    $needStatic = $true
    $lastLen = -1

    # (re)draws the whole screen; runs again when the window is resized
    $layout = {
        Update-Layout
        $w = $global:cw
        $static = 3
        if ($isTrans) { $static = $rows + 6 }
        $fixed = 2 + $static + 1
        $logN = [math]::Max(3, [math]::Min(14, [Console]::WindowHeight - 1 - 6 - $fixed))
        $h = $fixed + $logN
        Set-Block (6 + $h)
        Show-Header
        $w = $global:cw
        Write-Host ((Get-Centered $model.BaseName).PadRight($w)) -ForegroundColor Yellow
        foreach ($il in @($global:panelInfo, $global:panelInfo2)) {
            $x = $il
            if ($x.Length -gt $w) { $x = $x.Substring(0, $w) }
            Write-Host ((Get-Centered $x).PadRight($w)) -ForegroundColor DarkGray
        }
        1..$h | ForEach-Object { Write-Host '' }
        $top = [Console]::CursorTop - $h
        [Console]::CursorVisible = $false
        $needStatic = $true
        $lastLen = -1
    }
    . $layout

    while ($true) {
        if (Test-Resized) { . $layout }
        # ---- status line ----
        [Console]::SetCursorPosition(0, $top)
        if ($state -eq 'loading') {
            $secs = [math]::Floor(((Get-Date) - $t0).TotalSeconds)
            $sh = [math]::Floor($tick / 2)
            Write-Host '  ' -NoNewline
            Write-Host $global:frames[$tick % 10] -NoNewline -ForegroundColor $global:pal[$sh % 6]
            Write-Host ' ' -NoNewline
            Write-Rainbow 'Loading model' $sh
            Write-Host ((' ' + $secs + 's').PadRight([math]::Max(1, $w - 18))) -ForegroundColor DarkGray
        } elseif ($state -eq 'ready') {
            Write-Host ('  Running at http://localhost:8080'.PadRight($w)) -ForegroundColor Green
        } else {
            Write-Host ('  The server stopped. Read the log below.'.PadRight($w)) -ForegroundColor Red
        }

        # ---- static part: language picker (or just the hint) ----
        if ($needStatic) {
            $needStatic = $false
            [Console]::SetCursorPosition(0, $top + 2)
            if ($isTrans) {
                $offS = [math]::Max(0, [math]::Min($curS - 3, $L.Count - $rows))
                $offT = [math]::Max(0, [math]::Min($curT - 3, $L.Count - $rows))
                $gap = 4
                $off = [math]::Max(0, [math]::Floor(($w - (2 * $colw + $gap)) / 2))
                $rest = [math]::Max(0, $w - $off - 2 * $colw - $gap)
                $c0 = 'DarkGray'; $c1 = 'DarkGray'
                if ($col -eq 0) { $c0 = 'Yellow' } else { $c1 = 'Yellow' }
                $hS = 'FROM (input)'; $hT = 'TO (output)'
                Write-Host (' ' * $off) -NoNewline
                Write-Host ((' ' * [math]::Floor(($colw - $hS.Length) / 2) + $hS).PadRight($colw)) -NoNewline -ForegroundColor $c0
                Write-Host (' ' * $gap) -NoNewline
                Write-Host ((' ' * [math]::Floor(($colw - $hT.Length) / 2) + $hT).PadRight($colw + $rest)) -ForegroundColor $c1
                for ($r = 0; $r -lt $rows; $r++) {
                    $iS = $offS + $r
                    $iT = $offT + $r
                    $nS = $L[$iS].Name
                    $nT = $L[$iT].Name
                    $tS = (' ' * [math]::Max(0, [math]::Floor(($colw - $nS.Length) / 2)) + $nS).PadRight($colw)
                    $tT = (' ' * [math]::Max(0, [math]::Floor(($colw - $nT.Length) / 2)) + $nT).PadRight($colw)
                    Write-Host (' ' * $off) -NoNewline
                    # the chosen language gets a gold background (bright in the active column, dim in the other)
                    if ($iS -eq $curS) {
                        $bgS = 'DarkYellow'; if ($col -eq 0) { $bgS = 'Yellow' }
                        Write-Host $tS -NoNewline -ForegroundColor Black -BackgroundColor $bgS
                    } else {
                        Write-Host $tS -NoNewline -ForegroundColor DarkGray
                    }
                    Write-Host (' ' * $gap) -NoNewline
                    if ($iT -eq $curT) {
                        $bgT = 'DarkYellow'; if ($col -eq 1) { $bgT = 'Yellow' }
                        Write-Host $tT -NoNewline -ForegroundColor Black -BackgroundColor $bgT
                        Write-Host (' ' * $rest)
                    } else {
                        Write-Host ($tT.PadRight($colw + $rest)) -ForegroundColor DarkGray
                    }
                }
                Write-Host (''.PadRight($w))
                $sum = $L[$curS].Name + ' ' + $arrow + ' ' + $L[$curT].Name
                $pending = ($curS -ne $global:srcIdx) -or ($curT -ne $global:tgtIdx)
                if ($pending) {
                    Write-Host ((Get-Centered ('Not applied yet: ' + $sum + '   (press Enter)')).PadRight($w)) -ForegroundColor Yellow
                } else {
                    Write-Host ((Get-Centered ('Active: ' + $sum)).PadRight($w)) -ForegroundColor Green
                }
                Write-Host (''.PadRight($w))
                Write-Host ((Get-Centered ("$lr column   $up/$down language   S swap   Enter apply   Esc back")).PadRight($w)) -ForegroundColor DarkGray
            } else {
                Write-StatusRow $w
                Write-KeyHint @(@('A', 'agent'), @('T', 'tools'), @('W', 'wiki'), @('D', 'docs'), @('H', 'history'), @('E', 'encrypt'), @('Esc', 'stop and choose another model')) $w $true
            }
            $noteTxt = $note
            if ($noteTxt.Length -gt $w) { $noteTxt = $noteTxt.Substring(0, $w) }
            Write-Host ((Get-Centered $noteTxt.Trim()).PadRight($w)) -ForegroundColor Yellow
            $note = ''
        }

        # ---- server log ----
        $len = 0
        $fi = Get-Item -LiteralPath $global:logFile -ErrorAction SilentlyContinue
        if ($fi) { $len = $fi.Length }
        if ($len -ne $lastLen) {
            $lastLen = $len
            [Console]::SetCursorPosition(0, $top + 2 + $static)
            $lt = ' Server log '
            $side = [math]::Max(1, [math]::Floor(($w - 4 - $lt.Length) / 2))
            $ln = '  ' + ($bar * $side) + $lt + ($bar * ($w - 4 - $lt.Length - $side)) + '  '
            Write-Host $ln -ForegroundColor DarkYellow
            $lines = @(Get-LogTail $logN ($w - 3))
            for ($r = 0; $r -lt $logN; $r++) {
                $txt = ''
                if ($r -lt $lines.Count) { $txt = $lines[$r] }
                $kc = 'DarkGray'
                if ($txt -match '\sE\s' -or $txt -match 'error|failed') { $kc = 'Red' }
                elseif ($txt -match '\sW\s') { $kc = 'Yellow' }
                Write-Host (('  ' + $txt).PadRight($w)) -ForegroundColor $kc
            }
        }

        # ---- wait up to 0.4 s for a key ----
        $waited = 0
        while (-not [Console]::KeyAvailable -and $waited -lt 100) { Start-Sleep -Milliseconds 25; $waited += 25 }
        $tick++

        # ---- is the server up? ----
        $check = (($tick % 8) -eq 0)
        $alive = $true
        if ($check) { $alive = [bool](Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue) }
        if (-not $check) {
        } elseif ($state -eq 'loading') {
            if ($tick -gt 30 -and -not $alive) {
                $state = 'failed'
            } else {
                try {
                    $req = [Net.WebRequest]::Create('http://127.0.0.1:8080/health')
                    $req.Proxy = $null
                    $req.Timeout = 800
                    $resp = $req.GetResponse()
                    $code = [int]$resp.StatusCode
                    $resp.Close()
                    if ($code -eq 200) {
                        $state = 'ready'
                        if (-not $opened) { Open-Chat; $opened = $true }
                    }
                } catch {}
            }
        } elseif ($state -eq 'ready' -and -not $alive) {
            $state = 'failed'
        }

        # ---- the agent asks to run a command ----
        if ($global:toolsSrv -and (Test-Path -LiteralPath $global:apprReq)) {
            if (Handle-Approval) { . $layout }
        }

        # ---- keys ----
        if ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true)
            $needStatic = $true
            if ($k.Key -eq 'Escape') {
                [Console]::SetCursorPosition(0, $top)
                Write-Host '  ' -NoNewline
                Write-Rainbow 'Stopping server...' 0
                Write-Host (''.PadRight($w - 20))
                Stop-Server
                Stop-Wiki
                Stop-Tools
                Close-History
                [Console]::CursorVisible = $true
                return
            }
            if ($isTrans) {
                $pending = ($curS -ne $global:srcIdx) -or ($curT -ne $global:tgtIdx)
                switch ($k.Key) {
                    'LeftArrow'  { $col = 0 }
                    'RightArrow' { $col = 1 }
                    'Tab'        { $col = 1 - $col }
                    'UpArrow'    { if ($col -eq 0) { $curS = ($curS - 1 + $L.Count) % $L.Count } else { $curT = ($curT - 1 + $L.Count) % $L.Count } }
                    'DownArrow'  { if ($col -eq 0) { $curS = ($curS + 1) % $L.Count } else { $curT = ($curT + 1) % $L.Count } }
                    'S'          { $tmp = $curS; $curS = $curT; $curT = $tmp }
                    'Enter' {
                        if ($state -eq 'loading') {
                            $note = 'Wait until the model has loaded.'
                        } elseif ($curS -eq $curT) {
                            $note = 'Input and output languages must be different.'
                        } elseif (-not $pending) {
                            $note = 'Already active.'
                        } else {
                            Stop-Server
                            Write-TransTemplate $curS $curT
                            $global:srcIdx = $curS
                            $global:tgtIdx = $curT
                            Start-Server
                            $state = 'loading'
                            $tick = 0
                            $t0 = Get-Date
                            $lastLen = -1
                            $note = 'Restarting the model with the new direction...'
                        }
                    }
                }
            } else {
                $tg = ''
                switch ($k.Key) {
                    'A' { $tg = 'A' }
                    'T' { $tg = 'T' }
                    'W' { $tg = 'W' }
                    'D' { $tg = 'D' }
                    'H' { $tg = 'H' }
                    'E' { $tg = 'E' }
                }
                if ($tg -eq 'H') {
                    # history is already in use by the open browser profile: apply from the next start
                    $global:histOn = -not $global:histOn
                    if (-not $global:histOn) { $global:encOn = $false }
                    Save-Settings
                    $hn = 'History: OFF'
                    if ($global:histOn) { $hn = 'History: ON' }
                    $note = $hn + ' (takes effect at the next start)'
                } elseif ($tg -eq 'E') {
                    $global:encOn = -not $global:encOn
                    if ($global:encOn) { $global:histOn = $true }
                    Save-Settings
                    $en = 'Encrypt: OFF'
                    if ($global:encOn) { $en = 'Encrypt: ON' }
                    $note = $en + ' (takes effect at the next start)'
                } elseif ($tg) {
                    if ($tg -eq 'A') { $global:agentOn = -not $global:agentOn }
                    elseif ($tg -eq 'T') { $global:toolsOn = -not $global:toolsOn }
                    elseif ($tg -eq 'D') { $global:docsOn = -not $global:docsOn }
                    else { $global:wikiOn = -not $global:wikiOn }
                    Save-Settings
                    [Console]::SetCursorPosition(0, $top)
                    Write-Host '  ' -NoNewline
                    Write-Rainbow 'Restarting server...' 0
                    Write-Host (''.PadRight([math]::Max(0, $w - 22)))
                    Stop-Server
                    Stop-Wiki
                    Stop-Tools
                    Build-Launch
                    if ($global:wikiStart) { Start-Wiki $global:wikiStart }
                    if ($global:toolsSrv) { Start-Tools }
                    Start-Server
                    $state = 'loading'
                    $tick = 0
                    $t0 = Get-Date
                    $note = $global:panelNote
                    if (-not $note) { $note = 'Restarting with the new settings (reload the web page with F5 afterwards)...' }
                    . $layout
                }
            }
        }
    }
}

$global:toolsScript = @'
param([int]$Port = 8083, [string]$Sandbox = '', [string]$DocsDir = '', [int]$AgentOn = 0, [int]$DocsOn = 0, [string]$ReqFile = '', [string]$ResFile = '')
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding $false
$latin = [Text.Encoding]::GetEncoding(28591)

# ---------- sandbox (agent) ----------
function Get-SafePath($rel) {
    if (-not $Sandbox) { throw 'No sandbox folder.' }
    $full = [IO.Path]::GetFullPath((Join-Path $Sandbox ([string]$rel)))
    $sb = $Sandbox.TrimEnd('\') + '\'
    if (-not (($full + '\').StartsWith($sb, [StringComparison]::OrdinalIgnoreCase))) { throw 'That path is outside the sandbox folder.' }
    return $full
}
function Tool-List($a) {
    $p = Get-SafePath ([string]$a.path)
    if (-not (Test-Path -LiteralPath $p)) { throw 'Not found.' }
    $it = @(Get-ChildItem -LiteralPath $p -Force)
    if ($it.Count -eq 0) { return '(empty)' }
    $o = @()
    foreach ($i in $it) { if ($i.PSIsContainer) { $o += ($i.Name + '\') } else { $o += ($i.Name + '  (' + $i.Length + ' bytes)') } }
    return ($o -join "`n")
}
function Tool-ReadFile($a) {
    $p = Get-SafePath ([string]$a.path)
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw 'File not found.' }
    $max = 8000
    if ($a.max_chars) { $max = [int]$a.max_chars }
    $t = [IO.File]::ReadAllText($p, $utf8)
    if ($t.Length -gt $max) { return $t.Substring(0, $max) + "`n... (cut, file has " + $t.Length + ' characters)' }
    return $t
}
function Tool-WriteFile($a) {
    $p = Get-SafePath ([string]$a.path)
    $d = Split-Path -Parent $p
    if ($d -and -not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    $c = [string]$a.content
    [IO.File]::WriteAllText($p, $c, $utf8)
    return ('Wrote ' + $c.Length + ' characters to ' + [string]$a.path)
}
function Ask-Approval($cmd) {
    $id = [guid]::NewGuid().ToString('N')
    Remove-Item -LiteralPath $ResFile -Force -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($ReqFile, ($id + "`n" + $cmd), $utf8)
    $t0 = Get-Date
    while (((Get-Date) - $t0).TotalSeconds -lt 115) {
        if (Test-Path -LiteralPath $ResFile) {
            $r = ([IO.File]::ReadAllText($ResFile)).Trim()
            Remove-Item -LiteralPath $ResFile -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $ReqFile -Force -ErrorAction SilentlyContinue
            return ($r -eq ($id + ' yes'))
        }
        Start-Sleep -Milliseconds 200
    }
    Remove-Item -LiteralPath $ReqFile -Force -ErrorAction SilentlyContinue
    return $false
}
function Tool-Run($a) {
    $cmd = ([string]$a.command).Trim()
    if (-not $cmd) { throw 'Empty command.' }
    if ($cmd.Length -gt 400 -or @($cmd -split "`n").Count -gt 6) { throw 'Command too long. Use a shorter command (max 400 characters, 6 lines), or write a script file with sandbox_write and run it.' }
    if (-not (Ask-Approval $cmd)) { return 'The user did NOT allow this command (or did not answer in time). Do not try to run it another way.' }
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = 'cmd.exe'
    $psi.Arguments = '/c ' + $cmd
    $psi.WorkingDirectory = $Sandbox
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $oem = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    $psi.StandardOutputEncoding = $oem
    $psi.StandardErrorEncoding = $oem
    $p = [Diagnostics.Process]::Start($psi)
    $so = $p.StandardOutput.ReadToEndAsync()
    $se = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(60000)) {
        & taskkill /PID $p.Id /T /F 2>&1 | Out-Null
        return 'Stopped: the command ran longer than 60 seconds.'
    }
    $t = ($so.Result + $se.Result).Trim()
    if ($t.Length -gt 6000) { $t = $t.Substring(0, 6000) + "`n... (output cut)" }
    if (-not $t) { $t = '(no output)' }
    return ('Exit code ' + $p.ExitCode + "`n" + $t)
}

# ---------- documents (RAG) ----------
function Norm($s) {
    $s = $s.ToLowerInvariant()
    $s = $s.Replace([string][char]0x064A, [string][char]0x06CC).Replace([string][char]0x0643, [string][char]0x06A9).Replace([string][char]0x200C, ' ')
    return $s
}
function Get-PdfText($path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $raw = $latin.GetString($bytes)
    $sb = New-Object Text.StringBuilder
    $pos = 0
    $re = [regex]'(?s)\[((?:\\.|[^\]\\])*)\]\s*TJ|\(((?:\\.|[^\\)])*)\)\s*(?:Tj|''|")|\bET\b|\bT\*|\bTd\b|\bTD\b'
    $strRe = [regex]'\(((?:\\.|[^\\)])*)\)|(-?\d+(?:\.\d+)?)'
    while ($true) {
        $s = $raw.IndexOf('stream', $pos, [StringComparison]::Ordinal)
        if ($s -lt 0) { break }
        $d0 = $s + 6
        if ($d0 -lt $raw.Length -and $raw[$d0] -eq "`r") { $d0++ }
        if ($d0 -lt $raw.Length -and $raw[$d0] -eq "`n") { $d0++ }
        $e = $raw.IndexOf('endstream', $d0, [StringComparison]::Ordinal)
        if ($e -lt 0) { break }
        $pos = $e + 9
        $len = $e - $d0
        if ($len -lt 8) { continue }
        $chunk = New-Object byte[] $len
        [Array]::Copy($bytes, $d0, $chunk, 0, $len)
        $txt = ''
        try {
            if ($chunk[0] -eq 0x78) {
                $ms = New-Object IO.MemoryStream(, $chunk)
                [void]$ms.Seek(2, [IO.SeekOrigin]::Begin)
                $ds = New-Object IO.Compression.DeflateStream($ms, [IO.Compression.CompressionMode]::Decompress)
                $om = New-Object IO.MemoryStream
                $ds.CopyTo($om)
                $txt = $latin.GetString($om.ToArray())
            } else {
                $txt = $latin.GetString($chunk)
            }
        } catch { continue }
        if ($txt.IndexOf('BT', [StringComparison]::Ordinal) -lt 0) { continue }
        foreach ($m in $re.Matches($txt)) {
            if ($m.Groups[1].Success) {
                foreach ($m2 in $strRe.Matches($m.Groups[1].Value)) {
                    if ($m2.Groups[1].Success) { [void]$sb.Append((Unescape-Pdf $m2.Groups[1].Value)) }
                    elseif ([double]$m2.Groups[2].Value -lt -250) { [void]$sb.Append(' ') }
                }
            } elseif ($m.Groups[2].Success) {
                [void]$sb.Append((Unescape-Pdf $m.Groups[2].Value))
            } else {
                [void]$sb.Append("`n")
            }
        }
        [void]$sb.Append("`n")
    }
    $out = $sb.ToString()
    if (([regex]::Matches($out, '[A-Za-z]')).Count -lt 40) { return '[No readable text in this PDF (scanned, or an unsupported font). Attach it in the chat window instead.]' }
    return $out
}
function Unescape-Pdf($s) {
    $s = [regex]::Replace($s, '\\([0-7]{1,3})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 8) })
    $s = $s.Replace('\n', "`n").Replace('\r', '').Replace('\t', ' ').Replace('\(', '(').Replace('\)', ')').Replace('\\', '\')
    return $s
}
function Get-ZipText($path, $entryRe) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($path)
    $sb = New-Object Text.StringBuilder
    try {
        $entries = @($zip.Entries | Where-Object { $_.FullName -match $entryRe } | Sort-Object FullName)
        foreach ($en in $entries) {
            $sr = New-Object IO.StreamReader($en.Open(), [Text.Encoding]::UTF8)
            $x = $sr.ReadToEnd()
            $sr.Close()
            $x = [regex]::Replace($x, '</w:p>|</a:p>|<w:br\s*/>|<w:tab\s*/>', "`n")
            $x = [regex]::Replace($x, '<[^>]+>', '')
            [void]$sb.Append([Net.WebUtility]::HtmlDecode($x)).Append("`n")
        }
    } finally { $zip.Dispose() }
    return $sb.ToString()
}
function Get-DocText($f) {
    $cd = Join-Path $DocsDir '.cache'
    $cf = Join-Path $cd ($f.Name + '.txt')
    if ((Test-Path -LiteralPath $cf) -and ((Get-Item -LiteralPath $cf).LastWriteTimeUtc -ge $f.LastWriteTimeUtc)) { return [IO.File]::ReadAllText($cf, $utf8) }
    $ext = $f.Extension.ToLowerInvariant()
    $t = ''
    if ($ext -eq '.pdf') { $t = Get-PdfText $f.FullName }
    elseif ($ext -eq '.docx') { $t = Get-ZipText $f.FullName '^word/document\.xml$' }
    elseif ($ext -eq '.pptx') { $t = Get-ZipText $f.FullName '^ppt/slides/slide\d+\.xml$' }
    elseif ($ext -match '^\.html?$|^\.xml$') {
        $t = [IO.File]::ReadAllText($f.FullName, $utf8)
        $t = [regex]::Replace($t, '(?is)<(script|style|head)[^>]*>.*?</\1>', ' ')
        $t = [regex]::Replace($t, '(?i)<br\s*/?>|</p>|</div>|</li>|</h\d>|</tr>', "`n")
        $t = [Net.WebUtility]::HtmlDecode([regex]::Replace($t, '<[^>]+>', ' '))
    } else { $t = [IO.File]::ReadAllText($f.FullName, $utf8) }
    $t = [regex]::Replace($t, '[ \t\f\v]+', ' ')
    $t = [regex]::Replace($t, '\s*\n\s*', "`n").Trim()
    try {
        if (-not (Test-Path -LiteralPath $cd)) { [void](New-Item -ItemType Directory -Path $cd -Force) }
        [IO.File]::WriteAllText($cf, $t, $utf8)
    } catch {}
    return $t
}
function Get-DocFiles {
    if (-not $DocsDir -or -not (Test-Path -LiteralPath $DocsDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $DocsDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '.*' -and $_.Extension -match '^\.(txt|md|csv|json|log|html?|xml|srt|docx|pptx|pdf)$' } | Sort-Object Name)
}
$docCache = @{}
function Get-DocIndex($f) {
    $key = $f.FullName + '|' + $f.Length + '|' + $f.LastWriteTimeUtc.Ticks
    if ($docCache.ContainsKey($key)) { return $docCache[$key] }
    $t = Get-DocText $f
    $o = [pscustomobject]@{ Text = $t; Low = (Norm $t) }
    $docCache[$key] = $o
    return $o
}
function Tool-DocsList($a) {
    $fs = Get-DocFiles
    if ($fs.Count -eq 0) { return 'The docs folder has no documents yet. Ask the user to put PDF, DOCX or TXT files in the docs folder next to start.bat.' }
    return (($fs | ForEach-Object { $_.Name + '  (' + [math]::Round($_.Length / 1KB) + ' KB)' }) -join "`n")
}
function Tool-DocsSearch($a) {
    $fs = Get-DocFiles
    if ($fs.Count -eq 0) { return 'The docs folder has no documents yet.' }
    $q = Norm ([string]$a.query)
    $terms = @([regex]::Split($q, '[^\p{L}\p{N}]+') | Where-Object { $_.Length -ge 2 } | Select-Object -Unique)
    if ($terms.Count -eq 0) { throw 'Give some words to search for.' }
    $limit = 4
    if ($a.limit) { $limit = [math]::Min(8, [math]::Max(1, [int]$a.limit)) }
    $hits = @()
    foreach ($f in $fs) {
        $ix = Get-DocIndex $f
        $low = $ix.Low
        for ($st = 0; $st -lt $low.Length; $st += 600) {
            $win = [math]::Min(800, $low.Length - $st)
            $score = 0
            foreach ($tm in $terms) {
                $cnt = 0
                $i = $low.IndexOf($tm, $st, $win, [StringComparison]::Ordinal)
                while ($i -ge 0 -and $cnt -lt 3) {
                    $cnt++
                    $nx = $i + $tm.Length
                    if ($nx -ge ($st + $win)) { break }
                    $i = $low.IndexOf($tm, $nx, ($st + $win - $nx), [StringComparison]::Ordinal)
                }
                if ($cnt -gt 0) { $score += $cnt + 2 }
            }
            if ($score -gt 0) { $hits += [pscustomobject]@{ Score = $score; File = $f; Start = $st; Ix = $ix } }
        }
    }
    if ($hits.Count -eq 0) { return 'Nothing found. Try other words (the same language as the documents), or one word only.' }
    $out = New-Object Text.StringBuilder
    $chosen = @()
    foreach ($h in ($hits | Sort-Object Score -Descending)) {
        $dup = $false
        foreach ($c in $chosen) { if ($c.File.FullName -eq $h.File.FullName -and [math]::Abs($c.Start - $h.Start) -lt 800) { $dup = $true; break } }
        if ($dup) { continue }
        $chosen += $h
        $len = [math]::Min(800, $h.Ix.Text.Length - $h.Start)
        [void]$out.AppendLine('--- ' + $h.File.Name + '  (position ' + $h.Start + ')')
        [void]$out.AppendLine($h.Ix.Text.Substring($h.Start, $len))
        if ($chosen.Count -ge $limit) { break }
    }
    [void]$out.AppendLine('(Use docs_read with a name and start position to read more.)')
    return $out.ToString()
}
function Tool-DocsRead($a) {
    $name = [string]$a.name
    $f = Get-DocFiles | Where-Object { $_.Name -ieq $name -or $_.BaseName -ieq $name } | Select-Object -First 1
    if (-not $f) { throw 'No such document. Use docs_list.' }
    $t = (Get-DocIndex $f).Text
    $st = 0
    if ($a.start) { $st = [math]::Max(0, [int]$a.start) }
    $max = 6000
    if ($a.max_chars) { $max = [math]::Min(20000, [int]$a.max_chars) }
    if ($st -ge $t.Length) { return '(end of document, ' + $t.Length + ' characters)' }
    $len = [math]::Min($max, $t.Length - $st)
    $r = $t.Substring($st, $len)
    if (($st + $len) -lt $t.Length) { $r += "`n... (continues at position " + ($st + $len) + ' of ' + $t.Length + ')' }
    return $r
}

# ---------- MCP ----------
function Def($name, $desc, $props, $required) {
    return @{ name = $name; description = $desc; inputSchema = @{ type = 'object'; properties = $props; required = @($required) } }
}
$defs = @()
if ($AgentOn) {
    $defs += Def 'sandbox_list' 'List a folder inside the sandbox folder (the only place you may use for files). Path is relative to the sandbox; empty = its top.' @{ path = @{ type = 'string'; description = 'relative folder, may be empty' } } @()
    $defs += Def 'sandbox_read' 'Read a text file from the sandbox folder.' @{ path = @{ type = 'string'; description = 'relative file path' }; max_chars = @{ type = 'integer'; description = 'default 8000' } } @('path')
    $defs += Def 'sandbox_write' 'Create or overwrite a text file in the sandbox folder.' @{ path = @{ type = 'string'; description = 'relative file path' }; content = @{ type = 'string'; description = 'the whole file content' } } @('path', 'content')
    $defs += Def 'run_command' 'Run a Windows cmd command inside the sandbox folder. The user must approve every command on screen first, so keep commands short and say what they do.' @{ command = @{ type = 'string'; description = 'the cmd command line' } } @('command')
}
if ($DocsOn) {
    $defs += Def 'docs_list' 'List the user documents (PDF, DOCX, TXT ...) that can be searched.' @{} @()
    $defs += Def 'docs_search' 'Search the user documents for words. Use 1-4 short keywords in the language of the documents. Returns the best passages with their position.' @{ query = @{ type = 'string'; description = 'words to search for' }; limit = @{ type = 'integer'; description = 'passages, default 4' } } @('query')
    $defs += Def 'docs_read' 'Read a document as plain text, starting at a position.' @{ name = @{ type = 'string'; description = 'file name from docs_list' }; start = @{ type = 'integer'; description = 'start position, default 0' }; max_chars = @{ type = 'integer'; description = 'default 6000' } } @('name')
}
$toolsJson = ConvertTo-Json -InputObject @($defs) -Depth 8 -Compress
$instr = ''
if ($DocsOn) { $instr += 'The user keeps documents you can search. For questions about them call docs_search, then docs_read if needed, and answer only from the text. Say so if the documents do not contain the answer. ' }
if ($AgentOn) { $instr += 'You may work with files only inside the sandbox folder. run_command needs the user to approve each command, so explain it briefly first. ' }

function Invoke-Tool($name, $a) {
    if ($AgentOn) {
        if ($name -eq 'sandbox_list') { return (Tool-List $a) }
        if ($name -eq 'sandbox_read') { return (Tool-ReadFile $a) }
        if ($name -eq 'sandbox_write') { return (Tool-WriteFile $a) }
        if ($name -eq 'run_command') { return (Tool-Run $a) }
    }
    if ($DocsOn) {
        if ($name -eq 'docs_list') { return (Tool-DocsList $a) }
        if ($name -eq 'docs_search') { return (Tool-DocsSearch $a) }
        if ($name -eq 'docs_read') { return (Tool-DocsRead $a) }
    }
    throw ('Unknown tool: ' + $name)
}
function Handle-Rpc($body) {
    $req = $body | ConvertFrom-Json
    $hasId = $req.PSObject.Properties.Name -contains 'id'
    if (-not $hasId) { return $null }
    $idj = ConvertTo-Json -InputObject $req.id -Compress
    $m = [string]$req.method
    if ($m -eq 'initialize') {
        $pv = '2025-03-26'
        if ($req.params -and $req.params.protocolVersion) { $pv = [string]$req.params.protocolVersion }
        $ij = ConvertTo-Json -InputObject $instr -Compress
        return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"protocolVersion":"' + $pv + '","capabilities":{"tools":{}},"serverInfo":{"name":"portable-tools","version":"1.0"},"instructions":' + $ij + '}}'
    }
    if ($m -eq 'ping') { return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{}}' }
    if ($m -eq 'tools/list') { return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"tools":' + $toolsJson + '}}' }
    if ($m -eq 'tools/call') {
        $err = 'false'
        try { $text = Invoke-Tool ([string]$req.params.name) $req.params.arguments }
        catch { $text = 'Error: ' + $_.Exception.Message; $err = 'true' }
        $tj = ConvertTo-Json -InputObject ([string]$text) -Compress
        return '{"jsonrpc":"2.0","id":' + $idj + ',"result":{"content":[{"type":"text","text":' + $tj + '}],"isError":' + $err + '}}'
    }
    return '{"jsonrpc":"2.0","id":' + $idj + ',"error":{"code":-32601,"message":"Method not found"}}'
}

function Send-Http($s, $status, $ctype, $text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $head = 'HTTP/1.1 ' + $status + "`r`nContent-Type: " + $ctype + "`r`nAccess-Control-Allow-Origin: *`r`nAccess-Control-Allow-Methods: POST, GET, DELETE, OPTIONS`r`nAccess-Control-Allow-Headers: Content-Type, Accept, Authorization, Mcp-Protocol-Version, Mcp-Session-Id, Last-Event-ID`r`nAccess-Control-Expose-Headers: Mcp-Session-Id`r`nAccess-Control-Allow-Private-Network: true`r`nAccess-Control-Max-Age: 600`r`nContent-Length: " + $bytes.Length + "`r`nConnection: close`r`n`r`n"
    $hb = [Text.Encoding]::ASCII.GetBytes($head)
    $s.Write($hb, 0, $hb.Length)
    if ($bytes.Length -gt 0) { $s.Write($bytes, 0, $bytes.Length) }
    $s.Flush()
}

$latin = [Text.Encoding]::GetEncoding(28591)
$listener = New-Object Net.Sockets.TcpListener([Net.IPAddress]::Loopback, $Port)
$listener.Start()
while ($true) {
    $c = $listener.AcceptTcpClient()
    try {
        $s = $c.GetStream()
        $s.ReadTimeout = 15000
        $ms = New-Object IO.MemoryStream
        $buf = New-Object byte[] 65536
        $hdrEnd = -1
        while ($hdrEnd -lt 0) {
            $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $hdrEnd = $latin.GetString($ms.ToArray()).IndexOf("`r`n`r`n")
        }
        if ($hdrEnd -lt 0) { $c.Close(); continue }
        $all = $ms.ToArray()
        $head = $latin.GetString($all, 0, $hdrEnd)
        $method = ($head -split ' ')[0]
        $cl = 0
        $cm = [regex]::Match($head, '(?im)^Content-Length:\s*(\d+)')
        if ($cm.Success) { $cl = [int]$cm.Groups[1].Value }
        $bodyStart = $hdrEnd + 4
        while (($all.Length - $bodyStart) -lt $cl) {
            $n = $s.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $ms.Write($buf, 0, $n)
            $all = $ms.ToArray()
        }
        $body = ''
        if ($cl -gt 0) { $body = [Text.Encoding]::UTF8.GetString($all, $bodyStart, [math]::Min($cl, $all.Length - $bodyStart)) }
        if ($method -eq 'POST') {
            $resp = $null
            try { $resp = Handle-Rpc $body } catch { $resp = '{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Internal error"}}' }
            if ($resp) { Send-Http $s '200 OK' 'application/json' $resp }
            else { Send-Http $s '202 Accepted' 'text/plain' '' }
        } elseif ($method -eq 'OPTIONS') {
            Send-Http $s '204 No Content' 'text/plain' ''
        } elseif ($method -eq 'DELETE') {
            Send-Http $s '200 OK' 'text/plain' ''
        } else {
            Send-Http $s '405 Method Not Allowed' 'text/plain' ''
        }
    } catch {
    } finally {
        try { $c.Close() } catch {}
    }
}
'@

# ======================= options, settings, new features =======================
$global:settingsFile = Join-Path $root 'settings.json'
$global:optMap = [ordered]@{ agent = 'agentOn'; tools = 'toolsOn'; wiki = 'wikiOn'; docs = 'docsOn'; cache = 'cacheOn'; history = 'histOn'; encrypt = 'encOn'; clean = 'cleanOn' }
$global:settingsHasWiki = $false
$global:profileMode = 'auto'
$global:driveMBs = $null
$global:histPass = $null
$global:histBlocked = $false
$global:cacheNote = ''
$global:toolsProcs = @()
$global:apprReq = Join-Path $env:TEMP 'portable-approve.req'
$global:apprRes = Join-Path $env:TEMP 'portable-approve.res'
foreach ($vn in $global:optMap.Values) { Set-Variable -Name $vn -Value $false -Scope Global }
function Load-Settings {
    if (-not (Test-Path -LiteralPath $global:settingsFile)) { return }
    try {
        $j = (Get-Content -LiteralPath $global:settingsFile -Raw -Encoding UTF8) | ConvertFrom-Json
        foreach ($k in $global:optMap.Keys) {
            if ($j.PSObject.Properties.Name -contains $k) { Set-Variable -Name $global:optMap[$k] -Value ([bool]$j.$k) -Scope Global }
        }
        if ($j.PSObject.Properties.Name -contains 'wiki') { $global:settingsHasWiki = $true }
        if ($j.PSObject.Properties.Name -contains 'profile') {
            $pv = [string]$j.profile
            if (@('auto', 'nano', 'small', 'medium', 'large', 'xl', 'ultra', 'weak', 'strong') -contains $pv) { $global:profileMode = $pv }
        }
    } catch {}
}
function Save-Settings {
    try {
        $o = [ordered]@{}
        foreach ($k in $global:optMap.Keys) { $o[$k] = [bool](Get-Variable -Name $global:optMap[$k] -Scope Global -ValueOnly) }
        $o['profile'] = $global:profileMode
        [IO.File]::WriteAllText($global:settingsFile, (ConvertTo-Json -InputObject $o), (New-Object Text.UTF8Encoding $false))
    } catch {}
}
Load-Settings

# ---------- approval screen for the agent's commands (Deny is the default) ----------
function Confirm-Command($cmd) {
    $sel = 1
    $global:sz = ''
    while ($true) {
        Update-Layout
        $w = $global:cw
        $wrapW = [math]::Max(20, $w - 8)
        $lines = @()
        foreach ($raw in ($cmd -split "`r?`n")) {
            $s = $raw
            if ($s.Length -eq 0) { $lines += ''; continue }
            while ($s.Length -gt $wrapW) { $lines += $s.Substring(0, $wrapW); $s = $s.Substring($wrapW) }
            $lines += $s
        }
        Set-Block ($lines.Count + 11)
        Show-Header
        Write-Host ''
        Write-Host (Get-Centered 'The model wants to run this command') -ForegroundColor Yellow
        Write-Host (Get-Centered 'It runs inside the sandbox folder with your permissions') -ForegroundColor DarkGray
        Write-Host ''
        foreach ($l in $lines) { Write-Host ('    ' + $l) -ForegroundColor White }
        Write-Host ''
        $words = 'Allow', 'Deny'
        $pad = '    '
        $total = ($pad.Length * 4) + $words[0].Length + $words[1].Length + 4
        $lead = [math]::Max(0, [math]::Floor(($w - $total) / 2))
        Write-Host (' ' * $lead) -NoNewline
        for ($b = 0; $b -lt 2; $b++) {
            Write-Host $pad -NoNewline
            if ($b -eq $sel) { Write-Host $words[$b] -NoNewline -ForegroundColor Black -BackgroundColor Yellow }
            else { Write-Host $words[$b] -NoNewline -ForegroundColor DarkGray }
            Write-Host $pad -NoNewline
            if ($b -eq 0) { Write-Host '    ' -NoNewline }
        }
        Write-Host ''
        Write-Host ''
        Write-Host (Get-Centered (([string][char]0x2190) + '/' + ([string][char]0x2192) + ' choose    Enter confirm    Y allow    N / Esc deny')) -ForegroundColor DarkGray
        [Console]::CursorVisible = $false
        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 60
            if (Test-Resized) { break }
        }
        if (-not [Console]::KeyAvailable) { continue }
        $k = [Console]::ReadKey($true)
        $kn = [string]$k.Key
        if ($kn -eq 'LeftArrow') { $sel = 0 }
        elseif ($kn -eq 'RightArrow') { $sel = 1 }
        elseif ($kn -eq 'Tab') { $sel = 1 - $sel }
        elseif ($kn -eq 'Y') { $sel = 0; break }
        elseif ($kn -eq 'N' -or $kn -eq 'Escape') { $sel = 1; break }
        elseif ($kn -eq 'Enter') { break }
    }
    Clear-Host
    $global:sz = ''
    return ($sel -eq 0)
}
# Called by the panel: answers a pending command request from the tools server
function Handle-Approval {
    if (-not (Test-Path -LiteralPath $global:apprReq)) { return $false }
    $txt = ''
    try { $txt = [IO.File]::ReadAllText($global:apprReq) } catch { return $false }
    $nl = $txt.IndexOf("`n")
    if ($nl -lt 1) { return $false }
    $id = $txt.Substring(0, $nl).Trim()
    $cmd = $txt.Substring($nl + 1)
    $ok = Confirm-Command $cmd
    if (Test-Path -LiteralPath $global:apprReq) {
        $ans = 'no'
        if ($ok) { $ans = 'yes' }
        try { [IO.File]::WriteAllText($global:apprRes, ($id + ' ' + $ans)) } catch {}
    }
    return $true
}

# ---------- tools server (safe agent + documents) ----------
function Stop-Tools {
    foreach ($id in $global:toolsProcs) { & taskkill /PID $id /T /F 2>&1 | Out-Null }
    $global:toolsProcs = @()
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*portable-tools-mcp.ps1*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $global:apprReq, $global:apprRes -Force -ErrorAction SilentlyContinue
}
function Start-Tools {
    Stop-Tools
    $script = Join-Path $env:TEMP 'portable-tools-mcp.ps1'
    Set-Content -LiteralPath $script -Value $global:toolsScript -Encoding ASCII
    $sb = Join-Path $root 'sandbox'
    $dd = Join-Path $root 'docs'
    foreach ($d in @($sb, $dd)) { if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) } }
    $ag = 0
    if ($global:agentOn) { $ag = 1 }
    $dc = 0
    if ($global:docsOn) { $dc = 1 }
    $m = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', ('"' + $script + '"'), '-Port', '8083', '-Sandbox', ('"' + $sb + '"'), '-DocsDir', ('"' + $dd + '"'), '-AgentOn', $ag, '-DocsOn', $dc, '-ReqFile', ('"' + $global:apprReq + '"'), '-ResFile', ('"' + $global:apprRes + '"')) -WindowStyle Hidden -PassThru
    $global:toolsProcs = @($m.Id)
}

# ---------- PC profile: memory bands for local models ----------
# Bands follow canirun.ai's device data: 8 GB VRAM runs 3B-9B Q4, 12 GB runs 12B-14B dense,
# 16 GB runs 20B-27B (14B comfortable), 24 GB runs 30B dense or mid-size MoE, 32 GB+ larger MoE.
# On a CPU-only machine system RAM plays the role of VRAM (about the same numbers).
$global:tierOrder = @('nano', 'small', 'medium', 'large', 'xl', 'ultra')
# saved settings from older versions used the names weak / strong
function Normalize-Tier($t) {
    if ($t -eq 'weak') { return 'small' }
    if ($t -eq 'strong') { return 'large' }
    return $t
}
function Get-TierForMemory($mem) {
    # $mem: GB of usable GPU memory (or system RAM on CPU-only machines)
    if ($mem -lt 4) { return 'nano' }
    if ($mem -lt 10) { return 'small' }
    if ($mem -lt 14) { return 'medium' }
    if ($mem -lt 20) { return 'large' }
    if ($mem -lt 28) { return 'xl' }
    return 'ultra'
}
# ---------- canirun.ai sizing data (cached for a week) ----------
# The site's own table: memory -> what usually fits. Read once a week (when online), saved in
# .canirun-data, and shown next to the profile picker. Built-in values are used when it is absent.
$global:canirunBands = @(
    [pscustomobject]@{ Mem = 8;  Text = '3B-9B chat models at Q4, plus tiny image models' },
    [pscustomobject]@{ Mem = 12; Text = '12B-14B dense models, or smaller MoE' },
    [pscustomobject]@{ Mem = 16; Text = '20B-27B at Q4, comfortable 14B at higher quality' },
    [pscustomobject]@{ Mem = 24; Text = '30B dense models, mid-size MoE, or local video' },
    [pscustomobject]@{ Mem = 32; Text = 'larger open MoE and high-quality image generation' }
)
$global:canirunWhen = [datetime]::MinValue
$global:canirunAge = 'built-in'
function Load-CanirunData {
    $f = Join-Path $root '.canirun-data'
    if (-not (Test-Path -LiteralPath $f)) { return }
    try {
        $rows = @(Get-Content -LiteralPath $f -Encoding UTF8 | Where-Object { $_ -match '\|' })
        $bands = @()
        foreach ($r in $rows) {
            $p = $r -split '\|', 3
            if ($p.Count -eq 3 -and $p[0] -eq 'band' -and [double]$p[1] -gt 0) { $bands += [pscustomobject]@{ Mem = [double]$p[1]; Text = $p[2] } }
            if ($p.Count -eq 2 -and $p[0] -eq 'when') { $global:canirunWhen = [datetime]::Parse($p[1]) }
        }
        if ($bands.Count -gt 0) {
            $global:canirunBands = $bands
            $age = (Get-Date) - $global:canirunWhen
            $global:canirunAge = '' + [math]::Max(0, [math]::Floor($age.TotalDays)) + ' day(s) old'
        }
    } catch {}
}
# Reads canirun.ai once (when the data is a week old) and saves the sizing table
function Update-CanirunData($force) {
    $fresh = ((Get-Date) - $global:canirunWhen).TotalDays -lt 7
    if ($fresh -and -not $force) { return }
    if (-not (Get-Online)) { return }
    try {
        $r = Invoke-WebRequest -Uri 'https://canirun.ai' -UseBasicParsing -TimeoutSec 10 -Headers $ghHeaders @netArgs
        $txt = $r.Content
        if ($txt -is [byte[]]) { $txt = [Text.Encoding]::UTF8.GetString($txt) }
        $txt = [string]$txt
        $txt = [regex]::Replace($txt, '(?is)<(script|style)[^>]*>.*?</\1>', ' ')
        $txt = [regex]::Replace($txt, '<[^>]+>', "`n")
        $txt = [Net.WebUtility]::HtmlDecode($txt)
        $lines = @($txt -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
        $bands = @()
        for ($i = 0; $i -lt $lines.Count - 2; $i++) {
            if ($lines[$i] -notmatch '^(\d+) GB\+?$') { continue }
            $mem = [int]$Matches[1]
            $what = $lines[$i + 1]
            $ex = $lines[$i + 2]
            if ($mem -lt 4 -or $mem -gt 1024) { continue }
            if ($what -notmatch 'models|MoE|video|image|dense') { continue }
            if ($ex -notmatch 'RTX|M\d|RX|Mac|Apple|Jetson|Radeon|Arc|Pi|Snapdragon|Adreno|Mali|Xeon|Ryzen|Core') { continue }
            # ASCII only: the console shows an en-dash as garbage
            $what = $what -replace [string][char]0x2013, '-' -replace [string][char]0x2014, '-' -replace [string][char]0x2019, "'"
            $what = [regex]::Replace($what, '[^\x20-\x7E]+', '-')
            $what = [regex]::Replace($what, '-{2,}', '-')
            $bands += [pscustomobject]@{ Mem = $mem; Text = $what.TrimEnd('.') }
        }
        if ($bands.Count -lt 2) { throw 'could not read the table' }
        $f = Join-Path $root '.canirun-data'
        $out = @('when|' + (Get-Date).ToString('o'))
        foreach ($b in $bands) { $out += ('band|' + $b.Mem + '|' + $b.Text) }
        [IO.File]::WriteAllText($f, ($out -join "`r`n"), (New-Object Text.UTF8Encoding $false))
        $global:canirunBands = $bands
        $global:canirunWhen = Get-Date
        $global:canirunAge = 'just updated'
    } catch {}
}
# One short line for a memory size: the closest band the site lists
function Get-CanirunHint($mem) {
    $best = $null
    foreach ($b in $global:canirunBands) { if ($b.Mem -le $mem) { $best = $b } }
    if (-not $best -and $global:canirunBands.Count -gt 0) { $best = $global:canirunBands[0] }
    if (-not $best) { return '' }
    return $best.Text
}
Load-CanirunData

function Get-AutoTier {
    $mem = $vram
    if ($vram -lt 2) { $mem = $ram }
    $t = Get-TierForMemory $mem
    # low system RAM holds a model back even when the GPU is big
    if ($ram -lt 8 -and $t -ne 'nano') {
        $i = [math]::Max(0, $global:tierOrder.IndexOf($t) - 1)
        $t = $global:tierOrder[$i]
    }
    return $t
}
function Get-Tier {
    $t = Normalize-Tier $global:profileMode
    if ($t -ne 'auto') { return $t }
    return (Get-AutoTier)
}
function Get-TierData($t) {
    $t = Normalize-Tier $t
    if ($t -eq 'nano') { return [pscustomobject]@{ Cap = 4096; Limit = [double](1.5GB); Models = @('Qwen 3 0.6B (Q4, about 0.4 GB)', 'Gemma 3 270M (Q4, about 0.2 GB)', 'Llama 3.2 1B (Q4, about 0.8 GB)') } }
    if ($t -eq 'small') { return [pscustomobject]@{ Cap = 8192; Limit = [double](5GB); Models = @('Qwen 3.5 2B (Q4, about 1.3 GB)', 'Gemma 3 4B (Q4, sees images, about 3 GB)', 'Qwen 3.5 4B (Q4, about 2.5 GB)', 'Qwen2.5 Coder 7B (Q4, about 4.7 GB)') } }
    if ($t -eq 'medium') { return [pscustomobject]@{ Cap = 16384; Limit = [double](8GB); Models = @('Qwen 3.5 4B (Q4)', 'Gemma 3 4B (Q4, sees images)', 'Qwen2.5 Coder 7B (Q4)', 'TranslateGemma 4B (translation)') } }
    if ($t -eq 'large') { return [pscustomobject]@{ Cap = 32768; Limit = [double](12GB); Models = @('Qwen 3.8 27B (Q4 needs ~16 GB)', 'Gemma 3 12B (Q4, sees images)', 'Qwen2.5 Coder 14B (Q4)', 'GPT-OSS 20B (MoE, about 12 GB)') } }
    if ($t -eq 'xl') { return [pscustomobject]@{ Cap = 65536; Limit = [double](20GB); Models = @('Qwen 3.8 27B (Q4)', 'Muse Glimmer 30B (Q4)', 'GPT-OSS 20B (MoE)', 'Bigger translate models') } }
    return [pscustomobject]@{ Cap = 131072; Limit = [double]::MaxValue; Models = @('Larger open MoE models', 'Qwen 3.8 27B at higher quality', 'High-quality image generation') }
}
function Show-Profiles {
    # read the site again when the saved sizing data is a week old (silent when offline)
    Update-CanirunData $false
    $codes = @('auto') + $global:tierOrder
    $names = @('Auto  (detect this PC)')
    foreach ($t in $global:tierOrder) {
        $d = Get-TierData $t
        $lim = 'big models'
        if ($d.Limit -lt [double]::MaxValue) { $lim = 'models up to about ' + [math]::Round($d.Limit / 1GB) + ' GB' }
        $names += ($t.PadRight(7) + ' ' + $lim)
    }
    $mem = $vram
    if ($vram -lt 2) { $mem = $ram }
    $sub = 'This PC looks like: ' + (Get-AutoTier) + '    (now: ' + (Normalize-Tier $global:profileMode) + ')'
    $hint = Get-CanirunHint $mem
    if ($hint) {
        if ($hint.Length -gt 70) { $hint = $hint.Substring(0, 70) }
        $sub = $sub + '   ' + $dot + '   canirun.ai: ' + $hint
    }
    $i = Pick-List 'PC profile' $sub $names 'Enter select    Esc back'
    if ($i -lt 0) { return }
    $global:profileMode = $codes[$i]
    Save-Settings
    $t = Get-Tier
    $d = Get-TierData $t
    $lines = @(('Profile: ' + $t), '', 'Good models to put in the models folder:')
    foreach ($m in $d.Models) { $lines += ('   ' + $m) }
    $lines += @('', 'All of them understand Persian; bigger is better at it.', 'Download from huggingface.co (search "GGUF")')
    Show-Notice $lines 'Yellow'
}

# ---------- drive speed ----------
function Test-DriveSpeed($f) {
    $fs = $null
    try {
        $len = [int64]$f.Length
        $want = [int64](64MB)
        if ($len -lt $want) { $want = $len }
        $off = [int64]0
        if ($len -gt ($want * 2)) { $off = [int64](($len - $want) / 2) }
        $fs = New-Object IO.FileStream($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite, 1048576, [IO.FileOptions]::SequentialScan)
        [void]$fs.Seek($off, [IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] 4194304
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $done = [int64]0
        while ($done -lt $want) {
            $r = $fs.Read($buf, 0, [int][math]::Min($buf.Length, $want - $done))
            if ($r -le 0) { break }
            $done += $r
            Draw-Loading 'Testing the drive speed' $f.Name ([math]::Min(1, $done / [double]$want))
        }
        $sw.Stop()
        $fs.Close()
        if ($done -gt 8MB -and $sw.Elapsed.TotalSeconds -gt 0) { return [int][math]::Round($done / 1MB / $sw.Elapsed.TotalSeconds) }
    } catch { try { $fs.Close() } catch {} }
    return 0
}

# ---------- copy a model to this PC (fast disk) before loading it ----------
function Copy-ToCache($f) {
    $in = $null
    $out = $null
    try {
        $dir = Join-Path $env:LOCALAPPDATA 'PortableAI\cache'
        [void](New-Item -ItemType Directory -Path $dir -Force)
        $dst = Join-Path $dir $f.Name
        if ((Test-Path -LiteralPath $dst) -and ((Get-Item -LiteralPath $dst).Length -eq $f.Length)) { return $dst }
        $drv = New-Object IO.DriveInfo($dir.Substring(0, 1))
        if ($drv.AvailableFreeSpace -lt ($f.Length + 1GB)) { $global:cacheNote = 'Not enough free space on this PC for the cache copy.'; return $null }
        $part = $dst + '.part'
        $in = [IO.File]::OpenRead($f.FullName)
        $out = [IO.File]::Create($part)
        $buf = New-Object byte[] 8388608
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $done = [int64]0
        while ($true) {
            $n = $in.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $out.Write($buf, 0, $n)
            $done += $n
            $sp = $done / 1MB / [math]::Max(0.1, $sw.Elapsed.TotalSeconds)
            Draw-Loading 'Copying the model to this PC' ($f.Name + '   ' + [math]::Round($done / 1MB) + ' / ' + [math]::Round($f.Length / 1MB) + ' MB   ' + [math]::Round($sp) + ' MB/s') ($done / [double]$f.Length)
        }
        $in.Close()
        $out.Close()
        Move-Item -LiteralPath $part -Destination $dst -Force
        return $dst
    } catch {
        try { $in.Close() } catch {}
        try { $out.Close() } catch {}
        $global:cacheNote = 'The cache copy failed; running from the drive.'
        return $null
    }
}

# ---------- chat history on the flash drive (own browser profile), optional encryption ----------
function Read-Password($title, $prompt) {
    Set-Block 9
    Show-Header
    Write-Host ''
    Write-Host (Get-Centered $title) -ForegroundColor Yellow
    Write-Host (Get-Centered 'Enter = OK    Esc = cancel') -ForegroundColor DarkGray
    Write-Host ''
    Write-Host ('  ' + $prompt + ' ') -NoNewline -ForegroundColor DarkGray
    [Console]::CursorVisible = $true
    $sb = New-Object Text.StringBuilder
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') { break }
        if ($k.Key -eq 'Escape') { return $null }
        if ($k.Key -eq 'Backspace') {
            if ($sb.Length -gt 0) { [void]$sb.Remove($sb.Length - 1, 1); Write-Host "`b `b" -NoNewline }
            continue
        }
        if ([int]$k.KeyChar -ge 32) { [void]$sb.Append($k.KeyChar); Write-Host '*' -NoNewline }
    }
    return $sb.ToString()
}
function New-CryptKeys($pass, $salt) {
    $kd = New-Object Security.Cryptography.Rfc2898DeriveBytes($pass, $salt, 100000)
    return $kd.GetBytes(64)
}
function Protect-File($src, $dst, $pass) {
    $salt = New-Object byte[] 16
    $iv = New-Object byte[] 16
    $rng = New-Object Security.Cryptography.RNGCryptoServiceProvider
    $rng.GetBytes($salt)
    $rng.GetBytes($iv)
    $k = New-CryptKeys $pass $salt
    $encKey = New-Object byte[] 32
    $macKey = New-Object byte[] 32
    [Array]::Copy($k, 0, $encKey, 0, 32)
    [Array]::Copy($k, 32, $macKey, 0, 32)
    $aes = New-Object Security.Cryptography.AesManaged
    $aes.KeySize = 256
    $aes.Key = $encKey
    $aes.IV = $iv
    $aes.Mode = [Security.Cryptography.CipherMode]::CBC
    $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
    $out = [IO.File]::Open($dst, [IO.FileMode]::Create, [IO.FileAccess]::ReadWrite)
    $magic = [Text.Encoding]::ASCII.GetBytes('PAIH1')
    $out.Write($magic, 0, 5)
    $out.Write($salt, 0, 16)
    $out.Write($iv, 0, 16)
    $out.Flush()
    $cs = New-Object Security.Cryptography.CryptoStream($out, $aes.CreateEncryptor(), [Security.Cryptography.CryptoStreamMode]::Write)
    $in = [IO.File]::OpenRead($src)
    $in.CopyTo($cs)
    $in.Close()
    $cs.FlushFinalBlock()
    $cs.Close()
    $hm = New-Object Security.Cryptography.HMACSHA256(, $macKey)
    $fs = [IO.File]::Open($dst, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite)
    $mac = $hm.ComputeHash($fs)
    [void]$fs.Seek(0, [IO.SeekOrigin]::End)
    $fs.Write($mac, 0, 32)
    $fs.Close()
}
# returns $true when the password is right and the plain file was written
function Unprotect-File($src, $dst, $pass) {
    $fs = [IO.File]::OpenRead($src)
    try {
        $len = $fs.Length
        if ($len -lt 69) { return $false }
        $hdr = New-Object byte[] 37
        [void]$fs.Read($hdr, 0, 37)
        if ([Text.Encoding]::ASCII.GetString($hdr, 0, 5) -ne 'PAIH1') { return $false }
        $salt = New-Object byte[] 16
        $iv = New-Object byte[] 16
        [Array]::Copy($hdr, 5, $salt, 0, 16)
        [Array]::Copy($hdr, 21, $iv, 0, 16)
        $k = New-CryptKeys $pass $salt
        $encKey = New-Object byte[] 32
        $macKey = New-Object byte[] 32
        [Array]::Copy($k, 0, $encKey, 0, 32)
        [Array]::Copy($k, 32, $macKey, 0, 32)
        # check the MAC first (wrong password or damaged file)
        $hm = New-Object Security.Cryptography.HMACSHA256(, $macKey)
        [void]$fs.Seek(0, [IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] 1048576
        $remain = $len - 32
        while ($remain -gt 0) {
            $n = $fs.Read($buf, 0, [int][math]::Min($buf.Length, $remain))
            if ($n -le 0) { break }
            [void]$hm.TransformBlock($buf, 0, $n, $null, 0)
            $remain -= $n
        }
        [void]$hm.TransformFinalBlock($buf, 0, 0)
        $calc = $hm.Hash
        $stored = New-Object byte[] 32
        [void]$fs.Read($stored, 0, 32)
        $same = $true
        for ($i = 0; $i -lt 32; $i++) { if ($calc[$i] -ne $stored[$i]) { $same = $false } }
        if (-not $same) { return $false }
        $aes = New-Object Security.Cryptography.AesManaged
        $aes.KeySize = 256
        $aes.Key = $encKey
        $aes.IV = $iv
        $aes.Mode = [Security.Cryptography.CipherMode]::CBC
        $aes.Padding = [Security.Cryptography.PaddingMode]::PKCS7
        $out = [IO.File]::Create($dst)
        $cs = New-Object Security.Cryptography.CryptoStream($out, $aes.CreateDecryptor(), [Security.Cryptography.CryptoStreamMode]::Write)
        [void]$fs.Seek(37, [IO.SeekOrigin]::Begin)
        $remain = $len - 37 - 32
        while ($remain -gt 0) {
            $n = $fs.Read($buf, 0, [int][math]::Min($buf.Length, $remain))
            if ($n -le 0) { break }
            $cs.Write($buf, 0, $n)
            $remain -= $n
        }
        $cs.FlushFinalBlock()
        $cs.Close()
        return $true
    } finally { $fs.Close() }
}
function Get-DataDir {
    $d = Join-Path $root 'data'
    if (-not (Test-Path -LiteralPath $d)) { [void](New-Item -ItemType Directory -Path $d -Force) }
    return $d
}
function Stop-Browser {
    $bd = Join-Path (Join-Path $root 'data') 'browser'
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($bd, [StringComparison]::OrdinalIgnoreCase) -ge 0 } | ForEach-Object { & taskkill /PID $_.ProcessId /F 2>&1 | Out-Null }
    Start-Sleep -Milliseconds 700
}
function Find-Browser {
    $c = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
        (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')
    )
    foreach ($p in $c) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    return $null
}
# before the server starts: ask for the password and unpack the saved history if needed
function Prepare-History {
    $global:histBlocked = $false
    if (-not $global:histOn) { return }
    $dd = Get-DataDir
    $br = Join-Path $dd 'browser'
    $enc = Join-Path $dd 'history.enc'
    $hasEnc = Test-Path -LiteralPath $enc
    $hasPlain = Test-Path -LiteralPath $br
    if (-not $global:encOn -and -not $hasEnc) { return }
    if (-not $global:histPass) {
        if ($hasEnc) {
            for ($try = 1; $try -le 3 -and -not $global:histPass; $try++) {
                $pw = Read-Password 'Your chat history is locked' 'Password:'
                if ($null -eq $pw -or $pw -eq '') { break }
                $tmp = Join-Path $dd 'history.tmp.zip'
                $okp = $false
                try { $okp = Unprotect-File $enc $tmp $pw } catch {}
                if ($okp) {
                    if ($hasPlain) {
                        $global:histPass = $pw
                    } else {
                        try {
                            Add-Type -AssemblyName System.IO.Compression.FileSystem
                            [IO.Compression.ZipFile]::ExtractToDirectory($tmp, $br)
                            $global:histPass = $pw
                        } catch {}
                    }
                }
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
            if (-not $global:histPass) {
                $global:histBlocked = $true
                Show-Notice @('History stays locked.', 'This session uses your normal browser instead,', 'and your saved history is not touched.') 'Yellow'
                return
            }
        } else {
            while (-not $global:histPass) {
                $p1 = Read-Password 'Choose a password for your chat history' 'New password:'
                if ($null -eq $p1 -or $p1 -eq '') { $global:encOn = $false; Save-Settings; return }
                $p2 = Read-Password 'Type the password again' 'Again:'
                if ($p1 -eq $p2) { $global:histPass = $p1 }
            }
        }
    }
    if ($hasEnc -and $global:histPass -and -not (Test-Path -LiteralPath $br)) {
        # the profile was locked when the last server stopped: unpack it again with the password we already have
        $tmp2 = Join-Path $dd 'history.tmp.zip'
        $ok2 = $false
        try { $ok2 = Unprotect-File $enc $tmp2 $global:histPass } catch {}
        if ($ok2) {
            try {
                Add-Type -AssemblyName System.IO.Compression.FileSystem
                [IO.Compression.ZipFile]::ExtractToDirectory($tmp2, $br)
            } catch {}
        }
        Remove-Item -LiteralPath $tmp2 -Force -ErrorAction SilentlyContinue
    }
    if (-not $global:encOn -and $hasEnc -and (Test-Path -LiteralPath $br)) { Remove-Item -LiteralPath $enc -Force -ErrorAction SilentlyContinue }
}
function Open-Chat {
    $url = 'http://localhost:8080'
    if (-not $global:histOn -or $global:histBlocked) { Start-Process $url; return }
    $b = Find-Browser
    if (-not $b) { Start-Process $url; return }
    $bd = Join-Path (Get-DataDir) 'browser'
    [void](New-Item -ItemType Directory -Path $bd -Force)
    $cache = Join-Path $env:TEMP 'portable-browser-cache'
    [void](Start-Process -FilePath $b -ArgumentList @(('--user-data-dir="' + $bd + '"'), ('--disk-cache-dir="' + $cache + '"'), '--no-first-run', '--no-default-browser-check', $url) -PassThru)
}
# after the server stops: close our browser; with encryption, lock the profile into data\history.enc
function Close-History {
    if (-not $global:histOn -or $global:histBlocked) { return }
    $dd = Get-DataDir
    $br = Join-Path $dd 'browser'
    if (-not (Test-Path -LiteralPath $br)) { return }
    Stop-Browser
    if (-not ($global:encOn -and $global:histPass)) { return }
    Draw-Loading 'Locking your chat history' 'encrypting' 0.5
    $tmp = Join-Path $dd 'history.tmp.zip'
    $new = Join-Path $dd 'history.enc.new'
    $enc = Join-Path $dd 'history.enc'
    try {
        foreach ($n in @('Code Cache', 'GPUCache', 'GrShaderCache', 'ShaderCache', 'Crashpad')) {
            Get-ChildItem -LiteralPath $br -Recurse -Directory -Filter $n -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        }
        Remove-Item -LiteralPath $tmp, $new -Force -ErrorAction SilentlyContinue
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::CreateFromDirectory($br, $tmp, [IO.Compression.CompressionLevel]::Fastest, $false)
        Protect-File $tmp $new $global:histPass
        if ((Test-Path -LiteralPath $new) -and ((Get-Item -LiteralPath $new).Length -gt 100)) {
            Move-Item -LiteralPath $new -Destination $enc -Force
            Remove-Item -LiteralPath $br -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {}
    Remove-Item -LiteralPath $tmp, $new -Force -ErrorAction SilentlyContinue
}

# ---------- leave no trace on this PC ----------
function Invoke-Cleanup {
    if (-not $global:cleanOn) { return }
    try {
        Stop-Tools
        Get-ChildItem -LiteralPath $env:TEMP -Filter 'portable-*' -Force -ErrorAction SilentlyContinue | ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
        $cd = Join-Path $env:LOCALAPPDATA 'PortableAI'
        if (Test-Path -LiteralPath $cd) { Remove-Item -LiteralPath $cd -Recurse -Force -ErrorAction SilentlyContinue }
    } catch {}
}
try { Register-EngineEvent -SourceIdentifier PowerShell.Exiting -Action { Invoke-Cleanup } | Out-Null } catch {}

$sel = 0
$recInit = $false
$wi0 = $null
$unlocked = $false
$lockMsg = ''
$serverExe = Join-Path $root 'llama\llama-server.exe'

$needInfo = $true
$autoTried = $false
$kiwixTried = $false
$wikiInit = $global:settingsHasWiki
$appAutoTried = $false
while ($true) {  # outer loop: back to the model menu after the server stops
# --- the app updates itself at startup (only when the repo has a newer version) ---
if (-not $appAutoTried) {
    $appAutoTried = $true
    Draw-Loading 'Checking for app updates' 'the GitHub repo' 0.5
    if (Update-App $false $true) {
        Show-Notice @('The app was updated from GitHub.', '', 'Close this window and start again to use the new version.') 'Green'
        [Console]::CursorVisible = $true
        Invoke-Cleanup
        Clear-Host
        exit 0
    }
}
# --- Hardware ---
# Memory that can really be used right now: RAM that is free or only holds cache, and free (not total) VRAM.
function Get-AvailRam {
    $a = [double]0
    try { $a = [double](Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction Stop).AvailableBytes } catch {}
    if ($a -le 0) { try { $a = [double](Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory * 1KB } catch {} }
    return $a
}
function Get-GpuBudget {
    if ($vram -lt 2) { return [double]0 }
    $b = $vram * 1GB * 0.85
    if ($global:vramFree -gt 0) { $b = [math]::Min($b, $global:vramFree * 1GB * 0.92) }
    return $b
}
function Invoke-ListDevices($try) {
    $o = Join-Path $env:TEMP 'portable-ai-devices.txt'
    Remove-Item -LiteralPath $o, ($o + '.err') -Force -ErrorAction SilentlyContinue
    $txt = ''
    try {
        $p = Start-Process -FilePath (Join-Path $root 'llama\llama-server.exe') -ArgumentList '--list-devices' -RedirectStandardOutput $o -RedirectStandardError ($o + '.err') -WindowStyle Hidden -PassThru
        $t0 = Get-Date
        while (-not $p.HasExited) {
            $fr = [math]::Min(0.2, 0.02 + ((Get-Date) - $t0).TotalSeconds / 60)
            Draw-Loading 'Detecting hardware' ('Looking for graphics cards (try ' + $try + ')') $fr
            Start-Sleep -Milliseconds 80
            if (((Get-Date) - $t0).TotalSeconds -gt 30) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; break }
        }
        $txt = '' + (Get-Content -LiteralPath $o -Raw -ErrorAction SilentlyContinue) + "`n" + (Get-Content -LiteralPath ($o + '.err') -Raw -ErrorAction SilentlyContinue)
    } catch {}
    return $txt
}
Draw-Loading 'Detecting hardware' 'RAM' 0.02
$ram = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
$vram = 0
$global:vramFree = 0
$gpuName = ''
$devRe = '(?m)^\s*(?:Vulkan|CUDA|ROCm|HIP|SYCL)\d*:\s*(.*?)\s*\((\d+)\s*MiB(?:,\s*(\d+)\s*MiB free)?'
for ($try = 1; $try -le 2 -and $vram -eq 0; $try++) {
    $dev = Invoke-ListDevices $try
    $bestTot = [double]0
    foreach ($m in [regex]::Matches($dev, $devRe)) {
        $tot = [double]$m.Groups[2].Value
        if ($tot -gt $bestTot) {
            $bestTot = $tot
            $gpuName = $m.Groups[1].Value
            $global:vramFree = 0
            if ($m.Groups[3].Success) { $global:vramFree = [math]::Round([double]$m.Groups[3].Value / 1024, 2) }
        }
    }
    if ($bestTot -gt 0) { $vram = [math]::Round($bestTot / 1024) }
}
if ($vram -eq 0) {
    Draw-Loading 'Detecting hardware' 'Reading video memory from Windows' 0.2
    Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11cd-bfc1-08002be10318}' -ErrorAction SilentlyContinue | ForEach-Object {
        $pr = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        $v = $pr.'HardwareInformation.qwMemorySize'
        if ($v -is [byte[]]) { $v = [BitConverter]::ToUInt64($v, 0) }
        if ($v) {
            $gb = [math]::Round([double]$v / 1GB)
            if ($gb -gt $vram) { $vram = $gb; $gpuName = [string]$pr.DriverDesc }
        }
    }
}
$gn = ([string]$gpuName).Trim()
if ($gn.Length -gt 30) { $gn = $gn.Substring(0, 30) }
if ($gn) { $gn = $gn + ' ' }
$info = "  $ram GB RAM  $dot  $gn$vram GB VRAM"
if ($vram -lt 2) { $info = "  $ram GB RAM  $dot  CPU only (no usable graphics card found)" }

# --- Can this PC run each model? (weights + a small KV cache must fit VRAM + free RAM) ---
$freeRam0 = Get-AvailRam
$ramBudget0 = [math]::Min($freeRam0 * 0.7, $ram * 1GB * 0.6)
$gpuBudget0 = Get-GpuBudget
$kvCacheFile = Join-Path $root '.kv-cache'
$kvCache = @{}
if (Test-Path $kvCacheFile) {
    foreach ($ln in (Get-Content -LiteralPath $kvCacheFile -ErrorAction SilentlyContinue)) {
        $pp = $ln -split '\|'
        if ($pp.Count -eq 3) { $kvCache[$pp[0] + '|' + $pp[1]] = [double]$pp[2] }
    }
}
function Get-ModelFit($f) {
    $key = $f.Name + '|' + $f.Length
    if (-not $kvCache.ContainsKey($key)) {
        $pr = Get-KvProfile $f.FullName
        $b = 0
        if ($pr) { $b = $pr.BytesPerToken }
        $kvCache[$key] = $b
        Add-Content -LiteralPath $kvCacheFile -Value ($f.Name + '|' + $f.Length + '|' + $b) -ErrorAction SilentlyContinue
    }
    $bpt = $kvCache[$key]
    if (-not $bpt -or $bpt -le 0) { $bpt = 131072 }
    $wt = [double]$f.Length
    $mm = Find-Mmproj $f
    if ($mm -and $ram -ge 4) { $wt += [double]$mm.Length }
    $kv0 = 4096 * $bpt
    if ($gpuBudget0 -gt 0 -and ($wt + $kv0 + 0.5GB) -le $gpuBudget0) { return 'gpu' }
    if (($wt + $kv0 + 0.6GB) -le ($gpuBudget0 + $ramBudget0)) { return 'cpu' }
    return 'no'
}

# --- Menu items ---
$nameW = ($files | ForEach-Object { $_.BaseName.Length } | Measure-Object -Maximum).Maximum
$items = @()
$fi = 0
foreach ($f in $files) {
    Draw-Loading 'Checking models' $f.BaseName (0.2 + 0.8 * $fi / [math]::Max(1, $files.Count))
    $fi++
    $sz = [math]::Round($f.Length / 1GB, 1)
    $eyeIcon = ' '
    if (Find-Mmproj $f) { $eyeIcon = [string][char]0x25C9 }
    $fit = Get-ModelFit $f
    $tag = '  [fits GPU]'
    if ($fit -eq 'cpu') { $tag = '  [slow]'; if ($vram -lt 2) { $tag = '  [CPU]' } }
    if ($fit -eq 'no') { $tag = '  [too big]' }
    $items += [pscustomobject]@{ File = $f; Locked = ($fit -eq 'no'); Fit = $fit; Bytes = [double]$f.Length; Text = ('{0} {1}  {2} GB{3}' -f $f.BaseName.PadRight($nameW), $eyeIcon, $sz, $tag) }
}
# drive speed (once per start) and the model that suits this PC best
if ($null -eq $global:driveMBs) {
    $bigF = $files | Sort-Object Length -Descending | Select-Object -First 1
    $global:driveMBs = Test-DriveSpeed $bigF
}
$tierName = Get-Tier
$tierData = Get-TierData $tierName
$recIdx = -1
$recBytes = [double]0
foreach ($want in @('gpu', 'cpu')) {
    if ($recIdx -ge 0) { break }
    for ($ri = 0; $ri -lt $items.Count; $ri++) {
        $it = $items[$ri]
        if (-not $it.File -or $it.Fit -ne $want) { continue }
        if ($it.File.BaseName -match 'translategemma|embed') { continue }
        if ($it.Bytes -le $tierData.Limit -and $it.Bytes -gt $recBytes) { $recBytes = $it.Bytes; $recIdx = $ri }
    }
}
if ($recIdx -ge 0) { $items[$recIdx].Text += '  [recommended]' }
if (-not $recInit) { $recInit = $true; if ($recIdx -ge 0) { $sel = $recIdx } }
if (Test-Path (Join-Path $root 'models\image')) {
    $items += [pscustomobject]@{ File = $null; IsImage = $true; Text = 'Image generation  (Z-Image)' }
}
Draw-Loading 'Ready' '' 1
$n = $items.Count
while ($true) {
    # current llama.cpp build and latest release
    if ($needInfo) {
    $needInfo = $false
    Draw-Loading 'Checking llama.cpp' 'version and updates' 1
    $cur = 0
    $verOut = & $serverExe --version 2>&1 | Out-String
    if ($verOut -match 'version:\s*b?(\d+)') { $cur = [int]$Matches[1] }
    elseif ($verOut -match '\bb(\d{4,6})\b') { $cur = [int]$Matches[1] }
    # what we installed last time (so a build that reports its version oddly is not downloaded again and again)
    $storedTag = ''
    $instTagFile = Join-Path $root '.llama-installed'
    if (Test-Path $instTagFile) { $storedTag = (Get-Content $instTagFile -Raw).Trim() }
    if ($cur -eq 0 -and $storedTag -match '^b(\d+)$') { $cur = [int]$Matches[1] }
    $latest = Get-LatestRelease $false
    $hasUpdate = $false
    if ($latest) {
        $latestNum = [int](($latest.Tag) -replace '\D', '')
        if ($latestNum -gt $cur -and $latest.Tag -ne $storedTag) { $hasUpdate = $true }
    }
    # Update by itself (once per start). Create a file named noautoupdate.txt next to start.bat to turn this off.
    $declFile = Join-Path $root '.llama-declined'
    $declTag = ''
    if (Test-Path $declFile) { $declTag = (Get-Content $declFile -Raw).Trim() }
    if ($hasUpdate -and -not $autoTried -and -not (Test-Path (Join-Path $root 'noautoupdate.txt')) -and $latest.Tag -ne $declTag) {
        $autoTried = $true
        $szTxt = ''
        if ($latest.Size -gt 0) { $szTxt = '  -  download ' + [math]::Round($latest.Size / 1MB) + ' MB' }
        if (Confirm-Update ('New llama.cpp ' + $latest.Tag + ' is available') ('you have b' + $cur + $szTxt)) {
            Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ($root + '\llama\*') } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
            Update-Llama $latest $null
            $needInfo = $true
            continue
        } else {
            Set-Content -Path $declFile -Value $latest.Tag -ErrorAction SilentlyContinue
        }
    }
    if ((Get-Online) -and -not $kiwixTried) {
        $kiwixTried = $true
        Update-CanirunData $false
        if (Get-KiwixExe) { Update-KiwixIfNeeded $false } else { [void](Offer-KiwixInstall $false) }
    }
    if (-not $wikiInit) {
        # kiwix-tools and a wiki are there: turn Wiki on (and add its MCP server to the web UI) by default
        $wikiInit = $true
        $wi0 = Get-WikiInfo
        if ($wi0.Exe -and $wi0.Zims.Count -gt 0) { $global:wikiOn = $true; Save-Settings }
    }
    }

    if (-not $wi0) { $wi0 = Get-WikiInfo }
    Set-Block ($n + 18)
    Show-Header
    Write-Host $info -ForegroundColor DarkGray
    if ($cur -gt 0) { Write-Host ('  llama.cpp b' + $cur) -ForegroundColor DarkGray -NoNewline } else { Write-Host '  llama.cpp (version unknown)' -ForegroundColor DarkGray -NoNewline }
    if ($hasUpdate) { Write-Host ("  $dot  update available: " + $latest.Tag + '  (press U)') -ForegroundColor Yellow } else { Write-Host '' }
    $info3 = '  Profile: ' + (Get-Tier)
    if ($global:profileMode -eq 'auto') { $info3 += ' (auto)' }
    $slowDrive = $false
    if ($global:driveMBs -gt 0) {
        $info3 += '  ' + $dot + '  Drive: ' + $global:driveMBs + ' MB/s'
        if ($global:driveMBs -lt 45) { $info3 += ' (USB 2 speed)'; $slowDrive = $true }
        elseif ($global:driveMBs -lt 250) { $info3 += ' (USB 3 / SSD speed)' }
        else { $info3 += ' (fast)' }
    }
    Write-Host $info3 -ForegroundColor DarkGray
    if ($slowDrive -and -not $global:cacheOn) {
        $eb = $items[[math]::Max(0, $sel)].Bytes
        if ($recIdx -ge 0) { $eb = $items[$recIdx].Bytes }
        $mins = [math]::Max(1, [math]::Round($eb / 1MB / [math]::Max(1, $global:driveMBs) / 60))
        Write-Host ('  Slow drive: loading a ' + [math]::Round($eb / 1GB, 1) + ' GB model takes about ' + $mins + ' min.  K = copy it to this PC first.') -ForegroundColor Yellow
    } else { Write-Host '' }
    Write-Host ''
    [Console]::CursorVisible = $false
    $h = $n + 12
    1..$h | ForEach-Object { Write-Host '' }
    $top = [Console]::CursorTop - $h
    $w = $global:cw
    $keySegs = @(@(($up + '/' + $down), 'move'), @('Enter', 'run'), @('C', 'ctx'), @('F', 'profile'), @('Z', 'wikis'), @('L', 'unlock'), @('U', 'update'), @('Esc', 'quit'))
    $keySegs2 = @(@('A', 'agent'), @('T', 'tools'), @('W', 'wiki'), @('D', 'docs'), @('K', 'cache'), @('H', 'history'), @('E', 'encrypt'), @('N', 'clean'))
    $supportUrl = 'https://t.me/GrayOw1'

    function Draw-Menu {
        [Console]::SetCursorPosition(0, $top)
        Write-Host ('  Choose a model'.PadRight($w)) -ForegroundColor DarkYellow
        Write-Host (''.PadRight($w))
        for ($i = 0; $i -lt $n; $i++) {
            $isLock = ($items[$i].Locked -and -not $unlocked)
            if ($i -eq $sel) {
                $kc = 'Yellow'; if ($isLock) { $kc = 'Red' }
                Write-Host (('  ' + $mark + ' ' + $items[$i].Text).PadRight($w)) -ForegroundColor $kc
            } else {
                $kc = 'DarkGray'; if ($isLock) { $kc = 'DarkRed' }
                Write-Host (('    ' + $items[$i].Text).PadRight($w)) -ForegroundColor $kc
            }
        }
        Write-Host (''.PadRight($w))
        Write-KeyHint $keySegs $w
        Write-KeyHint $keySegs2 $w
        # Support button: orange background, the S key inside it with a gap
        $supTxt = ' Support '
        $pad = '  '
        $supW = $pad.Length * 2 + $supTxt.Length + 2
        $supX = [math]::Max(0, [math]::Floor(($w - $supW) / 2))
        Write-Host (' ' * $supX) -NoNewline
        Write-Host $pad -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
        Write-Host 'S' -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
        Write-Host ' ' -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
        Write-Host $supTxt -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
        Write-Host $pad -NoNewline -ForegroundColor Black -BackgroundColor DarkYellow
        Write-Host (''.PadRight([math]::Max(0, $w - $supX - $supW)))
        Write-Host (''.PadRight($w))
        Write-StatusRow $w
        $wmsg = ''
        if ($global:wikiOn -and -not ($wi0.Exe -and $wi0.Zims.Count -gt 0)) {
            $wmsg = '  Wiki: no .zim file yet (press Z to download wikis)'
            if (-not $wi0.Exe) { $wmsg = '  Wiki: kiwix-tools is missing (press Z to install it)' }
        }
        if ($wmsg) { Write-Host ((Get-Centered $wmsg.Trim()).PadRight($w)) -ForegroundColor Red } else { Write-Host (''.PadRight($w)) }
        if ($lockMsg) {
            Write-Host ((Get-Centered $lockMsg).PadRight($w)) -ForegroundColor Red
        } elseif ($unlocked) {
            Write-Host ((Get-Centered 'Limit: unlocked').PadRight($w)) -ForegroundColor Yellow
        } else {
            Write-Host ((Get-Centered 'Limit: locked  (L = unlock)').PadRight($w)) -ForegroundColor DarkGray
        }
    }

    $action = ''
    while ($action -eq '') {
        Draw-Menu
        while (-not [Console]::KeyAvailable) {
            Start-Sleep -Milliseconds 80
            if (Test-Resized) { $action = 'resize'; break }
        }
        if ($action -eq 'resize') { break }
        $k = [Console]::ReadKey($true)
        $lockMsg = ''
        $isLockSel = ($items[$sel].Locked -and -not $unlocked)
        switch ($k.Key) {
            'UpArrow'   { $sel = ($sel - 1 + $n) % $n }
            'DownArrow' { $sel = ($sel + 1) % $n }
            'Enter'     { if ($isLockSel) { $lockMsg = 'Too big. Press L to play the game and unlock.' } else { $action = 'run' } }
            'C'         { if ($isLockSel) { $lockMsg = 'Too big. Press L to play the game and unlock.' } else { $action = 'manual' } }
            'L'         {
                if ($unlocked) {
                    $unlocked = $false
                } else {
                    if (Play-Game) { $unlocked = $true } else { $lockMsg = 'Game lost. Press L to retry.' }
                    $action = 'resize'
                }
            }
            'A'         { $global:agentOn = -not $global:agentOn; Save-Settings }
            'T'         { $global:toolsOn = -not $global:toolsOn; Save-Settings }
            'K'         { $global:cacheOn = -not $global:cacheOn; Save-Settings }
            'H'         { $global:histOn = -not $global:histOn; if (-not $global:histOn) { $global:encOn = $false }; Save-Settings }
            'E'         { $global:encOn = -not $global:encOn; if ($global:encOn) { $global:histOn = $true }; Save-Settings }
            'N'         { $global:cleanOn = -not $global:cleanOn; Save-Settings }
            'D'         {
                $global:docsOn = -not $global:docsOn
                Save-Settings
                if ($global:docsOn) {
                    $dd0 = Join-Path $root 'docs'
                    if (-not (Test-Path -LiteralPath $dd0)) {
                        [void](New-Item -ItemType Directory -Path $dd0 -Force)
                        Show-Notice @('The "docs" folder was created next to start.bat.', '', 'Put your PDF, DOCX or TXT files in it.', 'The model can then search them offline.') 'Yellow'
                        $action = 'resize'
                    }
                }
            }
            'F'         { Show-Profiles; $action = 'resize' }
            'W'         {
                $wikiInit = $true
                if ($global:wikiOn) {
                    $global:wikiOn = $false
                } else {
                    if (-not (Get-KiwixExe)) { [void](Offer-KiwixInstall $true); $action = 'resize' }
                    $wi0 = Get-WikiInfo
                    if ($wi0.Exe) { $global:wikiOn = $true }
                }
                Save-Settings
            }
            'Z'         {
                Show-ZimLibrary
                $wi0 = Get-WikiInfo
                $action = 'resize'
            }
            'U'         { $action = 'update' }
            'S'         { Start-Process $supportUrl }
            'Escape'    { [Console]::CursorVisible = $true; Invoke-Cleanup; Clear-Host; exit 0 }
        }
    }
    [Console]::CursorVisible = $true
    if ($action -eq 'resize') { continue }
    if ($action -ne 'update' -and $items[$sel].IsImage) {
        if ($action -eq 'run') { Invoke-ImageGen }
        continue
    }
    if ($action -eq 'run' -or $action -eq 'manual') { break }

    # update requested
    $needInfo = $true
    Show-Header
    Write-Host ''
    # 1) the app itself (start.bat from the GitHub repo), 2) llama.cpp
    if (Update-App $true $false) { Clear-Host; $global:sz = ''; continue }
    Show-Header
    Write-Host ''
    $localZip = Get-ChildItem $root -Filter 'llama-*-bin-win-vulkan-x64.zip' | Select-Object -First 1
    if ($localZip) {
        Update-Llama $null $localZip.FullName
        continue
    }
    Write-Host '  Checking for updates...' -ForegroundColor Yellow
    $latest = Get-LatestRelease $true
    if (-not $latest) {
        Write-Host '  Could not reach GitHub.' -ForegroundColor Red
        if ($global:netErr) { Write-Host ('  ' + $global:netErr) -ForegroundColor DarkGray }
        Write-Host '  Options: turn on your VPN/proxy, or put its address in proxy.txt (e.g. http://127.0.0.1:10808),' -ForegroundColor Yellow
        Write-Host '  or download the newest llama-bNNNN-bin-win-vulkan-x64.zip yourself and put it next to start.bat, then press U.' -ForegroundColor Yellow
        Start-Process 'https://github.com/ggml-org/llama.cpp/releases'
        Start-Sleep -Seconds 6
    } elseif ([int](($latest.Tag) -replace '\D', '') -le $cur) {
        Write-Host ('  Already up to date (' + $latest.Tag + ').') -ForegroundColor Green
        Start-Sleep -Seconds 2
    } else {
        $szTxt = ''
        if ($latest.Size -gt 0) { $szTxt = '  -  download ' + [math]::Round($latest.Size / 1MB) + ' MB' }
        if (Confirm-Update ('Update llama.cpp to ' + $latest.Tag + '?') ('you have b' + $cur + $szTxt)) {
            Update-Llama $latest $null
        }
    }
}

$model = $items[$sel].File
$mmproj = Find-Mmproj $model

# --- TranslateGemma: the language panel opens once the model is running ---
$extraArgs = @()
$transNote = ''
if ($model.BaseName -match 'translategemma') {
    Write-TransTemplate $global:srcIdx $global:tgtIdx
    $extraArgs = @('--jinja', '--chat-template-file', "`"$($global:tplPath)`"", '--temp', '0.2')
    $transNote = $global:langs[$global:srcIdx].Name + ' ' + $dot + ' ' + $global:langs[$global:tgtIdx].Name
}

# --- Context size: exact KV-cache maths from the model header ---
$useVision = ($ram -ge 4 -and $mmproj)
$weights = [double]$model.Length
if ($useVision) { $weights += [double]$mmproj.Length }

$freeRam = Get-AvailRam
$ramBudget = [math]::Min($freeRam * 0.7, $ram * 1GB * 0.6)
$gpuBudget = Get-GpuBudget

$prof = Get-KvProfile $model.FullName
$steps = 2048, 4096, 8192, 16384, 32768, 65536, 131072, 262144
$cap = 32768
if ($gpuBudget -gt 0) { $cap = 131072 }
if ($vram -lt 2) { $cap = 8192; if ($ram -ge 16) { $cap = 16384 } }
$tcap = (Get-TierData (Get-Tier)).Cap
if ($tcap -gt 0) { $cap = [math]::Min($cap, $tcap) }
$kvNote = ''
if ($prof) {
    $limit = $cap
    if ($prof.MaxCtx -and $prof.MaxCtx -lt $limit) { $limit = $prof.MaxCtx }
    $bpt = $prof.BytesPerToken
    $visBytes = 0
    if ($useVision) { $visBytes = [double]$mmproj.Length }

    # 1) everything on the GPU (fast): weights + KV cache must fit in free VRAM
    $gpuFree = $gpuBudget - 0.5GB - $visBytes
    $ctxGpu = 0
    foreach ($s in $steps) { if ($s -le $limit -and ($model.Length + $s * $bpt) -le $gpuFree) { $ctxGpu = $s } }

    if ($ctxGpu -ge 8192) {
        $ctx = $ctxGpu
    } else {
        # 2) not enough VRAM: spill some layers to system RAM (slower), keep the context modest
        $remain = $gpuBudget + $ramBudget - $weights - 0.6GB
        $ctx = 2048
        foreach ($s in $steps) { if ($s -le [math]::Min($limit, 16384) -and ($s * $bpt) -le $remain) { $ctx = $s } }
        if ($gpuBudget -gt 0) { $kvNote = '  (part on CPU)' }
    }
    $kvNote = ('  KV ~{0} GB' -f [math]::Round($ctx * $bpt / 1GB, 1)) + $kvNote
} else {
    # Header not readable: simple RAM/VRAM table
    $ctx = 2048
    if ($ram -ge 2)  { $ctx = 4096 }
    if ($ram -ge 4)  { $ctx = 8192 }
    if ($ram -ge 8)  { $ctx = 16384 }
    if ($ram -ge 16) { $ctx = 32768 }
    if ($ram -ge 16 -and $vram -ge 8) { $ctx = 65536 }
    if ($model.Length -gt 4GB) { $ctx = [math]::Min($ctx, 16384) }
}
# --- Manual context (key C in the menu), limited to what the model supports ---
if ($action -eq 'manual') {
    $maxCtx = 262144
    if ($prof -and $prof.MaxCtx) { $maxCtx = [int]$prof.MaxCtx }
    $opts = @([pscustomobject]@{ Name = "Auto  ($ctx tokens, recommended)"; Value = $ctx })
    $vals = @()
    foreach ($s in @(2048, 4096, 8192, 16384, 32768, 65536, 131072, 262144, 524288, 1048576)) { if ($s -le $maxCtx) { $vals += $s } }
    if ($vals.Count -eq 0 -or $vals[$vals.Count - 1] -ne $maxCtx) { $vals += $maxCtx }
    foreach ($v in $vals) {
        $label = ('{0}' -f $v).PadRight(9)
        if ($prof) { $label += ('KV ~{0} GB' -f [math]::Round($v * $prof.BytesPerToken / 1GB, 1)) }
        if ($v -eq $maxCtx) { $label += '   (model max)' }
        $opts += [pscustomobject]@{ Name = $label; Value = $v }
    }
    $opts += [pscustomobject]@{ Name = 'Custom number...'; Value = 0 }
    $pi = Select-Option "Context size  (this model supports up to $maxCtx)" $opts 0 $model.BaseName
    if ($pi -lt 0) { continue }
    $chosen = $opts[$pi].Value
    if ($chosen -eq 0) {
        Show-Header
        Write-Host ('  ' + $model.BaseName) -ForegroundColor Yellow
        Write-Host ''
        Write-Host "  Context size (512 - $maxCtx, e.g. 20000 or 24k): " -NoNewline
        $text = [Console]::ReadLine()
        $text = -join ($text.ToCharArray() | ForEach-Object {
            $c = [int]$_
            if ($c -ge 0x6F0 -and $c -le 0x6F9) { [char]($c - 0x6F0 + 48) }
            elseif ($c -ge 0x660 -and $c -le 0x669) { [char]($c - 0x660 + 48) }
            else { $_ }
        })
        $typed = 0
        if ($text.Trim() -match '^(\d+)\s*[kK]$') { $typed = [int]$Matches[1] * 1024 }
        elseif ($text.Trim() -match '^\d+$') { $typed = [int]$text.Trim() }
        if ($typed -gt 0) { $chosen = $typed } else { $chosen = $ctx }
    }
    if ($chosen -gt $maxCtx) { $chosen = $maxCtx }
    if ($chosen -lt 512) { $chosen = 512 }
    $ctx = $chosen
    $kvNote = ''
    if ($prof) {
        $kvNote = ('  KV ~{0} GB' -f [math]::Round($ctx * $prof.BytesPerToken / 1GB, 1))
        if (($model.Length + $ctx * $prof.BytesPerToken) -gt $gpuFree) { $kvNote += ' (part on CPU)' }
        if (($model.Length + $ctx * $prof.BytesPerToken) -gt ($gpuBudget + $ramBudget)) { $kvNote += ' (may not fit!)' }
    }
}
# GPU layers: leave it on "auto" so llama.cpp moves layers to RAM if VRAM is short; CPU only when no GPU
$ngl = 'auto'
if ($vram -lt 2) { $ngl = '0' }

$exe = Join-Path $root 'llama\llama-server.exe'
$mPath = 'models\' + $model.Name
$mmPath = ''
if ($useVision) { $mmPath = 'models\' + $mmproj.Name }
$global:cacheNote = ''
if ($global:cacheOn) {
    if ($global:driveMBs -gt 150) {
        $global:cacheNote = 'Cache skipped: the drive is already fast.'
    } else {
        $cp = Copy-ToCache $model
        if ($cp) { $mPath = $cp }
        if ($useVision) { $cp2 = Copy-ToCache $mmproj; if ($cp2) { $mmPath = $cp2 } }
    }
}
$srvArgs = @('-m', ('"' + $mPath + '"'))
if ($useVision) { $srvArgs += @('--mmproj', ('"' + $mmPath + '"')) }
$srvArgs += @('-c', $ctx, '-ngl', $ngl, '--port', '8080')
# Flash drives can drop reads while the model is memory-mapped (crash: "media in the drive may have changed").
# Reading the model into RAM instead is safer whenever there is room for it.
$helpText = & $exe --help 2>&1 | Out-String
if (($ram * 1GB * 0.7) -gt ($model.Length * 1.3)) {
    # The flag name differs between llama.cpp versions, so look at what this build supports
    if ($helpText -match '--no-mmap') { $srvArgs += '--no-mmap' }
    elseif ($helpText -match '--load-mode') { $srvArgs += @('-lm', 'none') }
}
$srvArgs += $extraArgs
$baseArgs = @($srvArgs)

# Builds the final server command line and the panel texts from the current Tools / Wiki / Agent / Docs switches.
# The panel calls it again (and restarts the server) when one of them is toggled.
function Build-Launch {
    $a = @($baseArgs)
    $toolsNote = ''
    $useTools = $global:toolsOn
    if ($useTools -and $transNote) {
        $toolsNote = '  Tools are not used with the translation template.'
    } elseif ($useTools -and $helpText -notmatch '--tools') {
        $toolsNote = '  This llama.cpp has no tools support. Press U in the menu to update.'
    } elseif ($useTools) {
        $tl = @('read_file', 'file_glob_search', 'grep_search', 'write_file', 'edit_file', 'get_info', 'exec_shell_command')
        $a += @('--jinja', '--tools', ($tl -join ','))
    }
    $wikiNote = ''
    $global:wikiStart = $null
    $global:toolsSrv = $false
    $entries = @()
    $mcpWanted = ($global:wikiOn -or $global:agentOn -or $global:docsOn)
    if ($mcpWanted -and $transNote) {
        $wikiNote = '  Wiki, agent and documents are not used with the translation template.'
    } elseif ($mcpWanted) {
        if ($helpText -notmatch '--(web)?ui-mcp-proxy') {
            $wikiNote = '  This llama.cpp has no MCP proxy. Press U in the menu to update.'
        } else {
            if ($global:wikiOn) {
                $wi = Get-WikiInfo
                if (-not $wi.Exe) {
                    $wikiNote = '  Wiki: kiwix-serve.exe not found (press Z in the menu to install kiwix-tools).'
                } elseif ($wi.Zims.Count -eq 0) {
                    $wikiNote = '  Wiki: no .zim file found in the kiwix or zim folder.'
                } else {
                    $global:wikiStart = $wi
                    $entries += @{ id = 'portable-wiki'; enabled = $true; url = 'http://127.0.0.1:8082/mcp'; name = 'Kiwix wiki'; useProxy = $true }
                }
            }
            if ($global:agentOn -or $global:docsOn) {
                $global:toolsSrv = $true
                $entries += @{ id = 'portable-tools'; enabled = $true; url = 'http://127.0.0.1:8083/mcp'; name = 'Agent and documents'; useProxy = $true }
                if ($global:docsOn -and -not $wikiNote) {
                    $dfc = @(Get-ChildItem -LiteralPath (Join-Path $root 'docs') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '.*' }).Count
                    if ($dfc -eq 0) { $wikiNote = '  Docs: the docs folder is empty. Put PDF, DOCX or TXT files in it.' }
                }
            }
            if ($entries.Count -gt 0) {
                # newer llama.cpp calls it --ui-mcp-proxy, older ones --webui-mcp-proxy
                $mcpFlag = '--webui-mcp-proxy'
                if ($helpText -match '--ui-mcp-proxy') { $mcpFlag = '--ui-mcp-proxy' }
                $a += $mcpFlag
                if ($helpText -match '--ui-mcp-proxy-allow-private-urls') { $a += '--ui-mcp-proxy-allow-private-urls' }
                elseif ($helpText -match '--webui-mcp-proxy-allow-private-urls') { $a += '--webui-mcp-proxy-allow-private-urls' }
                if ($a -notcontains '--jinja') { $a += '--jinja' }
                # add the MCP servers to the web UI by themselves (a settings file the web UI reads at start)
                $cfgFlag = ''
                if ($helpText -match '--ui-config-file') { $cfgFlag = '--ui-config-file' }
                elseif ($helpText -match '--webui-config-file') { $cfgFlag = '--webui-config-file' }
                $cfgOk = $false
                if ($cfgFlag) {
                    try {
                        $cfgPath = Join-Path $env:TEMP 'portable-ai-webui.json'
                        $inner = ConvertTo-Json -InputObject @($entries) -Compress
                        $outer = ConvertTo-Json -InputObject @{ mcpServers = $inner } -Compress
                        [IO.File]::WriteAllText($cfgPath, $outer, (New-Object Text.UTF8Encoding $false))
                        $a += @($cfgFlag, ('"' + $cfgPath + '"'))
                        $cfgOk = $true
                    } catch {}
                }
                if (-not $cfgOk) {
                    $urls = ($entries | ForEach-Object { $_.url }) -join '  '
                    try { Set-Clipboard -Value $urls } catch {}
                    $wikiNote = '  Add these MCP servers in the web UI (copied): ' + $urls
                }
            }
        }
    }
    $vtxt = 'off'
    if ($useVision) { $vtxt = 'on' }
    $global:panelInfo = $info.Trim()
    $global:panelInfo2 = ('Context ' + $ctx + $kvNote + '  ' + $dot + '  GPU layers ' + $ngl + '  ' + $dot + '  Vision ' + $vtxt).Trim()
    $global:panelNote = $toolsNote
    if ($wikiNote) { $global:panelNote = $wikiNote }
    if (-not $global:panelNote -and $global:cacheNote) { $global:panelNote = '  ' + $global:cacheNote }
    $global:cmdLine = '"' + $exe + '" ' + ($a -join ' ')
}

# A server left running by a window that was closed with X would block the port: stop our own leftovers
Get-Process -Name 'llama-server' -ErrorAction SilentlyContinue | Where-Object { $_.Path -like ($root + '\llama\*') } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }

Prepare-History
Build-Launch
if ($global:wikiStart) { Start-Wiki $global:wikiStart }
if ($global:toolsSrv) { Start-Tools }
Start-Server
Show-Panel ([bool]$transNote)
}
