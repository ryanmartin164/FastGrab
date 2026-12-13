// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Threading;
using System.Windows.Forms;

namespace FastGrab
{
    internal static class Program
    {
        public const string AppName = "FastGrab";
        public const string Version = "1.6.1";
        public const string Author = "Ryan Martin";

        [STAThread]
        private static void Main()
        {
            bool created;
            using (var mutex = new Mutex(true, "FastGrab.SingleInstance.6f3c2a1e", out created))
            {
                if (!created)
                {
                    MessageBox.Show("FastGrab is already running. Look for its icon in the system tray, next to the clock.",
                                    AppName, MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return;
                }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
                Application.ThreadException += (s, e) => ReportError(e.Exception);
                AppSettings.Load();
                Application.Run(new TrayContext());
                GC.KeepAlive(mutex);
            }
        }

        /// <summary>Shows the error and appends it to %APPDATA%\FastGrab\error.log so it can be reported.</summary>
        public static void ReportError(Exception ex)
        {
            try
            {
                Directory.CreateDirectory(AppSettings.Folder);
                File.AppendAllText(Path.Combine(AppSettings.Folder, "error.log"),
                                   DateTime.Now.ToString("s") + "  " + ex + Environment.NewLine + Environment.NewLine);
            }
            catch { }
            // The overlay is always-on-top and would hide the message, so take it down first.
            try
            {
                var open = new System.Collections.Generic.List<Form>();
                foreach (Form f in Application.OpenForms) if (f is OverlayForm) open.Add(f);
                foreach (Form f in open) f.Close();
            }
            catch { }
            MessageBox.Show("FastGrab ran into a problem:\n\n" + ex.Message +
                            "\n\nDetails were saved to:\n" + Path.Combine(AppSettings.Folder, "error.log"),
                            AppName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    /// <summary>The tray icon, the global hotkey, and the lifetime of the capture overlay.</summary>
    internal sealed class TrayContext : ApplicationContext
    {
        private readonly NotifyIcon tray;
        private readonly HotkeyWindow hotkey;
        private readonly ToolStripMenuItem captureItem;
        private readonly System.Windows.Forms.Timer delayTimer;
        private OverlayForm overlay;
        private SettingsForm settingsForm;

        public TrayContext()
        {
            hotkey = new HotkeyWindow();
            hotkey.Pressed += BeginCapture;

            var menu = new ContextMenuStrip();
            captureItem = new ToolStripMenuItem("Take screenshot", null, (s, e) => BeginCaptureSoon());
            menu.Items.Add(captureItem);
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Settings…", null, (s, e) => ShowSettings()));
            menu.Items.Add(new ToolStripMenuItem("About FastGrab", null, (s, e) => ShowAbout()));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Exit", null, (s, e) => Exit()));

            tray = new NotifyIcon
            {
                Icon = LoadIcon(),
                Text = AppNameWithHotkey(),
                ContextMenuStrip = menu,
                Visible = true,
            };
            tray.MouseClick += (s, e) => { if (e.Button == MouseButtons.Left) BeginCaptureSoon(); };

            // A short delay lets the tray menu close before the screen is frozen.
            delayTimer = new System.Windows.Forms.Timer { Interval = 250 };
            delayTimer.Tick += (s, e) => { delayTimer.Stop(); BeginCapture(); };

            bool ok = ApplyHotkey();
            if (!ok)
            {
                tray.ShowBalloonTip(8000, Program.AppName,
                    "The hotkey " + HotkeyText.Describe(AppSettings.Hotkey) +
                    " is already used by another program. Right-click this icon and open Settings to choose another.",
                    ToolTipIcon.Warning);
            }
            else if (AppSettings.FirstRun)
            {
                tray.ShowBalloonTip(6000, Program.AppName,
                    "FastGrab is running. Press " + HotkeyText.Describe(AppSettings.Hotkey) + " to take a screenshot.",
                    ToolTipIcon.Info);
            }
        }

        private static Icon LoadIcon()
        {
            try { return Icon.ExtractAssociatedIcon(Application.ExecutablePath) ?? SystemIcons.Application; }
            catch { return SystemIcons.Application; }
        }

        private static string AppNameWithHotkey()
        {
            return Program.AppName + " — " + HotkeyText.Describe(AppSettings.Hotkey);
        }

        public bool ApplyHotkey()
        {
            bool ok = hotkey.Register(AppSettings.Hotkey);
            captureItem.Text = "Take screenshot    " + HotkeyText.Describe(AppSettings.Hotkey);
            tray.Text = AppNameWithHotkey();
            return ok;
        }

        private void BeginCaptureSoon()
        {
            delayTimer.Stop();
            delayTimer.Start();
        }

        private void BeginCapture()
        {
            if (overlay != null) return;
            if (settingsForm != null && settingsForm.Visible) return;
            try
            {
                Rectangle vs = SystemInformation.VirtualScreen;
                // 32bppRgb: BitBlt leaves the alpha byte at zero, so the format must ignore alpha.
                var shot = new Bitmap(vs.Width, vs.Height, PixelFormat.Format32bppRgb);
                using (Graphics g = Graphics.FromImage(shot))
                    g.CopyFromScreen(vs.Location, Point.Empty, vs.Size, CopyPixelOperation.SourceCopy);

                overlay = new OverlayForm(shot, vs);
                shot.Dispose();
                overlay.Printed += printer => tray.ShowBalloonTip(4000, Program.AppName,
                    string.IsNullOrEmpty(printer) ? "Sent to the printer." : "Sent to " + printer + ".", ToolTipIcon.Info);
                // Close() disposes the form (and its bitmaps) by itself once this handler returns.
                overlay.FormClosed += (s, e) => overlay = null;
                overlay.Show();
                overlay.Activate();
                Native.SetForegroundWindow(overlay.Handle);
            }
            catch (Exception ex)
            {
                if (overlay != null) { overlay.Dispose(); overlay = null; }
                Program.ReportError(ex);
            }
        }

        private void ShowSettings()
        {
            if (overlay != null) return;
            if (settingsForm != null && settingsForm.Visible)
            {
                settingsForm.Activate();
                return;
            }
            // Free the hotkey while Settings is open so a new combination can be typed.
            hotkey.Unregister();
            using (settingsForm = new SettingsForm())
            {
                settingsForm.ShowDialog();
            }
            settingsForm = null;
            if (!ApplyHotkey())
            {
                MessageBox.Show("The hotkey " + HotkeyText.Describe(AppSettings.Hotkey) +
                                " is already used by another program, so FastGrab could not claim it.\n\n" +
                                "Choose a different one in Settings, or close the other program.",
                                Program.AppName, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        private static void ShowAbout()
        {
            MessageBox.Show("FastGrab " + Program.Version + "\nCreated by " + Program.Author + "\n\n" +
                            "Copyright (c) 2026 " + Program.Author + "\n" +
                            "Free and open source under the MIT License.\n" +
                            "github.com/ryanmartin164/FastGrab",
                            "About FastGrab", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }

        private void Exit()
        {
            tray.Visible = false;
            hotkey.Dispose();
            ExitThread();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                tray.Dispose();
                hotkey.Dispose();
                delayTimer.Dispose();
            }
            base.Dispose(disposing);
        }
    }

    /// <summary>Hidden window that receives the global hotkey message.</summary>
    internal sealed class HotkeyWindow : NativeWindow, IDisposable
    {
        private const int WM_HOTKEY = 0x0312;
        private const int HotkeyId = 0x4649;
        private bool registered;

        public event Action Pressed;

        public HotkeyWindow()
        {
            CreateHandle(new CreateParams());
        }

        public bool Register(Keys keyData)
        {
            Unregister();
            uint vk = (uint)(keyData & Keys.KeyCode);
            if (vk == 0) return false;
            uint mods = 0x4000; // MOD_NOREPEAT
            if ((keyData & Keys.Alt) != 0) mods |= 0x0001;
            if ((keyData & Keys.Control) != 0) mods |= 0x0002;
            if ((keyData & Keys.Shift) != 0) mods |= 0x0004;
            registered = Native.RegisterHotKey(Handle, HotkeyId, mods, vk);
            return registered;
        }

        public void Unregister()
        {
            if (registered) Native.UnregisterHotKey(Handle, HotkeyId);
            registered = false;
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY && m.WParam.ToInt32() == HotkeyId)
            {
                Action handler = Pressed;
                if (handler != null) handler();
            }
            base.WndProc(ref m);
        }

        public void Dispose()
        {
            Unregister();
            if (Handle != IntPtr.Zero) DestroyHandle();
        }
    }

    internal static class HotkeyText
    {
        public static string Describe(Keys keyData)
        {
            string s = "";
            if ((keyData & Keys.Control) != 0) s += "Ctrl+";
            if ((keyData & Keys.Shift) != 0) s += "Shift+";
            if ((keyData & Keys.Alt) != 0) s += "Alt+";
            Keys code = keyData & Keys.KeyCode;
            if (code == Keys.PrintScreen) return s + "PrtSc";
            if (code >= Keys.D0 && code <= Keys.D9) return s + (char)('0' + (code - Keys.D0));
            if (code >= Keys.NumPad0 && code <= Keys.NumPad9) return s + "Num " + (char)('0' + (code - Keys.NumPad0));
            return s + code;
        }

        public static bool IsModifierOnly(Keys code)
        {
            return code == Keys.ControlKey || code == Keys.ShiftKey || code == Keys.Menu ||
                   code == Keys.LWin || code == Keys.RWin || code == Keys.None ||
                   code == Keys.LControlKey || code == Keys.RControlKey || code == Keys.LShiftKey ||
                   code == Keys.RShiftKey || code == Keys.LMenu || code == Keys.RMenu;
        }
    }
}
