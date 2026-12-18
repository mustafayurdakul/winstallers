# winstallers

Downloads the latest Windows installers for common apps, straight from each vendor.

## Run

```powershell
irm https://mustafayurdakul.github.io/winstallers | iex
```

Opens a menu: Up/Down move, Space select, A all, N none, Enter review and start, Esc quit.
Apps marked `eol` are out of support; download them only for software that still needs them.

Skip the menu:

```powershell
& ([scriptblock]::Create((irm https://mustafayurdakul.github.io/winstallers))) -Apps rustdesk,vlc
```

Same script, straight from the repo: `https://raw.githubusercontent.com/mustafayurdakul/winstallers/main/winstallers.ps1`.

Files go to your Downloads folder; add `-Dest C:\path` to change it. Works in Windows PowerShell 5.1 and PowerShell 7.

## Apps

| Name | App | Source | Checked |
|------|-----|--------|---------|
| `.netx8` `.netx9` `.netx10` | .NET Desktop Runtime x64 | Microsoft release metadata | SHA512 |
| `7zip` | 7-Zip x64 | GitHub `ip7z/7zip` | |
| `dockerdesktop` | Docker Desktop | desktop.docker.com | |
| `firefox` `firefox-esr` | Firefox, Firefox ESR (win64, en-US) | download.mozilla.org | |
| `librewolf` | LibreWolf Portable x64 (zip) | Codeberg `librewolf/bsys6` | SHA256 |
| `msiafterburner` | MSI Afterburner, newest beta (zip or rar with setup) | Guru3D's Afterburner folders on ftp.nluug.nl | |
| `rustdesk` | RustDesk x64 | GitHub `rustdesk/rustdesk` | |
| `steam` | Steam | cdn.akamai.steamstatic.com | |
| `tailscale` | Tailscale | pkgs.tailscale.com | |
| `vcredist10` `12` `13` `15` | Visual C++ 2010, 2012, 2013, v14 (2015+) x86 | Microsoft | |
| `vcredistx10` `x12` `x13` `x15` | same, x64 | Microsoft | |
| `vlc` | VLC x64 | download.videolan.org | SHA256 |

Apps with a version lookup keep the versioned file name and are skipped if already downloaded.
The rest use the vendor's fixed "latest" link: they are saved as `<app>-setup.exe` and downloaded again on every run.

`irm | iex` runs whatever is at that URL. Read the script before you run it.
