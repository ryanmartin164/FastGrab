// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Drawing;
using System.Windows.Forms;

namespace FastGrab
{
    /// <summary>Text box that records a hotkey: click it, then press the new combination.</summary>
    internal sealed class HotkeyBox : TextBox
    {
        private Keys value;

        /// <summary>Raised with an explanation when a key press is not accepted, or null when one is.</summary>
        public event Action<string> Feedback;

        public HotkeyBox()
        {
            ReadOnly = true;
            ShortcutsEnabled = false;
            TextAlign = HorizontalAlignment.Center;
            BackColor = SystemColors.Window;
            Cursor = Cursors.Hand;
        }

        public Keys Value
        {
            get { return value; }
            set { this.value = value; Text = HotkeyText.Describe(value); }
        }

        protected override bool IsInputKey(Keys keyData) { return true; }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            // Leave plain Tab, Enter, Esc and Space alone so the dialog can still be driven by keyboard.
            Keys code = keyData & Keys.KeyCode;
            bool bare = (keyData & (Keys.Control | Keys.Alt | Keys.Shift)) == 0;
            if (bare && (code == Keys.Tab || code == Keys.Enter || code == Keys.Escape || code == Keys.Space))
                return base.ProcessCmdKey(ref msg, keyData);
            Accept(keyData);
            return true;
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            Accept(e.KeyData);
            e.Handled = true;
            e.SuppressKeyPress = true;
        }

        // Windows only reports Print Screen when the key is released.
        protected override void OnKeyUp(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.PrintScreen) Accept(e.KeyData);
            e.Handled = true;
        }

        private void Accept(Keys keyData)
        {
            Keys code = keyData & Keys.KeyCode;
            if (HotkeyText.IsModifierOnly(code)) return;
            // A global hotkey must not swallow ordinary typing: letters, digits and the like need Ctrl or Alt.
            bool standalone = code == Keys.PrintScreen || code == Keys.Pause || code == Keys.Scroll ||
                              code == Keys.Insert || code == Keys.Home || code == Keys.End ||
                              code == Keys.PageUp || code == Keys.PageDown ||
                              (code >= Keys.F1 && code <= Keys.F24);
            bool hasCtrlOrAlt = (keyData & (Keys.Control | Keys.Alt)) != 0;
            Keys combo = code | (keyData & (Keys.Control | Keys.Shift | Keys.Alt));
            Action<string> feedback = Feedback;
            if (!standalone && !hasCtrlOrAlt)
            {
                // Don't just beep: say what is missing and keep listening.
                if (feedback != null)
                    feedback("\"" + HotkeyText.Describe(combo) + "\" needs Ctrl or Alt with it, for example Ctrl+Shift+S.\n" +
                             "PrtSc and the F-keys work on their own.");
                return;
            }
            Value = combo;
            if (feedback != null) feedback(null);
        }
    }

    internal sealed class SettingsForm : Form
    {
        private readonly HotkeyBox hotkeyBox = new HotkeyBox();
        private readonly ComboBox formatBox = new ComboBox();
        private readonly TrackBar qualityBar = new TrackBar();
        private readonly Label qualityValue = new Label();
        private readonly Label qualityLabel = new Label();
        private readonly Label pngNote = new Label();
        private Label hotkeyNote;
        private const string HotkeyHelp = "Click the box, then press the new keys. Use PrtSc, an F-key,\nor a combination with Ctrl or Alt.";
        private readonly CheckBox rememberBox = new CheckBox();
        private readonly CheckBox startupBox = new CheckBox();

        public SettingsForm()
        {
            SuspendLayout();
            Text = "FastGrab Settings";
            Font = SystemFonts.MessageBoxFont;
            AutoScaleDimensions = new SizeF(96F, 96F);
            AutoScaleMode = AutoScaleMode.Dpi;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = true;
            StartPosition = FormStartPosition.CenterScreen;
            AutoSize = true;
            AutoSizeMode = AutoSizeMode.GrowAndShrink;
            Padding = new Padding(16);
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var table = new TableLayoutPanel
            {
                ColumnCount = 2,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                Dock = DockStyle.Fill,
            };
            table.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            table.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            // Hotkey
            hotkeyBox.Width = 170;
            var reset = new Button { Text = "Reset to PrtSc", AutoSize = true, Margin = new Padding(8, 2, 0, 2) };
            hotkeyNote = Note(HotkeyHelp);
            reset.Click += (s, e) => { hotkeyBox.Value = Keys.PrintScreen; ShowHotkeyFeedback(null); };
            hotkeyBox.Feedback += ShowHotkeyFeedback;
            AddRow(table, "Screenshot hotkey:", Row(hotkeyBox, reset));
            AddRow(table, "", hotkeyNote);

            // Format and quality
            formatBox.DropDownStyle = ComboBoxStyle.DropDownList;
            formatBox.Items.AddRange(new object[] { "PNG", "JPEG" });
            formatBox.Width = 110;
            formatBox.SelectedIndexChanged += (s, e) => SyncQualityEnabled();
            AddRow(table, "Save format:", formatBox);

            qualityBar.Minimum = 1;
            qualityBar.Maximum = 100;
            qualityBar.TickStyle = TickStyle.None;
            qualityBar.AutoSize = false;
            qualityBar.Size = new Size(200, 28);
            qualityBar.ValueChanged += (s, e) => qualityValue.Text = qualityBar.Value.ToString();
            qualityValue.AutoSize = true;
            qualityValue.Margin = new Padding(6, 6, 0, 0);
            qualityLabel.Text = "Quality:";
            pngNote.Text = "PNG is lossless — always full quality.";
            pngNote.AutoSize = true;
            pngNote.ForeColor = SystemColors.GrayText;
            pngNote.Margin = new Padding(3, 7, 3, 7);
            AddRow(table, qualityLabel, Row(qualityBar, qualityValue, pngNote));

            rememberBox.Text = "Always open at the last used area";
            rememberBox.AutoSize = true;
            AddRow(table, "Selection area:", rememberBox);

            startupBox.Text = "Start FastGrab when I sign in to Windows";
            startupBox.AutoSize = true;
            AddRow(table, "Startup:", startupBox);

            AddRow(table, "About:", Note("FastGrab " + Program.Version + " — created by " + Program.Author + ".\n" +
                                         "Free and open source (MIT License)."));

            var ok = new Button { Text = "OK", AutoSize = true, MinimumSize = new Size(84, 0), DialogResult = DialogResult.OK };
            var cancel = new Button { Text = "Cancel", AutoSize = true, MinimumSize = new Size(84, 0), DialogResult = DialogResult.Cancel };
            ok.Click += (s, e) => Apply();
            var buttons = new FlowLayoutPanel
            {
                FlowDirection = FlowDirection.RightToLeft,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                Dock = DockStyle.Fill,
                Margin = new Padding(0, 14, 0, 0),
            };
            buttons.Controls.Add(cancel);
            buttons.Controls.Add(ok);
            table.Controls.Add(buttons, 0, table.RowCount);
            table.SetColumnSpan(buttons, 2);
            table.RowCount++;

            Controls.Add(table);
            AcceptButton = null; // Enter must reach the hotkey box, not close the dialog
            CancelButton = null; // same for Esc
            ResumeLayout(false);
            PerformLayout();

            // Current values
            hotkeyBox.Value = AppSettings.Hotkey;
            formatBox.SelectedIndex = AppSettings.SaveAsJpeg ? 1 : 0;
            qualityBar.Value = AppSettings.JpegQuality;
            qualityValue.Text = AppSettings.JpegQuality.ToString();
            rememberBox.Checked = AppSettings.RememberArea;
            startupBox.Checked = AppSettings.StartWithWindows;
            SyncQualityEnabled();
            ActiveControl = ok;
        }

        private static FlowLayoutPanel Row(params Control[] controls)
        {
            var row = new FlowLayoutPanel
            {
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                WrapContents = false,
                Margin = new Padding(0),
            };
            row.Controls.AddRange(controls);
            return row;
        }

        private static Label Note(string text)
        {
            return new Label { Text = text, AutoSize = true, ForeColor = SystemColors.GrayText, Margin = new Padding(3, 0, 3, 6) };
        }

        private static void AddRow(TableLayoutPanel table, string label, Control control)
        {
            AddRow(table, new Label { Text = label }, control);
        }

        private static void AddRow(TableLayoutPanel table, Label label, Control control)
        {
            label.AutoSize = true;
            label.Anchor = AnchorStyles.Right;
            label.Margin = new Padding(3, 7, 8, 7);
            control.Anchor = AnchorStyles.Left;
            int row = table.RowCount;
            table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            table.Controls.Add(label, 0, row);
            table.Controls.Add(control, 1, row);
            table.RowCount++;
        }

        private void SyncQualityEnabled()
        {
            // Quality only means something for JPEG; PNG keeps every pixel exactly.
            bool jpeg = formatBox.SelectedIndex == 1;
            qualityBar.Visible = jpeg;
            qualityValue.Visible = jpeg;
            pngNote.Visible = !jpeg;
        }

        private void ShowHotkeyFeedback(string problem)
        {
            hotkeyNote.Text = problem ?? HotkeyHelp;
            hotkeyNote.ForeColor = problem == null ? SystemColors.GrayText : Color.FromArgb(196, 78, 0);
        }

        private void Apply()
        {
            AppSettings.Hotkey = hotkeyBox.Value;
            AppSettings.SaveAsJpeg = formatBox.SelectedIndex == 1;
            AppSettings.JpegQuality = qualityBar.Value;
            AppSettings.RememberArea = rememberBox.Checked;
            AppSettings.Save();
            try
            {
                if (AppSettings.StartWithWindows != startupBox.Checked) AppSettings.StartWithWindows = startupBox.Checked;
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "Couldn't change the startup setting:\n" + ex.Message, Program.AppName,
                                MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }
    }
}
