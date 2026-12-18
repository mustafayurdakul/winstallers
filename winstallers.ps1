# winstallers: downloads the latest Windows installers for the apps you pick.
#
#   irm https://raw.githubusercontent.com/mustafayurdakul/winstallers/main/winstallers.ps1 | iex
#       shows a menu
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/mustafayurdakul/winstallers/main/winstallers.ps1))) -Apps rustdesk,vlc
#       no menu; -Apps all for everything, -Dest C:\path to change the folder
#   powershell -ExecutionPolicy Bypass -File .\winstallers.ps1 -Apps rustdesk,vlc
#       same, from a local copy
#
# Names with "x" (vcredistx15, .netx10) are 64-bit; vcredist10..15 are 32-bit; everything else is 64-bit.
# Files go to your Downloads folder unless you pass -Dest.

# Runs inside a script block so "irm | iex" leaves no functions or preference changes in your session.
& {
    param([string[]]$Apps, [string]$Dest = "$env:USERPROFILE\Downloads")

    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'  # PS 5.1 progress bar slows downloads a lot
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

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

    # Script block: looks up the latest version; the file keeps its versioned name and is skipped if already there.
    # Plain URL: vendor's fixed "latest" link; saved as <app>-setup.exe and downloaded again on every run.
    $Mozilla = 'https://download.mozilla.org/?os=win64&lang=en-US&product='
    $MsOld = 'https://download.microsoft.com/download/1/'
    $Catalog = [ordered]@{
        '.netx10'       = { Get-DotNet '10.0' }
        '.netx8'        = { Get-DotNet '8.0' }
        '.netx9'        = { Get-DotNet '9.0' }
        '7zip'          = { Get-ReleaseAsset 'https://api.github.com/repos/ip7z/7zip/releases/latest' '^7z\d+-x64\.exe$' }
        'dockerdesktop' = 'https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe'
        'firefox-esr'   = "${Mozilla}firefox-esr-latest-ssl"
        'firefox'       = "${Mozilla}firefox-latest-ssl"
        'librewolf'     = { Get-ReleaseAsset 'https://codeberg.org/api/v1/repos/librewolf/bsys6/releases/latest' '-windows-x86_64-portable\.zip$' }
        'rustdesk'      = { Get-ReleaseAsset 'https://api.github.com/repos/rustdesk/rustdesk/releases/latest' '-x86_64\.exe$' }
        'steam'         = 'https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe'
        'tailscale'     = 'https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe'
        'vcredist10'    = "${MsOld}6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x86.exe"
        'vcredist12'    = "${MsOld}6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x86.exe"
        'vcredist13'    = 'https://download.visualstudio.microsoft.com/download/pr/10912113/5da66ddebb0ad32ebd4b922fd82e8e25/vcredist_x86.exe'
        'vcredist15'    = 'https://aka.ms/vc14/vc_redist.x86.exe'
        'vcredistx10'   = "${MsOld}6/5/165255E7-1014-4D0A-B094-B6A430A6BFFC/vcredist_x64.exe"
        'vcredistx12'   = "${MsOld}6/B/16B06F60-3B20-4FF2-B699-5E9B7962F9AE/VSU_4/vcredist_x64.exe"
        'vcredistx13'   = 'https://download.visualstudio.microsoft.com/download/pr/10912041/cee5d6bca2ddbcd039da727bf4acb48a/vcredist_x64.exe'
        'vcredistx15'   = 'https://aka.ms/vc14/vc_redist.x64.exe'
        'vlc'           = { Get-Vlc }
    }
    $keys = @($Catalog.Keys)

    $Apps = $Apps -split ',' | Where-Object { $_ }  # -File passes "a,b" as one string
    if (-not $Apps) {
        for ($i = 0; $i -lt $keys.Count; $i++) { Write-Host ('{0,3}) {1}' -f ($i + 1), $keys[$i]) }
        $Apps = (Read-Host 'Pick numbers or names, comma separated, or "all"') -split '[,\s]+' | Where-Object { $_ } |
            ForEach-Object { if ($_ -match '^\d+$' -and [int]$_ -ge 1 -and [int]$_ -le $keys.Count) { $keys[[int]$_ - 1] } else { $_ } }
    }
    if ($Apps -contains 'all') { $Apps = $keys }
    $bad = @($Apps | Where-Object { -not $Catalog.Contains($_) })
    if ($bad -or -not $Apps) { throw "Unknown or no app: '$($bad -join ', ')'. Valid: all, $($keys -join ', ')" }

    New-Item -ItemType Directory -Force -Path $Dest | Out-Null
    $failed = @()
    foreach ($app in $Apps | Select-Object -Unique) {
        try {
            $entry = $Catalog[$app]
            if ($entry -is [scriptblock]) {
                $info = & $entry
                $out = Join-Path $Dest $info.Name
                if (Test-Path $out) { Write-Host "${app}: already have $out"; continue }
            } else {
                $info = @{ Url = $entry }
                $out = Join-Path $Dest "$app-setup.exe"
            }
            Write-Host "${app}: downloading $($info.Url)"
            Invoke-WebRequest $info.Url -OutFile "$out.part" -UseBasicParsing  # .part: an aborted download is never mistaken for a finished one
            if ($info.Hash) {
                $alg = if ($info.Hash.Length -eq 128) { 'SHA512' } else { 'SHA256' }
                if ((Get-FileHash "$out.part" -Algorithm $alg).Hash -ne $info.Hash) {
                    Remove-Item "$out.part"
                    throw "$alg mismatch, download deleted"
                }
                Write-Host "  $alg OK"
            }
            Move-Item "$out.part" $out -Force
            Write-Host "  saved $out"
        } catch {
            Write-Warning "${app}: $_"
            $failed += $app
        }
    }
    # throw, not exit: exit would close the window of someone running this through irm | iex
    if ($failed) { throw "Failed: $($failed -join ', ')" }
} @args
