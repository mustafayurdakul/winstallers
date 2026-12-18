# winstallers: downloads the latest Windows installers for the apps you pick.
#
#   irm https://mustafayurdakul.github.io/winstallers | iex
#       opens the menu: Up/Down move, Space select, A all, N none, I install, Enter review and start, Esc/Q quit
#   & ([scriptblock]::Create((irm https://mustafayurdakul.github.io/winstallers))) -Apps rustdesk,vlc
#       no menu; -Apps all for everything, -Dest C:\path to change the folder
#   add -Install (or press I in the menu) to also install each app silently after its download;
#       needs PowerShell run as Administrator. LibreWolf Portable is a zip and is not installed.
#   powershell -ExecutionPolicy Bypass -File .\winstallers.ps1 -Apps rustdesk,vlc
#       same, from a local copy
#
# Names for -Apps: 7zip dockerdesktop firefox firefox-esr librewolf rustdesk steam tailscale vlc
#   .netx8 .netx9 .netx10, vcredist10 vcredist12 vcredist13 vcredist15 (32-bit) and
#   vcredistx10 vcredistx12 vcredistx13 vcredistx15 (64-bit).
# Files go to your Downloads folder unless you pass -Dest.
# Exit code 1 when a download or install failed (not with irm | iex, where exit would close the window).

# Runs inside a script block so "irm | iex" leaves no functions or preference changes in your session.
& {
    param([string[]]$Apps, [string]$Dest = "$env:USERPROFILE\Downloads", [switch]$Install)

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'  # PS 5.1 progress bar slows downloads a lot; Save-Download draws its own
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Add-Type -AssemblyName System.Net.Http  # not loaded by default in Windows PowerShell 5.1

    #region Console UI (same look as Win11Cleanup)

    # Box-drawing and arrow characters are built at runtime so this file stays plain ASCII
    # (Windows PowerShell 5.1 misreads UTF-8 files without a BOM).
    $Glyph = @{
        H       = [string][char]0x2500
        V       = [string][char]0x2502
        TL      = [string][char]0x250C
        TR      = [string][char]0x2510
        BL      = [string][char]0x2514
        BR      = [string][char]0x2518
        LT      = [string][char]0x251C
        RT      = [string][char]0x2524
        Up      = [string][char]0x2191
        Down    = [string][char]0x2193
        Pointer = [string][char]0x25BA
        Full    = [string][char]0x2588
        Shade   = [string][char]0x2591
    }
    $TagColor = @{ eol = 'DarkYellow' }

    function Get-StatusStyle([string]$Status) {
        switch ($Status) {
            'OK'    { @{ Tag = '[ OK ]'; Color = 'Green' } }
            'FAIL'  { @{ Tag = '[FAIL]'; Color = 'Red' } }
            'SKIP'  { @{ Tag = '[SKIP]'; Color = 'DarkGray' } }
            default { @{ Tag = '      '; Color = 'Gray' } }
        }
    }

    function Write-Status([string]$Message, [string]$Level = 'INFO') {
        $style = Get-StatusStyle $Level
        Write-Host '   ' -NoNewline
        Write-Host $style.Tag -NoNewline -ForegroundColor $style.Color
        if ($Level -eq 'INFO') { Write-Host " $Message" -ForegroundColor Gray } else { Write-Host " $Message" }
    }

    function Format-Size([long]$Bytes) {
        if ($Bytes -ge 1GB) { return '{0:N2} GB' -f ($Bytes / 1GB) }
        if ($Bytes -ge 1MB) { return '{0:N2} MB' -f ($Bytes / 1MB) }
        if ($Bytes -ge 1KB) { return '{0:N2} KB' -f ($Bytes / 1KB) }
        return "$Bytes B"
    }

    function Format-Duration([TimeSpan]$Duration) {
        return '{0}:{1:00}' -f [int][math]::Floor($Duration.TotalMinutes), $Duration.Seconds
    }

    function Get-UiWidth {
        $width = 0
        try { $width = [Console]::WindowWidth } catch { $width = 0 }
        if ($width -lt 40) { $width = 80 }
        return [math]::Min($width - 1, 78)
    }

    function Test-RichConsole {
        if ($Host.Name -eq 'Windows PowerShell ISE Host') { return $false }
        try {
            if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
            return [Console]::WindowWidth -ge 60
        }
        catch { return $false }
    }

    function Format-Segment([string]$Text, [string]$Fg = 'Gray', [string]$Bg = '') {
        return @{ Text = $Text; Fg = $Fg; Bg = $Bg }
    }

    function Write-TuiLine {
        # Writes colored segments, clipped and padded to $Width so a redraw fully overwrites the line.
        param([object[]]$Segment = @(), [int]$Width, [string]$PadBg = '', [switch]$NoNewline)
        $length = 0
        foreach ($s in $Segment) {
            if (-not $s.Text) { continue }
            $remaining = $Width - $length
            if ($remaining -le 0) { break }
            $text = if ($s.Text.Length -gt $remaining) { $s.Text.Substring(0, $remaining) } else { $s.Text }
            $params = @{ Object = $text; NoNewline = $true; ForegroundColor = $s.Fg }
            if ($s.Bg) { $params.BackgroundColor = $s.Bg }
            Write-Host @params
            $length += $text.Length
        }
        if ($length -lt $Width) {
            $params = @{ Object = (' ' * ($Width - $length)); NoNewline = $true }
            if ($PadBg) { $params.BackgroundColor = $PadBg }
            Write-Host @params
        }
        if (-not $NoNewline) { Write-Host '' }
    }

    function Write-BoxHeader([string]$Title, [string]$Right = '', [string]$RightColor = 'DarkGray', [int]$Width) {
        $g = $Glyph
        $inner = $Width - 2
        # Drop the right-hand text (then shorten the title) when the window is too narrow.
        if ($Title.Length + $Right.Length + 3 -gt $inner) { $Right = '' }
        if ($Title.Length + 3 -gt $inner) { $Title = $Title.Substring(0, $inner - 3) }
        $gap = [math]::Max(1, $inner - $Title.Length - $Right.Length - 2)
        Write-TuiLine -Width $Width -Segment @((Format-Segment ($g.TL + $g.H * $inner + $g.TR) 'DarkCyan'))
        Write-TuiLine -Width $Width -Segment @(
            (Format-Segment $g.V 'DarkCyan')
            (Format-Segment $Title 'White')
            (Format-Segment (' ' * $gap))
            (Format-Segment $Right $RightColor)
            (Format-Segment '  ')
            (Format-Segment $g.V 'DarkCyan')
        )
        Write-TuiLine -Width $Width -Segment @((Format-Segment ($g.BL + $g.H * $inner + $g.BR) 'DarkCyan'))
    }

    function Write-MenuFrame([hashtable]$State, [int]$Width) {
        $g = $Glyph
        Write-BoxHeader -Title '  WINSTALLERS' -Right "Save to: $Dest" -Width $Width

        $group = ''
        for ($i = 0; $i -lt $State.Keys.Count; $i++) {
            $key = $State.Keys[$i]
            $app = $Catalog[$key]
            if ($app.Group -ne $group) {
                $group = $app.Group
                Write-TuiLine -Width $Width -Segment @((Format-Segment ('  ' + $group.ToUpperInvariant()) 'Cyan'))
            }

            $isCursor = $i -eq $State.Cursor
            $isOn = [bool]$State.Selected[$key]
            $bg = if ($isCursor) { 'DarkCyan' } else { '' }
            $pointer = if ($isCursor) { ' ' + $g.Pointer + ' ' } else { '   ' }
            $box = if ($isOn) { '[x]' } else { '[ ]' }
            $boxColor = if ($isOn) { 'Green' } else { 'Gray' }
            $textColor = if ($isCursor -or $isOn) { 'White' } else { 'Gray' }

            $tags = @($app.Tags | Where-Object { $_ })
            $tagWidth = 0
            foreach ($tag in $tags) { $tagWidth += $tag.Length + 2 }
            $gap = [math]::Max(1, $Width - 7 - $app.Title.Length - $tagWidth)

            $segments = New-Object System.Collections.Generic.List[hashtable]
            $segments.Add((Format-Segment $pointer 'White' $bg))
            $segments.Add((Format-Segment $box $boxColor $bg))
            $segments.Add((Format-Segment (' ' + $app.Title) $textColor $bg))
            $segments.Add((Format-Segment (' ' * $gap) 'Gray' $bg))
            foreach ($tag in $tags) { $segments.Add((Format-Segment ($tag + '  ') $TagColor[$tag] $bg)) }
            Write-TuiLine -Width $Width -Segment $segments.ToArray() -PadBg $bg
        }

        $current = $State.Keys[$State.Cursor]
        $desc = '  ' + $Catalog[$current].Description
        if ($desc.Length -gt $Width) { $desc = $desc.Substring(0, $Width - 3) + '...' }
        Write-TuiLine -Width $Width -Segment @((Format-Segment ($g.H * $Width) 'DarkGray'))
        Write-TuiLine -Width $Width -Segment @((Format-Segment $desc 'Gray'))
        Write-TuiLine -Width $Width -Segment @((Format-Segment ($g.H * $Width) 'DarkGray'))

        $help = @(($g.Up + $g.Down), 'Move', 'Space', 'Select', 'A', 'All', 'N', 'None', 'I', 'Install', 'Enter', 'Start', 'Esc', 'Quit')
        $separator = if ($Width -ge 64) { '  ' } else { ' ' }
        $segments = New-Object System.Collections.Generic.List[hashtable]
        $segments.Add((Format-Segment '  '))
        for ($i = 0; $i -lt $help.Count; $i += 2) {
            $prefix = if ($i -gt 0) { $separator } else { '' }
            $segments.Add((Format-Segment ($prefix + $help[$i]) 'White'))
            $segments.Add((Format-Segment (' ' + $help[$i + 1]) 'DarkGray'))
        }
        Write-TuiLine -Width $Width -Segment $segments.ToArray()

        # Bottom line: a message if there is one, otherwise the -Apps name of the highlighted app.
        $count = @($State.Keys | Where-Object { $State.Selected[$_] }).Count
        $right = "$count of $($State.Keys.Count) selected  "
        if ($Options.Install) { $right = "Install: on   $right" }
        $left = if ($State.Message) { '  ' + $State.Message } else { "  -Apps name: $current" }
        $leftColor = if ($State.Message) { 'Yellow' } else { 'DarkGray' }
        $maxLeft = $Width - $right.Length - 1
        if ($left.Length -gt $maxLeft) { $left = $left.Substring(0, $maxLeft) }
        Write-TuiLine -Width $Width -NoNewline -Segment @(
            (Format-Segment $left $leftColor)
            (Format-Segment (' ' * ($Width - $left.Length - $right.Length)))
            (Format-Segment $right 'DarkGray')
        )
    }

    function Write-ConfirmScreen([string[]]$Keys, [int]$Width) {
        Write-BoxHeader -Title '  READY TO START' -Width $Width
        Write-Host ''
        Write-Host '  These apps will be downloaded, in this order:' -ForegroundColor Gray
        Write-Host ''
        $n = 0
        foreach ($key in $Keys) {
            $n++
            Write-Host ('   {0,2}. ' -f $n) -NoNewline -ForegroundColor DarkGray
            Write-Host $Catalog[$key].Title -ForegroundColor White
        }
        Write-Host ''
        Write-Host '  Save to: ' -NoNewline -ForegroundColor Gray
        Write-Host $Dest -ForegroundColor Cyan
        if ($Options.Install) {
            Write-Host '  Then:    ' -NoNewline -ForegroundColor Gray
            Write-Host 'install each app silently' -ForegroundColor Yellow
        }
        Write-Host ''
        Write-Host '  Press ' -NoNewline -ForegroundColor Gray
        Write-Host 'Y' -NoNewline -ForegroundColor Green
        Write-Host ' to start, or any other key to go back.' -ForegroundColor Gray
    }

    function Show-AppMenu {
        # Full-screen arrow-key menu; returns the chosen keys, or nothing when cancelled.
        $keys = @($Catalog.Keys)
        $state = @{ Keys = $keys; Selected = @{}; Cursor = 0; Message = '' }

        # Rows Write-MenuFrame draws: 8 fixed rows, plus one per group header and one per app
        # (30 today, which fits the default 30-row console window).
        $groupCount = @($keys | ForEach-Object { $Catalog[$_].Group } | Select-Object -Unique).Count
        $menuHeight = 8 + $groupCount + $keys.Count

        try { [Console]::CursorVisible = $false } catch { Write-Verbose 'Cannot hide the cursor.' }
        try {
            $lastWidth = -1
            while ($true) {
                $width = Get-UiWidth
                $fits = $false
                try { $fits = [Console]::WindowHeight -ge $menuHeight } catch { $fits = $false }
                if ($width -ne $lastWidth -or -not $fits) {
                    Clear-Host
                    $lastWidth = $width
                }
                [Console]::SetCursorPosition(0, 0)
                Write-MenuFrame -State $state -Width $width
                $state.Message = ''

                $pressed = [Console]::ReadKey($true)
                switch ($pressed.Key) {
                    'UpArrow'   { $state.Cursor = ($state.Cursor + $keys.Count - 1) % $keys.Count }
                    'DownArrow' { $state.Cursor = ($state.Cursor + 1) % $keys.Count }
                    'Home'      { $state.Cursor = 0 }
                    'End'       { $state.Cursor = $keys.Count - 1 }
                    'Spacebar'  { $current = $keys[$state.Cursor]; $state.Selected[$current] = -not $state.Selected[$current] }
                    'A'         { foreach ($key in $keys) { $state.Selected[$key] = $true } }
                    'N'         { foreach ($key in $keys) { $state.Selected[$key] = $false } }
                    'I' {
                        if (Test-IsAdmin) { $Options.Install = -not $Options.Install }
                        else { $state.Message = 'Install needs PowerShell run as Administrator.' }
                    }
                    'Enter' {
                        $chosen = @($keys | Where-Object { $state.Selected[$_] })
                        if ($chosen.Count -eq 0) {
                            $state.Message = 'Nothing selected - press Space to select apps.'
                            break
                        }
                        Clear-Host
                        Write-ConfirmScreen -Keys $chosen -Width $width
                        $answer = [Console]::ReadKey($true)
                        Clear-Host
                        if ($answer.Key -eq [ConsoleKey]::Y) { return $chosen }
                    }
                    'Escape' { return }
                    'Q'      { return }
                }
            }
        }
        finally {
            try { [Console]::CursorVisible = $true } catch { Write-Verbose 'Cannot restore the cursor.' }
        }
    }

    function Show-AppMenuBasic {
        # Text menu for hosts without a real console (PowerShell ISE, redirected input, narrow windows).
        $keys = @($Catalog.Keys)
        Write-BoxHeader -Title '  WINSTALLERS' -Right "Save to: $Dest" -Width (Get-UiWidth)
        $group = ''
        for ($i = 0; $i -lt $keys.Count; $i++) {
            $app = $Catalog[$keys[$i]]
            if ($app.Group -ne $group) {
                $group = $app.Group
                Write-Host ('  ' + $group.ToUpperInvariant()) -ForegroundColor Cyan
            }
            Write-Host ('   {0,2}. ' -f ($i + 1)) -NoNewline -ForegroundColor DarkGray
            Write-Host $app.Title -NoNewline -ForegroundColor White
            Write-Host "  ($($keys[$i]))" -ForegroundColor DarkGray
        }
        Write-Host ''
        $answer = Read-Host '  Pick numbers or names, comma separated, or "all"'
        $picked = $answer -split '[,\s]+' | Where-Object { $_ } | ForEach-Object {
            if ($_ -match '^\d+$' -and [int]$_ -ge 1 -and [int]$_ -le $keys.Count) { $keys[[int]$_ - 1] } else { $_ }
        }
        if ($picked -and -not $Options.Install -and (Test-IsAdmin) -and "$(Read-Host '  Also install them silently? (y/N)')" -match '^[Yy]') {
            $Options.Install = $true
        }
        $picked
    }

    function Write-StepHeader([int]$Index, [int]$Total, [string]$Title) {
        $g = $Glyph
        $label = " [$Index/$Total] "
        $rest = [math]::Max(0, (Get-UiWidth) - 3 - $label.Length - $Title.Length)
        Write-Host ''
        Write-Host ($g.H * 2) -NoNewline -ForegroundColor DarkCyan
        Write-Host $label -NoNewline -ForegroundColor Cyan
        Write-Host "$Title " -NoNewline -ForegroundColor White
        Write-Host ($g.H * $rest) -ForegroundColor DarkCyan
    }

    function Write-RunSummary([object[]]$Results, [TimeSpan]$Elapsed) {
        $g = $Glyph
        $inner = (Get-UiWidth) - 2
        $titleWidth = [math]::Max(10, $inner - 30)

        Write-Host ''
        Write-Host ($g.TL + $g.H * $inner + $g.TR) -ForegroundColor DarkCyan
        Write-Host $g.V -NoNewline -ForegroundColor DarkCyan
        Write-Host '  SUMMARY'.PadRight($inner) -NoNewline -ForegroundColor White
        Write-Host $g.V -ForegroundColor DarkCyan
        Write-Host ($g.LT + $g.H * $inner + $g.RT) -ForegroundColor DarkCyan

        $total = [long]0
        foreach ($result in $Results) {
            $total += $result.Size
            $style = Get-StatusStyle $result.Status
            $title = $result.Title
            if ($title.Length -gt $titleWidth) { $title = $title.Substring(0, $titleWidth - 3) + '...' }
            $size = if ($result.Status -eq 'OK') { Format-Size $result.Size } else { '-' }
            $text = ' {0} {1,11}  {2,5}  ' -f $title.PadRight($titleWidth), $size, (Format-Duration $result.Duration)
            Write-Host $g.V -NoNewline -ForegroundColor DarkCyan
            Write-Host '  ' -NoNewline
            Write-Host $style.Tag -NoNewline -ForegroundColor $style.Color
            Write-Host $text -NoNewline
            Write-Host $g.V -ForegroundColor DarkCyan
        }

        $line = '  Downloaded: {0}   Time: {1}' -f (Format-Size $total), (Format-Duration $Elapsed)
        Write-Host ($g.LT + $g.H * $inner + $g.RT) -ForegroundColor DarkCyan
        Write-Host $g.V -NoNewline -ForegroundColor DarkCyan
        Write-Host $line.PadRight($inner) -NoNewline -ForegroundColor Green
        Write-Host $g.V -ForegroundColor DarkCyan
        Write-Host ($g.BL + $g.H * $inner + $g.BR) -ForegroundColor DarkCyan
    }

    function Write-DownloadProgress([long]$Done, $Total, [TimeSpan]$Elapsed) {
        # One line, redrawn in place: [ 42%] ########------------ 120.50 MB / 287.30 MB  12.30 MB/s
        # Cut to the window width: a wrapped line would add a new line on every redraw.
        $speed = (Format-Size ($Done / [math]::Max(0.001, $Elapsed.TotalSeconds))) + '/s'
        if ($Total) {
            $fill = [int][math]::Floor($Done * 20 / $Total)
            $segments = @(
                (Format-Segment ('   [{0,3}%] ' -f [int][math]::Floor($Done * 100 / $Total)) 'Cyan')
                (Format-Segment ($Glyph.Full * $fill) 'Cyan')
                (Format-Segment ($Glyph.Shade * (20 - $fill)) 'DarkGray')
                (Format-Segment (' {0} / {1}  {2}' -f (Format-Size $Done), (Format-Size $Total), $speed))
            )
        }
        else {
            $segments = @(
                (Format-Segment '   [....]' 'Cyan')
                (Format-Segment (' {0}  {1}' -f (Format-Size $Done), $speed))
            )
        }
        Write-Host "`r" -NoNewline
        Write-TuiLine -Width (Get-UiWidth) -NoNewline -Segment $segments
    }

    #endregion Console UI

    #region Download sources

    # Streams $Url to $Path; on a real console it shows a progress line while it runs.
    function Save-Download([string]$Url, [string]$Path) {
        $client = New-Object Net.Http.HttpClient
        $client.Timeout = [Threading.Timeout]::InfiniteTimeSpan  # like Invoke-WebRequest; large files take minutes
        $client.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 (Windows NT 10.0; Win64; x64) winstallers')
        try {
            $response = $client.GetAsync($Url, [Net.Http.HttpCompletionOption]::ResponseHeadersRead).GetAwaiter().GetResult()
            [void]$response.EnsureSuccessStatusCode()
            $total = $response.Content.Headers.ContentLength
            $in = $response.Content.ReadAsStreamAsync().GetAwaiter().GetResult()
            $out = [IO.File]::Create($Path)
            try {
                $buffer = New-Object byte[] 262144
                $done = [long]0
                $timer = [Diagnostics.Stopwatch]::StartNew()
                $nextDraw = 0
                while (($read = $in.Read($buffer, 0, $buffer.Length)) -gt 0) {
                    $out.Write($buffer, 0, $read)
                    $done += $read
                    if ($ShowProgress -and $timer.ElapsedMilliseconds -ge $nextDraw) {
                        Write-DownloadProgress $done $total $timer.Elapsed
                        $nextDraw = $timer.ElapsedMilliseconds + 250
                    }
                }
            }
            finally {
                $out.Dispose()
                $in.Dispose()
                if ($ShowProgress) { Write-Host ("`r" + ' ' * (Get-UiWidth) + "`r") -NoNewline }
            }
        }
        finally { $client.Dispose() }
    }

    # Latest GitHub/Codeberg release asset, checked against "<asset>.sha256sum" when the release has one.
    function Get-ReleaseAsset($ApiUrl, $Pattern) {
        $rel = Invoke-RestMethod $ApiUrl
        $asset = $rel.assets | Where-Object name -match $Pattern | Select-Object -First 1
        if (-not $asset) { throw "release $($rel.tag_name): no asset matching '$Pattern'" }
        $sum = $rel.assets | Where-Object name -eq "$($asset.name).sha256sum"
        @{ Url = $asset.browser_download_url; Name = $asset.name
           Hash = if ($sum) { ((Invoke-RestMethod $sum.browser_download_url).Trim() -split '\s+')[0] } }
    }

    # .NET Desktop Runtime x64 (includes the base .NET Runtime), checked against Microsoft's SHA512.
    function Get-DotNet($Channel) {
        $rel = (Invoke-RestMethod "https://builds.dotnet.microsoft.com/dotnet/release-metadata/$Channel/releases.json").releases[0]
        $file = $rel.windowsdesktop.files | Where-Object { $_.rid -eq 'win-x64' -and $_.name -like '*.exe' }
        @{ Url = $file.url; Name = Split-Path $file.url -Leaf; Hash = $file.hash }
    }

    # VLC has no API: read the installer name from the "last" folder, check against its .sha256.
    function Get-Vlc {
        $dir = 'https://download.videolan.org/pub/videolan/vlc/last/win64/'
        $name = [regex]::Match((Invoke-WebRequest $dir -UseBasicParsing).Content, 'vlc-[\d.]+-win64\.exe').Value
        if (-not $name) { throw "no installer found in $dir" }
        @{ Url = "$dir$name"; Name = $name
           Hash = ((Invoke-RestMethod "$dir$name.sha256").Trim() -split '\s+')[0] }
    }

    #endregion Download sources

    #region Install

    function Test-IsAdmin {
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }

    # Runs an installer silently, waits for it, and returns how it went; .msi files go through msiexec.
    function Install-App([string]$Path, [string]$Switches) {
        $file, $arguments = if ($Path -like '*.msi') { 'msiexec.exe', "/i `"$Path`" /qn /norestart" } else { $Path, $Switches }
        $startInfo = New-Object Diagnostics.ProcessStartInfo $file, $arguments
        $startInfo.UseShellExecute = $false
        # Waits for the installer only. Start-Process -Wait also waits for apps it launches, like Tailscale's tray app.
        $process = [Diagnostics.Process]::Start($startInfo)
        $process.WaitForExit()
        switch ($process.ExitCode) {
            0       { 'installed' }
            3010    { 'installed, restart needed' }
            1641    { 'installed, restart needed' }
            1638    { 'already installed' }  # this or a newer version is already there
            default { throw "installer exit code $_" }
        }
    }

    #endregion Install

    #region App catalog

    # Order here is the order apps are shown and downloaded in.
    # Source as a script block: looks up the latest version; the file keeps its versioned name and is skipped if already there.
    # Source as a plain URL: vendor's fixed "latest" link; saved as <name>-setup.exe and downloaded again on every run.
    # Silent: the installer's switches for -Install (.msi files need none: msiexec /qn is used).
    $Mozilla = 'https://download.mozilla.org/?os=win64&lang=en-US&product='
    $MsOld = 'https://download.microsoft.com/download/1/'
    $Catalog = [ordered]@{
        '7zip'          = @{ Group = 'Apps'; Title = '7-Zip'
            Description = 'File archiver. 64-bit installer from the official GitHub release.'
            Source = { Get-ReleaseAsset 'https://api.github.com/repos/ip7z/7zip/releases/latest' '^7z\d+-x64\.exe$' }
            Silent = '/S' }
        'dockerdesktop' = @{ Group = 'Apps'; Title = 'Docker Desktop'
            Description = 'Runs Linux containers on Windows. Large download.'
            Source = 'https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe'
            Silent = 'install --quiet --accept-license' }
        'firefox'       = @{ Group = 'Apps'; Title = 'Firefox'
            Description = 'Mozilla Firefox, 64-bit, English (US).'
            Source = "${Mozilla}firefox-latest-ssl"
            Silent = '/S' }
        'firefox-esr'   = @{ Group = 'Apps'; Title = 'Firefox ESR'
            Description = 'Firefox Extended Support Release, 64-bit, English (US).'
            Source = "${Mozilla}firefox-esr-latest-ssl"
            Silent = '/S' }
        'librewolf'     = @{ Group = 'Apps'; Title = 'LibreWolf Portable'
            Description = 'Privacy-focused Firefox fork. Portable zip, checked with SHA256.'
            Source = { Get-ReleaseAsset 'https://codeberg.org/api/v1/repos/librewolf/bsys6/releases/latest' '-windows-x86_64-portable\.zip$' } }
        'rustdesk'      = @{ Group = 'Apps'; Title = 'RustDesk'
            Description = 'Open-source remote desktop. 64-bit MSI installer from the GitHub release.'
            Source = { Get-ReleaseAsset 'https://api.github.com/repos/rustdesk/rustdesk/releases/latest' '-x86_64\.msi$' } }
        'steam'         = @{ Group = 'Apps'; Title = 'Steam'
            Description = 'Valve game store and launcher. Small setup that downloads the rest.'
            Source = 'https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe'
            Silent = '/S' }
        'tailscale'     = @{ Group = 'Apps'; Title = 'Tailscale'
            Description = 'WireGuard-based private network (VPN).'
            Source = 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe'
            Silent = '/install /quiet /norestart' }
        'vlc'           = @{ Group = 'Apps'; Title = 'VLC media player'
            Description = 'Plays almost any video or audio file. 64-bit, checked with SHA256.'
            Source = { Get-Vlc }
            Silent = '/S' }
        '.netx8'        = @{ Group = 'Runtimes'; Title = '.NET 8 Desktop Runtime (x64)'; Tags = 'eol'
            Description = 'Checked with SHA512. Out of support since 2026-11-10.'
            Source = { Get-DotNet '8.0' }
            Silent = '/install /quiet /norestart' }
        '.netx9'        = @{ Group = 'Runtimes'; Title = '.NET 9 Desktop Runtime (x64)'; Tags = 'eol'
            Description = 'Checked with SHA512. Out of support since 2026-11-10.'
            Source = { Get-DotNet '9.0' }
            Silent = '/install /quiet /norestart' }
        '.netx10'       = @{ Group = 'Runtimes'; Title = '.NET 10 Desktop Runtime (x64)'
            Description = 'Long-term support release. Checked with SHA512.'
            Source = { Get-DotNet '10.0' }
            Silent = '/install /quiet /norestart' }
        'vcredist10'    = @{ Group = 'Runtimes'; Title = 'Visual C++ 2010 (x86)'; Tags = 'eol'
            Description = 'Visual C++ 2010 SP1 runtime for older apps. Out of support since 2020.'
            Source = "${MsOld}6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x86.exe"
            Silent = '/q /norestart' }
        'vcredistx10'   = @{ Group = 'Runtimes'; Title = 'Visual C++ 2010 (x64)'; Tags = 'eol'
            Description = 'Visual C++ 2010 SP1 runtime for older apps. Out of support since 2020.'
            Source = "${MsOld}6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x64.exe"
            Silent = '/q /norestart' }
        'vcredist12'    = @{ Group = 'Runtimes'; Title = 'Visual C++ 2012 (x86)'; Tags = 'eol'
            Description = 'Visual C++ 2012 Update 4 runtime for older apps. Unsupported since 2023.'
            Source = "${MsOld}6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x86.exe"
            Silent = '/install /quiet /norestart' }
        'vcredistx12'   = @{ Group = 'Runtimes'; Title = 'Visual C++ 2012 (x64)'; Tags = 'eol'
            Description = 'Visual C++ 2012 Update 4 runtime for older apps. Unsupported since 2023.'
            Source = "${MsOld}6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x64.exe"
            Silent = '/install /quiet /norestart' }
        'vcredist13'    = @{ Group = 'Runtimes'; Title = 'Visual C++ 2013 (x86)'; Tags = 'eol'
            Description = 'Visual C++ 2013 Update 5 runtime for older apps. Unsupported since 2024.'
            Source = 'https://download.visualstudio.microsoft.com/download/pr/10912113/5da66ddebb0ad32ebd4b922fd82e8e25/vcredist_x86.exe'
            Silent = '/install /quiet /norestart' }
        'vcredistx13'   = @{ Group = 'Runtimes'; Title = 'Visual C++ 2013 (x64)'; Tags = 'eol'
            Description = 'Visual C++ 2013 Update 5 runtime for older apps. Unsupported since 2024.'
            Source = 'https://download.visualstudio.microsoft.com/download/pr/10912041/cee5d6bca2ddbcd039da727bf4acb48a/vcredist_x64.exe'
            Silent = '/install /quiet /norestart' }
        'vcredist15'    = @{ Group = 'Runtimes'; Title = 'Visual C++ 2015-2026 (x86)'
            Description = 'Visual C++ v14 runtime for apps built with Visual Studio 2015 to 2026.'
            Source = 'https://aka.ms/vc14/vc_redist.x86.exe'
            Silent = '/install /quiet /norestart' }
        'vcredistx15'   = @{ Group = 'Runtimes'; Title = 'Visual C++ 2015-2026 (x64)'
            Description = 'Visual C++ v14 runtime for apps built with Visual Studio 2015 to 2026.'
            Source = 'https://aka.ms/vc14/vc_redist.x64.exe'
            Silent = '/install /quiet /norestart' }
    }

    #endregion App catalog

    #region Main

    $keys = @($Catalog.Keys)
    $Apps = @($Apps -split '[,\s]+' | Where-Object { $_ })  # -File passes "a,b" as one string; "a, b" works too
    $interactive = $Apps.Count -eq 0
    $Options = @{ Install = [bool]$Install }  # the menu can turn Install on or off
    if ($interactive) {
        $Apps = @(if (Test-RichConsole) { Show-AppMenu } else { Show-AppMenuBasic })
        if ($Apps.Count -eq 0) { Write-Host '  Cancelled. Nothing was downloaded.'; return }
    }

    # Ordinal match: on e.g. Turkish Windows, culture-aware case rules do not match "I" with "i".
    $picked = @()
    $bad = @()
    foreach ($name in $Apps) {
        $match = @($keys | Where-Object { [string]::Equals($_, $name, [StringComparison]::OrdinalIgnoreCase) })
        if ($name -eq 'all') { $picked += $keys } elseif ($match.Count) { $picked += $match[0] } else { $bad += $name }
    }
    if ($bad.Count -or -not $picked.Count) { throw "Unknown or no app: '$($bad -join ', ')'. Valid: all, $($keys -join ', ')" }
    $picked = @($keys | Where-Object { $picked -contains $_ })  # catalog order, no duplicates
    if ($Options.Install -and -not (Test-IsAdmin)) {
        throw 'Install needs PowerShell run as Administrator: right-click PowerShell, "Run as administrator", then run this again.'
    }

    # Full path: .NET file calls resolve relative paths against the process folder, not PowerShell's location.
    $Dest = (New-Item -ItemType Directory -Force -Path $Dest).FullName
    $ShowProgress = Test-RichConsole  # no redrawn lines in logs or redirected output
    $noun = if ($picked.Count -eq 1) { 'app' } else { 'apps' }
    if ($Options.Install) { $noun += ' + install' }
    Write-BoxHeader -Title '  WINSTALLERS' -Right "$($picked.Count) $noun" -Width (Get-UiWidth)
    $stopwatch = [Diagnostics.Stopwatch]::StartNew()

    $results = @()
    for ($i = 0; $i -lt $picked.Count; $i++) {
        $key = $picked[$i]
        $app = $Catalog[$key]
        Write-StepHeader -Index ($i + 1) -Total $picked.Count -Title $app.Title
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $status = 'OK'
        $title = $app.Title
        $size = [long]0
        $out = $null
        try {
            $versioned = $app.Source -is [scriptblock]
            if ($versioned) {
                $info = & $app.Source
                $out = Join-Path $Dest $info.Name
            }
            else {
                $info = @{ Url = $app.Source }
                $out = Join-Path $Dest "$key-setup.exe"
            }
            if ($versioned -and (Test-Path -LiteralPath $out)) {
                Write-Status "Already downloaded: $out" 'SKIP'
                $status = 'SKIP'
            }
            else {
                Write-Status "Downloading $($info.Url)"
                # .part: an aborted download is never mistaken for a finished one.
                Save-Download $info.Url "$out.part"
                if ($info.Hash) {
                    $alg = if ($info.Hash.Length -eq 128) { 'SHA512' } else { 'SHA256' }
                    if ((Get-FileHash -LiteralPath "$out.part" -Algorithm $alg).Hash -ne $info.Hash) {
                        throw "$alg mismatch, download deleted."
                    }
                    Write-Status "$alg checksum matches." 'OK'
                }
                Move-Item -LiteralPath "$out.part" -Destination $out -Force
                $size = (Get-Item -LiteralPath $out).Length
                Write-Status "Saved $out" 'OK'
            }
            if ($Options.Install -and -not $app.Silent -and $out -notlike '*.msi') {
                Write-Status 'Portable, nothing to install.' 'SKIP'
            }
            elseif ($Options.Install) {
                Write-Status 'Installing silently...'
                $note = Install-App $out $app.Silent
                Write-Status "Installer finished: $note." 'OK'
                $title += " ($note)"
            }
        }
        catch {
            # Base exception: .NET method errors arrive wrapped in "Exception calling ... with 0 argument(s)".
            Write-Status $_.Exception.GetBaseException().Message 'FAIL'
            $status = 'FAIL'
        }
        finally {
            # A failed, mismatched or Ctrl+C-stopped download leaves no half file; after a success it is already renamed.
            if ($out) { Remove-Item -LiteralPath "$out.part" -ErrorAction SilentlyContinue }
        }
        $results += [pscustomobject]@{ Title = $title; Status = $status; Size = $size; Duration = $timer.Elapsed }
    }

    Write-RunSummary -Results $results -Elapsed $stopwatch.Elapsed
    Write-Host "  Saved to: $Dest" -ForegroundColor DarkGray

    # Exit code 1 when a download or install failed. Not with irm | iex: there, exit would close the PowerShell window.
    if (@($results | Where-Object Status -eq 'FAIL').Count -and $PSCommandPath) { exit 1 }

    #endregion Main
} @args
