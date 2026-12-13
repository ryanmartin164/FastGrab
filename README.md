<p align="center"><img src="website/img/icon.png" width="96" alt="FastGrab icon"></p>

# FastGrab

A small screenshot tool for Windows and Mac. Press a key, drag a frame, mark it up right on the screen, and paste. No editor window opens and nothing is uploaded.

![A screenshot being marked up with numbered steps, a spotlight and an arrow](website/img/overlay.png)

## Install

**Windows 10 or 11.** Open PowerShell (press Start, type PowerShell, press Enter) and paste:

```powershell
irm https://raw.githubusercontent.com/ryanmartin164/FastGrab/main/install.ps1 | iex
```

FastGrab goes into your user folder, shows up in the Start menu, and waits in the system tray. Press PrtSc to take a screenshot. No administrator rights needed.

**macOS 15 or later.** Open Terminal (press Command+Space, type Terminal, press Return) and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/ryanmartin164/FastGrab/main/install.sh | bash
```

FastGrab goes into Applications and waits in the menu bar. Press Shift+Command+9 to take a screenshot. The first time, macOS asks for Screen Recording permission. Turn FastGrab on in System Settings under Privacy & Security, Screen & System Audio Recording, then quit FastGrab and open it again.

Run the same line again any time to update. You can also download the zips from the [latest release](https://github.com/ryanmartin164/FastGrab/releases/latest).

## What it does

- **Numbered steps.** Click to drop 1, 2, 3. Delete one and the rest renumber.
- **Spotlight.** Drag a box and everything outside it goes dark.
- **Redact.** Blur an account number or a name too heavily to read back.
- **Arrows, boxes, ellipses, pen, marker and text,** in seven line styles, with a shadow or outline for busy backgrounds.
- **Print shapes.** Lock the frame to 4×6, 5×7, Letter or Tabloid and print straight from the frame.
- **Toolbars where you want them.** Dock them to any side of the frame or float them. They stay put.
- **Edit after the fact.** Click any drawing to move, resize, recolour or delete it.
- **Copy, save or print** with one key each. Enter copies and closes.

The full key list is in the read-me inside each app folder: [Mac](FastGrab-Mac/README.txt), [Windows](FastGrab-Windows/README.txt).

## Privacy

FastGrab has no server, no account and no analytics. It never connects to the internet. The picture goes only to your clipboard, a file you pick, or your printer.

## Build it yourself

- `FastGrab-Mac/` is the Mac app in Swift. Run `./build.sh` there to get `build/FastGrab.app` and a zip. Needs Xcode or the Swift toolchain.
- `FastGrab-Windows/` is the Windows app in C# with WinForms on .NET Framework 4.8. Run `./build.sh` there (macOS, Linux or Git Bash) with the .NET SDK to get `FastGrab.exe` and a zip.
- `website/` is a one-page site for the app.

Neither app is signed by Apple or Microsoft. The install lines above avoid the "unverified app" warnings. If you download a zip by hand, Windows may show "Windows protected your PC" (choose More info, then Run anyway), and macOS may ask you to allow it under System Settings, Privacy & Security.

## License

[MIT](LICENSE). Built by Ryan Martin.
