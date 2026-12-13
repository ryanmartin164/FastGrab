# Installs or updates FastGrab on Windows 10 or 11. Paste this into PowerShell:
#
#   irm https://raw.githubusercontent.com/ryanmartin164/FastGrab/main/install.ps1 | iex
#
# It downloads the latest release into %LOCALAPPDATA%\Programs\FastGrab, adds FastGrab to the
# Start menu, and starts it. No administrator rights are needed. Run it again any time to update.
#
# For testing: $env:FASTGRAB_ZIP_URL points it at another zip, $env:FASTGRAB_APP_DIR picks the
# folder, and $env:FASTGRAB_NO_LAUNCH = "1" skips stopping and starting the app and the Start menu
# shortcut.

& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'   # the progress bar makes downloads very slow in Windows PowerShell 5.1
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

    $zipUrl = if ($env:FASTGRAB_ZIP_URL) { $env:FASTGRAB_ZIP_URL } else { 'https://github.com/ryanmartin164/FastGrab/releases/latest/download/FastGrab-Windows.zip' }
    $dest = if ($env:FASTGRAB_APP_DIR) { $env:FASTGRAB_APP_DIR } else { Join-Path $env:LOCALAPPDATA 'Programs\FastGrab' }
    $launch = -not $env:FASTGRAB_NO_LAUNCH

    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('FastGrab-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        Write-Host 'Downloading FastGrab...'
        $zip = Join-Path $tmp 'FastGrab-Windows.zip'
        Invoke-WebRequest -Uri $zipUrl -OutFile $zip -UseBasicParsing
        Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'unzipped') -Force
        $src = Join-Path $tmp 'unzipped\FastGrab'
        if (-not (Test-Path (Join-Path $src 'FastGrab.exe'))) {
            throw 'The download did not contain FastGrab.exe. Nothing was changed.'
        }

        if ($launch) {
            # FrameIt is FastGrab's old name. Two copies would fight over the screenshot key.
            $running = Get-Process -Name 'FastGrab', 'FrameIt' -ErrorAction SilentlyContinue
            if ($running) {
                Write-Host 'Closing the running copy...'
                $running | Stop-Process -Force
                Start-Sleep -Seconds 1
            }
        }

        New-Item -ItemType Directory -Path $dest -Force | Out-Null
        Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force
        Get-ChildItem -Path $dest -Recurse -File | Unblock-File
        $exe = Join-Path $dest 'FastGrab.exe'
        $version = ((Get-Item $exe).VersionInfo.ProductVersion -split '\+')[0]

        if ($launch) {
            $programs = [Environment]::GetFolderPath('Programs')
            $shell = New-Object -ComObject WScript.Shell
            $link = $shell.CreateShortcut((Join-Path $programs 'FastGrab.lnk'))
            $link.TargetPath = $exe
            $link.WorkingDirectory = $dest
            $link.Description = 'FastGrab screenshot tool'
            $link.Save()

            # If "Start FastGrab when I sign in" was on for an older copy somewhere else, point it here.
            $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
            $run = Get-ItemProperty -Path $runKey -ErrorAction SilentlyContinue
            if ($run -and ($run.PSObject.Properties.Name -contains 'FastGrab' -or $run.PSObject.Properties.Name -contains 'FrameIt')) {
                Remove-ItemProperty -Path $runKey -Name 'FrameIt' -ErrorAction SilentlyContinue
                Set-ItemProperty -Path $runKey -Name 'FastGrab' -Value ('"' + $exe + '"')
            }
        }

        Write-Host "Installed FastGrab $version in $dest."
        if ($launch) {
            Start-Process -FilePath $exe
            Write-Host ''
            Write-Host 'FastGrab is in the system tray next to the clock. Press PrtSc to take a screenshot.'
            Write-Host 'It is also in the Start menu. Right-click the tray icon for Settings.'
        }
    }
    finally {
        Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
