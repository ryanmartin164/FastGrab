// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Printing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

namespace FastGrab
{
    internal static class Native
    {
        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll")]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT { public int X; public int Y; }

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromPoint(POINT pt, uint flags);

        [DllImport("shcore.dll")]
        private static extern int GetDpiForMonitor(IntPtr monitor, int dpiType, out uint dpiX, out uint dpiY);

        /// <summary>Display scaling (1.0 = 100%, 1.5 = 150%…) of the monitor under a screen point.</summary>
        public static float ScaleAt(Point screenPoint)
        {
            try
            {
                IntPtr monitor = MonitorFromPoint(new POINT { X = screenPoint.X, Y = screenPoint.Y }, 2);
                uint dx, dy;
                if (monitor != IntPtr.Zero && GetDpiForMonitor(monitor, 0, out dx, out dy) == 0 && dx > 0)
                    return Math.Max(1f, dx / 96f);
            }
            catch { }
            try
            {
                using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) return Math.Max(1f, g.DpiX / 96f);
            }
            catch { return 1f; }
        }
    }

    /// <summary>A locked selection shape for common print sizes. Ratio is width / height.</summary>
    internal sealed class SizePreset
    {
        public readonly string Id, MenuTitle, ShortTitle;
        public readonly float Ratio;

        private SizePreset(string id, string menuTitle, string shortTitle, float ratio)
        {
            Id = id; MenuTitle = menuTitle; ShortTitle = shortTitle; Ratio = ratio;
        }

        // Letter and Tabloid use the printable area inside 0.5-inch margins.
        public static readonly SizePreset[] All =
        {
            new SizePreset("4x6L", "4 × 6 in — Landscape", "4×6", 6f / 4f),
            new SizePreset("4x6P", "4 × 6 in — Portrait", "4×6", 4f / 6f),
            new SizePreset("5x7L", "5 × 7 in — Landscape", "5×7", 7f / 5f),
            new SizePreset("5x7P", "5 × 7 in — Portrait", "5×7", 5f / 7f),
            new SizePreset("letterL", "Letter 8.5 × 11 (inside margins) — Landscape", "Letter", 10f / 7.5f),
            new SizePreset("letterP", "Letter 8.5 × 11 (inside margins) — Portrait", "Letter", 7.5f / 10f),
            new SizePreset("tabloidL", "Tabloid 11 × 17 (inside margins) — Landscape", "Tabloid", 16f / 10f),
            new SizePreset("tabloidP", "Tabloid 11 × 17 (inside margins) — Portrait", "Tabloid", 10f / 16f),
        };

        public static SizePreset WithId(string id)
        {
            foreach (SizePreset p in All) if (p.Id == id) return p;
            return null;
        }
    }

    /// <summary>User settings, kept in %APPDATA%\FastGrab\settings.ini.</summary>
    internal static class AppSettings
    {
        public static Keys Hotkey = Keys.PrintScreen;
        public static bool SaveAsJpeg;
        public static int JpegQuality = 90;
        public static bool RememberArea = true;
        public static Rectangle LastArea = Rectangle.Empty; // screen coordinates
        public static string LastPreset = "";
        public static float StrokeWidth = 3f;
        public static Color DrawColor = Color.FromArgb(255, 45, 33);
        public static LineStyle DrawStyle = LineStyle.Solid;
        public static Effect DrawEffect = Effect.None;
        public static string LastSaveFolder = "";
        public static readonly BarPlacement DefaultToolsBar = BarPlacement.Docked(DockEdge.Right);
        public static readonly BarPlacement DefaultActionsBar = BarPlacement.Docked(DockEdge.Bottom);
        public static BarPlacement ToolsBar = BarPlacement.Docked(DockEdge.Right);
        public static BarPlacement ActionsBar = BarPlacement.Docked(DockEdge.Bottom);
        public static bool FirstRun;

        public static string Folder
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "FastGrab"); }
        }

        private static string FilePath { get { return Path.Combine(Folder, "settings.ini"); } }

        /// <summary>
        /// The app was called FrameIt up to version 1.5. The first time the renamed app runs, it takes
        /// over the old settings and the old "start when I sign in" entry, so nothing has to be set again.
        /// </summary>
        private static void MoveFromOldName()
        {
            const string oldName = "FrameIt";
            try
            {
                string oldFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), oldName, "settings.ini");
                if (!File.Exists(FilePath) && File.Exists(oldFile))
                {
                    Directory.CreateDirectory(Folder);
                    File.Copy(oldFile, FilePath);
                }
            }
            catch { }
            try
            {
                using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey, true))
                {
                    if (key != null && key.GetValue(oldName) != null)
                    {
                        key.DeleteValue(oldName, false);
                        key.SetValue("FastGrab", "\"" + Application.ExecutablePath + "\"");
                    }
                }
            }
            catch { }
        }

        public static void Load()
        {
            MoveFromOldName();
            try
            {
                if (!File.Exists(FilePath)) { FirstRun = true; return; }
                var map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (string line in File.ReadAllLines(FilePath))
                {
                    int i = line.IndexOf('=');
                    if (i > 0) map[line.Substring(0, i).Trim()] = line.Substring(i + 1).Trim();
                }
                string v;
                int n;
                float f;
                if (map.TryGetValue("Hotkey", out v) && int.TryParse(v, out n) && (((Keys)n) & Keys.KeyCode) != Keys.None) Hotkey = (Keys)n;
                if (map.TryGetValue("Format", out v)) SaveAsJpeg = v.Equals("jpeg", StringComparison.OrdinalIgnoreCase);
                if (map.TryGetValue("JpegQuality", out v) && int.TryParse(v, out n)) JpegQuality = Math.Min(100, Math.Max(1, n));
                if (map.TryGetValue("RememberArea", out v)) RememberArea = v == "1";
                if (map.TryGetValue("LastPreset", out v)) LastPreset = v;
                if (map.TryGetValue("LastSaveFolder", out v)) LastSaveFolder = v;
                if (map.TryGetValue("StrokeWidth", out v) && float.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out f))
                    StrokeWidth = Math.Min(30f, Math.Max(1f, f));
                if (map.TryGetValue("Color", out v) && v.Length == 6 && int.TryParse(v, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out n))
                    DrawColor = Color.FromArgb(255, (n >> 16) & 0xFF, (n >> 8) & 0xFF, n & 0xFF);
                if (map.TryGetValue("LineStyle", out v)) DrawStyle = LineStyles.Parse(v);
                if (map.TryGetValue("Effect", out v)) DrawEffect = Effects.Parse(v);
                if (map.TryGetValue("ToolsBar", out v)) ToolsBar = BarPlacement.Parse(v, DefaultToolsBar);
                if (map.TryGetValue("ActionsBar", out v)) ActionsBar = BarPlacement.Parse(v, DefaultActionsBar);
                if (map.TryGetValue("LastArea", out v))
                {
                    string[] p = v.Split(',');
                    int x, y, w, h;
                    if (p.Length == 4 && int.TryParse(p[0], out x) && int.TryParse(p[1], out y) &&
                        int.TryParse(p[2], out w) && int.TryParse(p[3], out h) && w > 0 && h > 0)
                        LastArea = new Rectangle(x, y, w, h);
                }
            }
            catch { }
        }

        public static void Save()
        {
            try
            {
                Directory.CreateDirectory(Folder);
                var lines = new List<string>
                {
                    "Hotkey=" + (int)Hotkey,
                    "Format=" + (SaveAsJpeg ? "jpeg" : "png"),
                    "JpegQuality=" + JpegQuality,
                    "RememberArea=" + (RememberArea ? "1" : "0"),
                    "LastArea=" + LastArea.X + "," + LastArea.Y + "," + LastArea.Width + "," + LastArea.Height,
                    "LastPreset=" + LastPreset,
                    "StrokeWidth=" + StrokeWidth.ToString("0.##", CultureInfo.InvariantCulture),
                    "Color=" + DrawColor.R.ToString("X2") + DrawColor.G.ToString("X2") + DrawColor.B.ToString("X2"),
                    "LineStyle=" + DrawStyle,
                    "Effect=" + DrawEffect,
                    "LastSaveFolder=" + LastSaveFolder,
                    "ToolsBar=" + ToolsBar.Stored(),
                    "ActionsBar=" + ActionsBar.Stored(),
                };
                File.WriteAllLines(FilePath, lines);
                FirstRun = false;
            }
            catch { }
        }

        // "Start with Windows" lives in the per-user Run key; no administrator rights needed.
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

        public static bool StartWithWindows
        {
            get
            {
                try
                {
                    using (RegistryKey key = Registry.CurrentUser.OpenSubKey(RunKey))
                        return key != null && key.GetValue("FastGrab") != null;
                }
                catch { return false; }
            }
            set
            {
                using (RegistryKey key = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (key == null) return;
                    if (value) key.SetValue("FastGrab", "\"" + Application.ExecutablePath + "\"");
                    else key.DeleteValue("FastGrab", false);
                }
            }
        }
    }

    internal static class Output
    {
        public static void CopyToClipboard(Bitmap bitmap)
        {
            var data = new DataObject();
            data.SetImage(bitmap);
            // Also offer PNG, which some programs prefer over the plain bitmap.
            var png = new MemoryStream();
            bitmap.Save(png, ImageFormat.Png);
            data.SetData("PNG", false, png);
            Clipboard.SetDataObject(data, true, 10, 100);
        }

        /// <summary>
        /// Shows the Windows print window and prints the image on one page, turned to suit its shape
        /// and as large as fits inside half-inch margins. Returns false if the user cancelled.
        /// </summary>
        public static bool Print(IWin32Window owner, Bitmap image, out string printerName)
        {
            printerName = "";
            bool landscape = image.Width > image.Height;
            using (var doc = new PrintDocument())
            using (var dialog = new PrintDialog())
            {
                doc.DocumentName = "FastGrab screenshot";
                doc.PrintController = new StandardPrintController(); // no "Printing page 1" pop-up
                doc.OriginAtMargins = true;                          // (0, 0) is the corner of the margins
                doc.DefaultPageSettings.Margins = new Margins(50, 50, 50, 50);
                doc.DefaultPageSettings.Landscape = landscape;
                doc.QueryPageSettings += (s, e) =>
                {
                    // Choosing another printer in the print window can reset these.
                    e.PageSettings.Landscape = landscape;
                    e.PageSettings.Margins = new Margins(50, 50, 50, 50);
                };
                doc.PrintPage += (s, e) =>
                {
                    Graphics g = e.Graphics;
                    var inside = new RectangleF(0, 0, e.MarginBounds.Width, e.MarginBounds.Height);
                    RectangleF target = PrintLayout.Fit(image.Size, inside, g.VisibleClipBounds);
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    if (!target.IsEmpty) g.DrawImage(image, target);
                    e.HasMorePages = false;
                };

                dialog.Document = doc;
                dialog.UseEXDialog = true;
                dialog.AllowSomePages = false;
                dialog.AllowSelection = false;
                if (dialog.ShowDialog(owner) != DialogResult.OK) return false;
                doc.Print();
                printerName = doc.PrinterSettings.PrinterName ?? "";
                return true;
            }
        }

        /// <summary>Saves as JPEG when the file name ends in .jpg/.jpeg, otherwise as PNG.</summary>
        public static void Save(Bitmap bitmap, string path, int jpegQuality)
        {
            string ext = (Path.GetExtension(path) ?? "").ToLowerInvariant();
            if (ext == ".jpg" || ext == ".jpeg")
            {
                ImageCodecInfo jpeg = null;
                foreach (ImageCodecInfo codec in ImageCodecInfo.GetImageEncoders())
                    if (codec.FormatID == ImageFormat.Jpeg.Guid) jpeg = codec;
                if (jpeg == null) { bitmap.Save(path, ImageFormat.Jpeg); return; }
                using (var parameters = new EncoderParameters(1))
                {
                    parameters.Param[0] = new EncoderParameter(System.Drawing.Imaging.Encoder.Quality, (long)jpegQuality);
                    bitmap.Save(path, jpeg, parameters);
                }
            }
            else
            {
                bitmap.Save(path, ImageFormat.Png);
            }
        }
    }
}
