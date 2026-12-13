// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace FastGrab
{
    /// <summary>
    /// Covers every monitor with the frozen screenshot: dims it, manages the selection frame,
    /// the drawing tools, and the toolbars around the selection.
    /// </summary>
    internal sealed class OverlayForm : Form
    {
        private enum Grip { TopLeft, Top, TopRight, Right, BottomRight, Bottom, BottomLeft, Left }
        private enum DragKind { None, Creating, Moving, Resizing, Drawing, MovingElement, ResizingElement, MovingBar }

        private sealed class BarButton
        {
            public string Id, Tip;
            public Rectangle Bounds;
            public bool IsSeparator;
        }

        /// <summary>A grab point on a selected drawing.</summary>
        private struct ElementHandle
        {
            public bool IsEndpoint;
            public int Endpoint;
            public Grip Box;
            public PointF At;
        }

        private static readonly Grip[] AllHandles =
        {
            Grip.TopLeft, Grip.Top, Grip.TopRight, Grip.Right,
            Grip.BottomRight, Grip.Bottom, Grip.BottomLeft, Grip.Left,
        };

        private static readonly KeyValuePair<string, Color>[] Palette =
        {
            new KeyValuePair<string, Color>("Red", Color.FromArgb(255, 45, 33)),
            new KeyValuePair<string, Color>("Orange", Color.FromArgb(255, 149, 0)),
            new KeyValuePair<string, Color>("Yellow", Color.FromArgb(255, 214, 10)),
            new KeyValuePair<string, Color>("Green", Color.FromArgb(48, 185, 77)),
            new KeyValuePair<string, Color>("Blue", Color.FromArgb(10, 122, 255)),
            new KeyValuePair<string, Color>("Purple", Color.FromArgb(175, 82, 222)),
            new KeyValuePair<string, Color>("Black", Color.FromArgb(0, 0, 0)),
            new KeyValuePair<string, Color>("White", Color.FromArgb(255, 255, 255)),
        };

        private static readonly Graphics MeasureGraphics = Graphics.FromImage(new Bitmap(1, 1));
        private static readonly Color Accent = Color.FromArgb(0, 120, 215);
        private static readonly Color BarColor = Color.FromArgb(246, 246, 248);

        public event Action<string> Printed;

        private readonly Bitmap bright, dim;
        private readonly Rectangle screenBounds; // the whole virtual screen, in screen coordinates
        private readonly Rectangle canvas;       // the same area in this form's coordinates

        private Rectangle sel;
        private bool hasSel;
        private SizePreset preset;

        private List<Annotation> items = new List<Annotation>();
        private readonly List<List<Annotation>> undoStack = new List<List<Annotation>>();
        private List<Annotation> pendingSnapshot;
        private string coalesceKey;
        private DateTime coalesceTime;
        private Annotation inProgress;
        private Tool? tool;
        private float strokeWidth;
        private Color color;
        private LineStyle lineStyle;
        private Effect effect;
        private int selectedIndex = -1;

        private float S = 1f;       // display scaling of the monitor the selection is on
        private Rectangle area;     // that monitor's bounds, in form coordinates

        private DragKind drag;
        private Point anchor, moveOffset;
        private Grip dragHandle;
        private Rectangle dragStart, previousSel;
        private bool hadPrevious;
        private PointF lastElementPoint, grab;
        private ElementHandle elementHandle;
        private Annotation elementOriginal;
        private Rectangle lastDirty;

        private Annotation editing;
        private int reeditIndex = -1;
        private float editMaxWidth;

        private Point mouse;
        private bool mouseKnown;
        private string hoverId;

        private readonly List<BarButton> sideButtons = new List<BarButton>();
        private readonly List<BarButton> bottomButtons = new List<BarButton>();
        private Rectangle sideRect, bottomRect, pillRect;
        // The tools bar is bar 0 (sideButtons, sideRect); the actions bar is bar 1 (bottomButtons, bottomRect).
        private readonly BarPlacement[] placements = { AppSettings.ToolsBar.Clone(), AppSettings.ActionsBar.Clone() };
        private int barDragIndex = -1;
        private Point barDragDown;
        private bool barDragMoved;
        private string pillText = "";
        private ContextMenuStrip openMenu;

        // ---- Setup -----------------------------------------------------------------------

        public OverlayForm(Bitmap shot, Rectangle virtualScreen)
        {
            screenBounds = virtualScreen;
            canvas = new Rectangle(0, 0, virtualScreen.Width, virtualScreen.Height);

            Text = "FastGrab";
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            Bounds = virtualScreen;
            TopMost = true;
            KeyPreview = true;
            BackColor = Color.Black;
            Cursor = Cursors.Cross;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                     ControlStyles.OptimizedDoubleBuffer | ControlStyles.Opaque, true);

            bright = new Bitmap(canvas.Width, canvas.Height, PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(bright))
            {
                g.CompositingMode = CompositingMode.SourceCopy;
                g.DrawImage(shot, canvas, canvas, GraphicsUnit.Pixel);
            }
            dim = new Bitmap(canvas.Width, canvas.Height, PixelFormat.Format32bppPArgb);
            using (Graphics g = Graphics.FromImage(dim))
            {
                g.CompositingMode = CompositingMode.SourceCopy;
                g.DrawImage(bright, canvas, canvas, GraphicsUnit.Pixel);
                g.CompositingMode = CompositingMode.SourceOver;
                using (var shade = new SolidBrush(Color.FromArgb(115, 0, 0, 0))) g.FillRectangle(shade, canvas);
            }

            strokeWidth = AppSettings.StrokeWidth;
            color = AppSettings.DrawColor;
            lineStyle = AppSettings.DrawStyle;
            effect = AppSettings.DrawEffect;

            foreach (string id in new[] { "grip0", "pointer", "-", "pen", "line", "arrow", "ellipse", "rectangle", "marker", "text", "step", "spotlight", "blur", "color", "style", "effect", "-", "undo" })
                sideButtons.Add(MakeButton(id));
            foreach (string id in new[] { "grip1", "print", "copy", "save", "-", "close" })
                bottomButtons.Add(MakeButton(id));

            // Reopen at the last used area if the setting is on.
            if (AppSettings.RememberArea && AppSettings.LastArea.Width > 0)
            {
                Rectangle r = AppSettings.LastArea;
                r.Offset(-screenBounds.X, -screenBounds.Y);
                r.Intersect(canvas);
                if (r.Width >= 8 && r.Height >= 8)
                {
                    sel = r;
                    hasSel = true;
                    preset = SizePreset.WithId(AppSettings.LastPreset);
                }
            }
            LayoutChrome();
        }

        protected override CreateParams CreateParams
        {
            get
            {
                CreateParams cp = base.CreateParams;
                cp.ExStyle |= 0x00000080; // WS_EX_TOOLWINDOW: keep it out of Alt+Tab
                return cp;
            }
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            if (Bounds != screenBounds) Bounds = screenBounds;
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            AppSettings.StrokeWidth = strokeWidth;
            AppSettings.DrawColor = color;
            AppSettings.DrawStyle = lineStyle;
            AppSettings.DrawEffect = effect;
            AppSettings.Save();
            base.OnFormClosed(e);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                bright.Dispose();
                dim.Dispose();
                if (blurred != null) blurred.Dispose();
                if (openMenu != null) openMenu.Dispose();
            }
            base.Dispose(disposing);
        }

        private static BarButton MakeButton(string id)
        {
            var b = new BarButton { Id = id, IsSeparator = id == "-" };
            switch (id)
            {
                case "grip0":
                case "grip1": b.Tip = "Drag to move this bar. Drop it on a side of the frame to dock it there. Click for more."; break;
                case "pointer": b.Tip = "Select — click a drawing to move, resize or recolour it"; break;
                case "pen": b.Tip = "Pen"; break;
                case "line": b.Tip = "Line"; break;
                case "arrow": b.Tip = "Arrow"; break;
                case "ellipse": b.Tip = "Ellipse"; break;
                case "rectangle": b.Tip = "Rectangle"; break;
                case "marker": b.Tip = "Marker"; break;
                case "text": b.Tip = "Text"; break;
                case "step": b.Tip = "Step number — click to drop 1, 2, 3 in order"; break;
                case "spotlight": b.Tip = "Spotlight — drag a box to dim everything outside it"; break;
                case "blur": b.Tip = "Redact — drag a box to blur what is under it"; break;
                case "color": b.Tip = "Colour"; break;
                case "style": b.Tip = "Line style"; break;
                case "effect": b.Tip = "Effects: shadow and outline"; break;
                case "undo": b.Tip = "Undo (Ctrl+Z)"; break;
                case "print": b.Tip = "Print (Ctrl+P)"; break;
                case "copy": b.Tip = "Copy (Ctrl+C or Enter)"; break;
                case "save": b.Tip = "Save (Ctrl+S)"; break;
                case "close": b.Tip = "Close (Esc)"; break;
            }
            return b;
        }

        private static Tool? ToolFor(string id)
        {
            switch (id)
            {
                case "pen": return Tool.Pen;
                case "line": return Tool.Line;
                case "arrow": return Tool.Arrow;
                case "ellipse": return Tool.Ellipse;
                case "rectangle": return Tool.Rectangle;
                case "marker": return Tool.Marker;
                case "text": return Tool.Text;
                case "step": return Tool.Step;
                case "spotlight": return Tool.Spotlight;
                case "blur": return Tool.Blur;
                default: return null;
            }
        }

        // ---- Sizes that follow display scaling -------------------------------------------

        private int Px(float logical) { return (int)Math.Round(logical * S); }
        private float FontPixels(float width) { return (10f + width * 2f) * S; }
        private float MinStroke { get { return 1f * S; } }
        private float MaxStroke { get { return 30f * S; } }
        private float MinFont { get { return 8f * S; } }
        private float MaxFont { get { return 240f * S; } }
        private float HitSlop { get { return 6f * S; } }

        private float CursorDiameter()
        {
            if (tool == Tool.Marker) return Annotation.MarkerWidth(strokeWidth * S);
            if (tool == Tool.Text) return FontPixels(strokeWidth);
            if (tool == Tool.Step) return Steps.Diameter(strokeWidth * S, S);
            return strokeWidth * S;
        }

        // ---- Undo ------------------------------------------------------------------------

        private void PushUndo()
        {
            undoStack.Add(Annotation.CloneAll(items));
            if (undoStack.Count > 200) undoStack.RemoveAt(0);
            coalesceKey = null;
        }

        /// <summary>One undo step for a burst of small edits of the same kind (scrolling, nudging).</summary>
        private void PushUndoCoalesced(string key)
        {
            DateTime now = DateTime.UtcNow;
            if (coalesceKey == key && (now - coalesceTime).TotalSeconds < 0.8)
            {
                coalesceTime = now;
                return;
            }
            PushUndo();
            coalesceKey = key;
            coalesceTime = now;
        }

        private void PushPendingSnapshot()
        {
            if (pendingSnapshot == null) return;
            undoStack.Add(pendingSnapshot);
            pendingSnapshot = null;
            coalesceKey = null;
        }

        private void Undo()
        {
            if (editing != null)
            {
                DiscardText();
            }
            else if (undoStack.Count > 0)
            {
                items = undoStack[undoStack.Count - 1];
                undoStack.RemoveAt(undoStack.Count - 1);
                selectedIndex = -1;
                coalesceKey = null;
            }
            Invalidate();
        }

        private void ResetDrawings()
        {
            items.Clear();
            undoStack.Clear();
            selectedIndex = -1;
            pendingSnapshot = null;
        }

        private bool HasSelectedElement { get { return selectedIndex >= 0 && selectedIndex < items.Count; } }

        // ---- Painting --------------------------------------------------------------------

        protected override void OnPaintBackground(PaintEventArgs e) { }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            Rectangle clip = Rectangle.Intersect(e.ClipRectangle, canvas);
            if (clip.IsEmpty) return;

            g.CompositingMode = CompositingMode.SourceCopy;
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            g.DrawImage(dim, clip, clip, GraphicsUnit.Pixel);
            if (hasSel)
            {
                Rectangle lit = Rectangle.Intersect(sel, clip);
                if (!lit.IsEmpty) g.DrawImage(bright, lit, lit, GraphicsUnit.Pixel);
            }
            g.CompositingMode = CompositingMode.SourceOver;
            if (!hasSel) return;

            g.SmoothingMode = SmoothingMode.AntiAlias;
            GraphicsState state = g.Save();
            g.SetClip(sel, CombineMode.Intersect);
            // Redact boxes go under every other drawing, so an arrow pointing at a blurred spot stays sharp.
            DrawBlurs(g, items, clip);
            if (inProgress != null && inProgress.Tool == Tool.Blur) DrawBlurs(g, new List<Annotation> { inProgress }, clip);
            // Spotlights darken the picture round them, under the drawings, so the drawings keep their colour.
            var lights = new List<Annotation>(items);
            lights.Add(inProgress);
            Spotlight.Draw(g, lights, sel);
            // Skip drawings that lie wholly outside the part being repainted.
            foreach (Annotation a in items)
                if (DirtyRect(a).IntersectsWith(clip)) a.Draw(g);
            if (inProgress != null) inProgress.Draw(g);
            if (editing != null) editing.Draw(g, editing.Text + "|");
            g.Restore(state);

            DrawFrame(g);
            if (HasSelectedElement) DrawElementSelection(g, items[selectedIndex]);
            if (inProgress != null && IsScreenEffect(inProgress.Tool) && inProgress.Points.Count == 2) DrawRedactGuide(g, inProgress.Box);
            DrawChrome(g);
            DrawSizeCursor(g);
            DrawTooltip(g);
        }

        // ---- Redact ----------------------------------------------------------------------

        private Bitmap blurred;

        /// <summary>The whole screenshot blurred once, the first time a redact box needs it.</summary>
        private Bitmap Blurred
        {
            get
            {
                if (blurred != null) return blurred;
                blurred = (Bitmap)bright.Clone(canvas, PixelFormat.Format32bppArgb);
                BitmapData data = blurred.LockBits(canvas, ImageLockMode.ReadWrite, PixelFormat.Format32bppArgb);
                try
                {
                    var px = new byte[data.Stride * data.Height];
                    Marshal.Copy(data.Scan0, px, 0, px.Length);
                    Blur.BlurPixels(px, data.Width, data.Height, data.Stride, Blur.Sigma * S);
                    Marshal.Copy(px, 0, data.Scan0, px.Length);
                }
                finally { blurred.UnlockBits(data); }
                return blurred;
            }
        }

        /// <summary>Paints the redact boxes in `list`. They blur the screenshot itself, not the drawings.</summary>
        private void DrawBlurs(Graphics g, List<Annotation> list, Rectangle clip)
        {
            foreach (Annotation a in list)
                if (a.Tool == Tool.Blur && !a.IsEmpty && Rectangle.Ceiling(a.Box).IntersectsWith(clip)) a.DrawBlur(g, Blurred);
        }

        /// <summary>While a redact box is being dragged: a dashed edge, so it shows even over a blank
        /// area, and its size in pixels above it.</summary>
        private void DrawRedactGuide(Graphics g, RectangleF r)
        {
            using (var white = new Pen(Color.FromArgb(230, 255, 255, 255), 1f)) g.DrawRectangle(white, r.X, r.Y, r.Width, r.Height);
            using (var dash = new Pen(Accent, 1f) { DashPattern = new[] { 4f, 3f } }) g.DrawRectangle(dash, r.X, r.Y, r.Width, r.Height);
            string label = (int)Math.Round(r.Width) + " × " + (int)Math.Round(r.Height);
            using (var font = new Font("Segoe UI", 8.5f * S, FontStyle.Bold, GraphicsUnit.Point))
            {
                SizeF size = g.MeasureString(label, font);
                float y = r.Top - size.Height - 4f * S >= 0 ? r.Top - size.Height - 4f * S : r.Bottom + 4f * S;
                using (var back = new SolidBrush(Color.FromArgb(180, 0, 0, 0))) g.FillRectangle(back, r.Left, y, size.Width, size.Height);
                g.DrawString(label, font, Brushes.White, r.Left, y);
            }
        }

        private static bool IsScreenEffect(Tool t) { return t == Tool.Blur || t == Tool.Spotlight; }

        /// <summary>Thickness of the frame's line, and the radius of its round handles.</summary>
        private int FrameLine { get { return Math.Max(2, Px(2f)); } }
        private float HandleRadius { get { return Math.Max(4f, 5f * S); } }

        private void DrawFrame(Graphics g)
        {
            // A solid line in the accent colour, just outside the area that gets captured, with a
            // faint dark edge so it also shows on a background of the same colour.
            g.SmoothingMode = SmoothingMode.None;
            int line = FrameLine;
            using (var dark = new Pen(Color.FromArgb(90, 0, 0, 0), 1f))
                g.DrawRectangle(dark, sel.X - line - 1, sel.Y - line - 1, sel.Width + 2 * line + 1, sel.Height + 2 * line + 1);
            using (var solid = new SolidBrush(Accent))
            {
                g.FillRectangle(solid, sel.X - line, sel.Y - line, sel.Width + 2 * line, line);
                g.FillRectangle(solid, sel.X - line, sel.Bottom, sel.Width + 2 * line, line);
                g.FillRectangle(solid, sel.X - line, sel.Y, line, sel.Height);
                g.FillRectangle(solid, sel.Right, sel.Y, line, sel.Height);
            }

            // While a bar is being dragged onto a side of the frame, light that side up.
            if (drag == DragKind.MovingBar && barDragMoved && barDragIndex >= 0 && !placements[barDragIndex].Floating)
            {
                using (var glow = new Pen(Accent, Math.Max(3f, 4f * S)))
                    switch (placements[barDragIndex].Edge)
                    {
                        case DockEdge.Right: g.DrawLine(glow, sel.Right, sel.Top, sel.Right, sel.Bottom); break;
                        case DockEdge.Left: g.DrawLine(glow, sel.Left, sel.Top, sel.Left, sel.Bottom); break;
                        case DockEdge.Top: g.DrawLine(glow, sel.Left, sel.Top, sel.Right, sel.Top); break;
                        default: g.DrawLine(glow, sel.Left, sel.Bottom, sel.Right, sel.Bottom); break;
                    }
            }

            if (sel.Width > Px(24) && sel.Height > Px(24))
            {
                // Round handles: accent colour with a white rim.
                g.SmoothingMode = SmoothingMode.AntiAlias;
                float rad = HandleRadius;
                using (var fill = new SolidBrush(Accent))
                using (var rim = new Pen(Color.White, Math.Max(1.5f, 1.5f * S)))
                    foreach (Grip h in AllHandles)
                    {
                        PointF c = HandleCentre(h);
                        g.FillEllipse(fill, c.X - rad, c.Y - rad, rad * 2, rad * 2);
                        g.DrawEllipse(rim, c.X - rad, c.Y - rad, rad * 2, rad * 2);
                    }
            }
            g.SmoothingMode = SmoothingMode.AntiAlias;
        }

        /// <summary>Outline and round grab handles around the selected drawing.</summary>
        private void DrawElementSelection(Graphics g, Annotation a)
        {
            if (a.Tool != Tool.Line && a.Tool != Tool.Arrow)
            {
                RectangleF r = DisplayBox(a);
                using (var white = new Pen(Color.FromArgb(230, 255, 255, 255), 1f)) g.DrawRectangle(white, r.X, r.Y, r.Width, r.Height);
                using (var dash = new Pen(Accent, 1f) { DashPattern = new[] { 4f, 3f } }) g.DrawRectangle(dash, r.X, r.Y, r.Width, r.Height);
            }
            float rad = 4.5f * S;
            using (var ring = new Pen(Accent, 2f * S))
                foreach (ElementHandle h in ElementHandles(a))
                {
                    g.FillEllipse(Brushes.White, h.At.X - rad, h.At.Y - rad, rad * 2, rad * 2);
                    g.DrawEllipse(ring, h.At.X - rad, h.At.Y - rad, rad * 2, rad * 2);
                }
        }

        private void DrawChrome(Graphics g)
        {
            if (!hasSel) return;
            if (drag != DragKind.Creating)
            {
                DrawBar(g, sideRect, sideButtons);
                DrawBar(g, bottomRect, bottomButtons);
            }
            // Size pill.
            using (GraphicsPath path = Glyphs.RoundedRect(pillRect, 5f * S))
            using (var back = new SolidBrush(Color.FromArgb(195, 0, 0, 0)))
            using (Font font = PillFont())
            {
                g.FillPath(back, path);
                TextRenderingHint saved = g.TextRenderingHint;
                g.TextRenderingHint = TextRenderingHint.AntiAlias;
                SizeF size = g.MeasureString(pillText, font);
                g.DrawString(pillText, font, Brushes.White, pillRect.X + (pillRect.Width - size.Width) / 2f,
                             pillRect.Y + (pillRect.Height - size.Height) / 2f);
                g.TextRenderingHint = saved;
            }
        }

        private Font PillFont() { return new Font("Segoe UI", 12f * S, FontStyle.Regular, GraphicsUnit.Pixel); }

        private void DrawBar(Graphics g, Rectangle bar, List<BarButton> buttons)
        {
            using (GraphicsPath path = Glyphs.RoundedRect(bar, 8f * S))
            using (var back = new SolidBrush(BarColor))
            using (var edge = new Pen(Color.FromArgb(170, 170, 176), 1f))
            {
                g.FillPath(back, path);
                g.DrawPath(edge, path);
            }
            foreach (BarButton b in buttons)
            {
                if (b.IsSeparator)
                {
                    using (var line = new SolidBrush(Color.FromArgb(205, 205, 210))) g.FillRectangle(line, b.Bounds);
                    continue;
                }
                if (IsGrip(b))
                {
                    // Two rows of three dots, lying along the strip.
                    bool upright = b.Bounds.Width > b.Bounds.Height;
                    float dot = Math.Max(2f, 2.4f * S), step = 4.5f * S;
                    float cx = b.Bounds.X + b.Bounds.Width / 2f, cy = b.Bounds.Y + b.Bounds.Height / 2f;
                    using (var dots = new SolidBrush(Color.FromArgb(hoverId == b.Id ? 190 : 120, 45, 45, 50)))
                        for (int along = -1; along <= 1; along++)
                            for (int across = 0; across <= 1; across++)
                            {
                                float u = along * step, v = (across - 0.5f) * step;
                                float x = upright ? cx + u : cx + v, y = upright ? cy + v : cy + u;
                                g.FillEllipse(dots, x - dot / 2f, y - dot / 2f, dot, dot);
                            }
                    continue;
                }
                bool on = IsOn(b.Id);
                bool hot = hoverId == b.Id;
                if (on || hot)
                {
                    using (GraphicsPath path = Glyphs.RoundedRect(Rectangle.Inflate(b.Bounds, -1, -1), 5f * S))
                    using (var fill = new SolidBrush(on ? Accent : Color.FromArgb(34, 0, 0, 0)))
                        g.FillPath(fill, path);
                }
                var box = RectangleF.Inflate(b.Bounds, -4f * S, -4f * S);
                Glyphs.Draw(g, b.Id, box, on ? Color.White : Color.FromArgb(45, 45, 50), color);
            }
        }

        private bool IsOn(string id)
        {
            if (id == "pointer") return tool == null;
            Tool? t = ToolFor(id);
            return t != null && tool == t;
        }

        /// <summary>The circle that follows the cursor and shows the current line/text size.</summary>
        private void DrawSizeCursor(Graphics g)
        {
            if (tool == null || IsScreenEffect(tool.Value) || !mouseKnown || editing != null || !sel.Contains(mouse) || IsOverChrome(mouse)) return;
            if (drag != DragKind.None && drag != DragKind.Drawing) return;
            float d = Math.Max(4f, CursorDiameter());
            var r = new RectangleF(mouse.X - d / 2f, mouse.Y - d / 2f, d, d);
            using (var halo = new Pen(Color.FromArgb(180, 255, 255, 255), 3f)) g.DrawEllipse(halo, r);
            using (var ring = new Pen(color, 1.5f)) g.DrawEllipse(ring, r);
        }

        private void DrawTooltip(Graphics g)
        {
            if (hoverId == null || drag != DragKind.None) return;
            BarButton b = FindButton(hoverId);
            if (b == null || string.IsNullOrEmpty(b.Tip)) return;
            int barIndex = sideButtons.Contains(b) ? 0 : 1;
            Rectangle barRect = barIndex == 0 ? sideRect : bottomRect;
            bool side = placements[barIndex].Vertical;
            using (Font font = PillFont())
            {
                SizeF size = g.MeasureString(b.Tip, font);
                int w = (int)Math.Ceiling(size.Width) + Px(12), h = (int)Math.Ceiling(size.Height) + Px(6), gap = Px(6);
                int x, y;
                if (side)
                {
                    x = barRect.Right + gap;
                    if (x + w > area.Right) x = barRect.Left - gap - w;
                    y = b.Bounds.Y + (b.Bounds.Height - h) / 2;
                }
                else
                {
                    y = barRect.Bottom + gap;
                    if (y + h > area.Bottom) y = barRect.Top - gap - h;
                    x = b.Bounds.X + (b.Bounds.Width - w) / 2;
                }
                x = Math.Min(Math.Max(x, area.Left + 2), Math.Max(area.Left + 2, area.Right - w - 2));
                y = Math.Min(Math.Max(y, area.Top + 2), Math.Max(area.Top + 2, area.Bottom - h - 2));
                var rect = new Rectangle(x, y, w, h);
                using (GraphicsPath path = Glyphs.RoundedRect(rect, 4f * S))
                using (var back = new SolidBrush(Color.FromArgb(235, 30, 30, 32)))
                {
                    g.FillPath(back, path);
                    TextRenderingHint saved = g.TextRenderingHint;
                    g.TextRenderingHint = TextRenderingHint.AntiAlias;
                    g.DrawString(b.Tip, font, Brushes.White, x + (w - size.Width) / 2f, y + (h - size.Height) / 2f);
                    g.TextRenderingHint = saved;
                }
            }
        }

        // ---- Geometry helpers ------------------------------------------------------------

        private Point Clamp(Point p)
        {
            return new Point(Math.Min(Math.Max(p.X, canvas.Left), canvas.Right), Math.Min(Math.Max(p.Y, canvas.Top), canvas.Bottom));
        }

        private static Rectangle RoundRect(RectangleF r)
        {
            return new Rectangle((int)Math.Round(r.X), (int)Math.Round(r.Y), (int)Math.Round(r.Width), (int)Math.Round(r.Height));
        }

        private static RectangleF FromPoints(PointF a, PointF b)
        {
            return RectangleF.FromLTRB(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Max(a.X, b.X), Math.Max(a.Y, b.Y));
        }

        private static PointF HandlePoint(Grip h, RectangleF r)
        {
            float midX = r.X + r.Width / 2f, midY = r.Y + r.Height / 2f;
            switch (h)
            {
                case Grip.TopLeft: return new PointF(r.Left, r.Top);
                case Grip.Top: return new PointF(midX, r.Top);
                case Grip.TopRight: return new PointF(r.Right, r.Top);
                case Grip.Right: return new PointF(r.Right, midY);
                case Grip.BottomRight: return new PointF(r.Right, r.Bottom);
                case Grip.Bottom: return new PointF(midX, r.Bottom);
                case Grip.BottomLeft: return new PointF(r.Left, r.Bottom);
                default: return new PointF(r.Left, midY);
            }
        }

        private static Grip Opposite(Grip h)
        {
            return AllHandles[((int)h + 4) % 8];
        }

        /// <summary>
        /// Where a frame handle is drawn. On a side of the frame that runs along the edge of the
        /// screen the handle is pulled in, so it stays in view instead of being cut in half.
        /// </summary>
        private PointF HandleCentre(Grip h)
        {
            PointF c = HandlePoint(h, sel);
            int inset = (int)Math.Ceiling(HandleRadius) + 2;
            return new PointF(Math.Min(Math.Max(c.X, canvas.Left + inset), canvas.Right - inset - 1),
                              Math.Min(Math.Max(c.Y, canvas.Top + inset), canvas.Bottom - inset - 1));
        }

        /// <summary>
        /// The part of the frame under the pointer: one of the eight handles, or anywhere along a side.
        /// </summary>
        private bool FrameHandleAt(Point p, out Grip handle)
        {
            handle = Grip.TopLeft;
            if (!hasSel || sel.Width <= Px(24) || sel.Height <= Px(24)) return false;
            foreach (Grip h in AllHandles)
            {
                PointF c = HandleCentre(h);
                if (Math.Abs(c.X - p.X) <= HitSlop + S && Math.Abs(c.Y - p.Y) <= HitSlop + S)
                {
                    handle = h;
                    return true;
                }
            }
            switch (BarLayout.FrameSideAt(p, sel, canvas, area, Px(5), Px(4), Px(12)))
            {
                case 0: handle = Grip.Top; return true;
                case 1: handle = Grip.Right; return true;
                case 2: handle = Grip.Bottom; return true;
                case 3: handle = Grip.Left; return true;
            }
            return false;
        }

        /// <summary>Rectangle from `a` towards `p` with a fixed width/height ratio, kept on screen.</summary>
        private RectangleF Constrained(PointF a, PointF p, float ratio)
        {
            bool right = p.X >= a.X, down = p.Y >= a.Y;
            float w = Math.Max(Math.Abs(p.X - a.X), Math.Abs(p.Y - a.Y) * ratio);
            float availW = right ? canvas.Right - a.X : a.X - canvas.Left;
            float availH = down ? canvas.Bottom - a.Y : a.Y - canvas.Top;
            w = Math.Min(w, Math.Min(availW, availH * ratio));
            float h = w / ratio;
            return new RectangleF(right ? a.X : a.X - w, down ? a.Y : a.Y - h, w, h);
        }

        /// <summary>Move the edges that `handle` controls to `p`.</summary>
        private static RectangleF FreeResize(RectangleF s, Grip handle, PointF p)
        {
            float l = s.Left, r = s.Right, t = s.Top, b = s.Bottom;
            switch (handle)
            {
                case Grip.TopLeft: l = p.X; t = p.Y; break;
                case Grip.Top: t = p.Y; break;
                case Grip.TopRight: r = p.X; t = p.Y; break;
                case Grip.Right: r = p.X; break;
                case Grip.BottomRight: r = p.X; b = p.Y; break;
                case Grip.Bottom: b = p.Y; break;
                case Grip.BottomLeft: l = p.X; b = p.Y; break;
                case Grip.Left: l = p.X; break;
            }
            return RectangleF.FromLTRB(Math.Min(l, r), Math.Min(t, b), Math.Max(l, r), Math.Max(t, b));
        }

        private RectangleF ResizedFrame(Rectangle start, Grip handle, Point raw)
        {
            Point p = Clamp(raw);
            if (preset == null) return FreeResize(start, handle, p);
            float ratio = preset.Ratio;
            switch (handle)
            {
                case Grip.TopLeft: return Constrained(new PointF(start.Right, start.Bottom), p, ratio);
                case Grip.TopRight: return Constrained(new PointF(start.Left, start.Bottom), p, ratio);
                case Grip.BottomLeft: return Constrained(new PointF(start.Right, start.Top), p, ratio);
                case Grip.BottomRight: return Constrained(new PointF(start.Left, start.Top), p, ratio);
                case Grip.Left:
                case Grip.Right:
                {
                    float ax = handle == Grip.Left ? start.Right : start.Left;
                    float cy = start.Top + start.Height / 2f;
                    float w = Math.Abs(p.X - ax);
                    w = Math.Min(w, 2f * Math.Min(cy - canvas.Top, canvas.Bottom - cy) * ratio);
                    float h = w / ratio;
                    return new RectangleF(p.X < ax ? ax - w : ax, cy - h / 2f, w, h);
                }
                default:
                {
                    float ay = handle == Grip.Top ? start.Bottom : start.Top;
                    float cx = start.Left + start.Width / 2f;
                    float h = Math.Abs(p.Y - ay);
                    h = Math.Min(h, 2f * Math.Min(cx - canvas.Left, canvas.Right - cx) / ratio);
                    float w = h * ratio;
                    return new RectangleF(cx - w / 2f, p.Y < ay ? ay - h : ay, w, h);
                }
            }
        }

        /// <summary>Reshape `r` to `ratio`, keeping its centre and roughly its area.</summary>
        private RectangleF Reshaped(Rectangle r, float ratio)
        {
            float w = (float)Math.Sqrt(Math.Max(1f, (float)r.Width * r.Height) * ratio);
            float h = w / ratio;
            float k = Math.Min(1f, Math.Min(canvas.Width / w, canvas.Height / h));
            w *= k;
            h *= k;
            float x = Math.Min(Math.Max(r.X + r.Width / 2f - w / 2f, canvas.Left), canvas.Right - w);
            float y = Math.Min(Math.Max(r.Y + r.Height / 2f - h / 2f, canvas.Top), canvas.Bottom - h);
            return new RectangleF(x, y, w, h);
        }

        private PointF Snapped(PointF a, PointF p, Tool t, bool shift)
        {
            if (!shift) return p;
            float dx = p.X - a.X, dy = p.Y - a.Y;
            if (t == Tool.Line || t == Tool.Arrow)
            {
                double step = Math.PI / 4;
                double angle = Math.Round(Math.Atan2(dy, dx) / step) * step;
                double len = Math.Sqrt(dx * dx + dy * dy);
                return new PointF(a.X + (float)(Math.Cos(angle) * len), a.Y + (float)(Math.Sin(angle) * len));
            }
            if (t == Tool.Rectangle || t == Tool.Ellipse || t == Tool.Blur || t == Tool.Spotlight)
            {
                float side = Math.Max(Math.Abs(dx), Math.Abs(dy));
                return new PointF(a.X + (dx < 0 ? -side : side), a.Y + (dy < 0 ? -side : side));
            }
            return p;
        }

        // ---- Selected-drawing geometry ---------------------------------------------------

        /// <summary>Box drawn around a selected drawing: its geometry padded by the stroke.</summary>
        private RectangleF DisplayBox(Annotation a)
        {
            float pad = a.Tool == Tool.Text || a.Tool == Tool.Step || IsScreenEffect(a.Tool) ? 3f * S : a.DrawnWidth / 2f + 3f * S;
            return RectangleF.Inflate(a.Box, pad, pad);
        }

        private List<ElementHandle> ElementHandles(Annotation a)
        {
            var list = new List<ElementHandle>();
            if (a.Tool == Tool.Line || a.Tool == Tool.Arrow)
            {
                if (a.Points.Count == 2)
                {
                    list.Add(new ElementHandle { IsEndpoint = true, Endpoint = 0, At = a.Points[0] });
                    list.Add(new ElementHandle { IsEndpoint = true, Endpoint = 1, At = a.Points[1] });
                }
                return list;
            }
            // A step number is moved by dragging and sized with the mouse wheel.
            if (a.Tool == Tool.Step) return list;
            RectangleF r = DisplayBox(a);
            foreach (Grip h in AllHandles)
            {
                bool corner = ((int)h % 2) == 0;
                if (a.Tool == Tool.Text && !corner) continue;
                list.Add(new ElementHandle { Box = h, At = HandlePoint(h, r) });
            }
            return list;
        }

        private bool ElementHandleAt(PointF p, Annotation a, out ElementHandle found)
        {
            float slop = HitSlop + S;
            foreach (ElementHandle h in ElementHandles(a))
                if (Math.Abs(h.At.X - p.X) <= slop && Math.Abs(h.At.Y - p.Y) <= slop)
                {
                    found = h;
                    return true;
                }
            found = new ElementHandle();
            return false;
        }

        /// <summary>Topmost drawing under `p`; the already-selected one wins so it can be dragged from under others.</summary>
        private int ElementIndexAt(PointF p)
        {
            if (HasSelectedElement && items[selectedIndex].HitTest(p, HitSlop)) return selectedIndex;
            // A spotlight covers a wide area, so anything drawn inside it is picked first.
            for (int i = items.Count - 1; i >= 0; i--)
                if (items[i].Tool != Tool.Spotlight && items[i].HitTest(p, HitSlop)) return i;
            for (int i = items.Count - 1; i >= 0; i--)
                if (items[i].HitTest(p, HitSlop)) return i;
            return -1;
        }

        private Annotation ResizedElement(Annotation original, ElementHandle handle, PointF p, bool shift)
        {
            Annotation a = original.Clone();
            if (handle.IsEndpoint)
            {
                if (original.Points.Count != 2) return a;
                a.Points[handle.Endpoint] = Snapped(original.Points[1 - handle.Endpoint], p, a.Tool, shift);
                return a;
            }
            RectangleF old = original.Box;
            if (original.Tool == Tool.Text)
            {
                // Corner drag scales the text, keeping the opposite corner in place.
                if (old.Width <= 1f || old.Height <= 1f) return a;
                PointF fixedCorner = HandlePoint(Opposite(handle.Box), old);
                float k0 = Math.Max(Math.Abs(p.X - fixedCorner.X) / old.Width, Math.Abs(p.Y - fixedCorner.Y) / old.Height);
                a.FontSize = Math.Min(Math.Max(original.FontSize * k0, MinFont), MaxFont);
                float w = (float)Math.Ceiling(old.Width * a.FontSize / original.FontSize);
                float h = a.Measure(a.Text, w).Height;
                bool left = handle.Box == Grip.TopLeft || handle.Box == Grip.BottomLeft;
                bool top = handle.Box == Grip.TopLeft || handle.Box == Grip.TopRight;
                a.TextRect = new RectangleF(left ? fixedCorner.X - w : fixedCorner.X, top ? fixedCorner.Y - h : fixedCorner.Y, w, h);
                return a;
            }
            RectangleF next = FreeResize(old, handle.Box, p);
            if (next.Width < 1f) next.Width = 1f;
            if (next.Height < 1f) next.Height = 1f;
            if (a.Tool == Tool.Rectangle || a.Tool == Tool.Ellipse || IsScreenEffect(a.Tool))
            {
                a.Points = new List<PointF> { new PointF(next.Left, next.Top), new PointF(next.Right, next.Bottom) };
            }
            else
            {
                a.Remap(old, next);
            }
            return a;
        }

        private Rectangle DirtyRect(Annotation a)
        {
            if (a == null) return Rectangle.Empty;
            // Room for the stroke, an arrow's head, and any shadow or outline.
            float pad = a.DrawnWidth * 2f + 16f * S + a.EffectReach;
            // A redact box being dragged has its size written above it.
            if (a.Tool == Tool.Blur) pad = 30f * S;
            // A spotlight changes the look of the whole selection.
            if (a.Tool == Tool.Spotlight) return Rectangle.Inflate(sel, Px(40), Px(40));
            return Rectangle.Ceiling(RectangleF.Inflate(a.Box, pad, pad));
        }

        /// <summary>Repaint only around a drawing that changed (and where it was before).</summary>
        private void InvalidateAround(Annotation a)
        {
            Rectangle now = DirtyRect(a);
            Rectangle both = lastDirty.IsEmpty ? now : Rectangle.Union(lastDirty, now);
            lastDirty = now;
            if (!both.IsEmpty) Invalidate(both);
        }

        // ---- Toolbar layout --------------------------------------------------------------

        private void UpdateContext()
        {
            Point screenPoint = hasSel
                ? new Point(sel.Right - 1 + screenBounds.X, sel.Bottom - 1 + screenBounds.Y)
                : Cursor.Position;
            Rectangle monitor = Screen.FromPoint(screenPoint).Bounds;
            monitor.Offset(-screenBounds.X, -screenBounds.Y);
            area = monitor;
            S = Native.ScaleAt(screenPoint);
        }

        private const float GripThickness = 12f;

        private static bool IsGrip(BarButton b) { return b.Id == "grip0" || b.Id == "grip1"; }

        private Size MeasureBar(List<BarButton> buttons, bool vertical)
        {
            int side = Px(28), pad = Px(4), gap = Px(2), sep = Math.Max(1, Px(1));
            int length = pad;
            foreach (BarButton b in buttons) length += (b.IsSeparator ? sep + gap * 2 : IsGrip(b) ? Px(GripThickness) : side) + gap;
            length += pad - gap;
            return vertical ? new Size(side + pad * 2, length) : new Size(length, side + pad * 2);
        }

        private void PlaceButtons(List<BarButton> buttons, Rectangle bar, bool vertical)
        {
            int side = Px(28), pad = Px(4), gap = Px(2), sep = Math.Max(1, Px(1));
            int pos = (vertical ? bar.Y : bar.X) + pad;
            foreach (BarButton b in buttons)
            {
                if (b.IsSeparator)
                {
                    pos += gap;
                    b.Bounds = vertical
                        ? new Rectangle(bar.X + pad + Px(5), pos, side - Px(10), sep)
                        : new Rectangle(pos, bar.Y + pad + Px(5), sep, side - Px(10));
                    pos += sep + gap * 2;
                }
                else if (IsGrip(b))
                {
                    int thick = Px(GripThickness);
                    b.Bounds = vertical ? new Rectangle(bar.X + pad, pos, side, thick) : new Rectangle(pos, bar.Y + pad, thick, side);
                    pos += thick + gap;
                }
                else
                {
                    b.Bounds = vertical ? new Rectangle(bar.X + pad, pos, side, side) : new Rectangle(pos, bar.Y + pad, side, side);
                    pos += side + gap;
                }
            }
        }

        private void LayoutChrome()
        {
            UpdateContext();
            if (!hasSel) return;

            // Size pill, centred above the frame; inside it when there is no room above.
            pillText = sel.Width + " × " + sel.Height + (preset != null ? "  ·  " + preset.ShortTitle : "") + "  ▾";
            Size ps;
            using (Font font = PillFont())
            {
                SizeF size = MeasureGraphics.MeasureString(pillText, font);
                ps = new Size((int)Math.Ceiling(size.Width) + Px(12), (int)Math.Ceiling(size.Height) + Px(6));
            }
            bool pillOutside;
            pillRect = BarLayout.Pill(ps, sel, area, Px(5), out pillOutside);

            // Room already taken at each spot round the frame, so two bars docked to one side sit
            // side by side and a bar above the frame clears the size pill. The pill can be wider
            // than a small frame, so the bars keep clear of it as well as of each other.
            int gap = Px(6);
            var used = new Dictionary<string, int>();
            used[pillOutside ? "top" : "top-in"] = ps.Height + Px(5);
            var docked = new List<Rectangle> { pillRect };
            for (int i = 0; i < 2; i++)
            {
                List<BarButton> buttons = i == 0 ? sideButtons : bottomButtons;
                BarPlacement at = placements[i];
                Size size = MeasureBar(buttons, at.Vertical);
                Rectangle r;
                if (at.Floating)
                {
                    r = BarLayout.Floating(size, at.X, at.Y, area);
                }
                else
                {
                    r = BarLayout.Docked(size, at.Edge, sel, area, gap, used, docked);
                    docked.Add(r);
                }
                if (i == 0) sideRect = r; else bottomRect = r;
                PlaceButtons(buttons, r, at.Vertical);
            }
        }

        // ---- Moving and docking the toolbars ---------------------------------------------

        /// <summary>
        /// While a bar is dragged by its grip: near a side of the frame it snaps to that side,
        /// anywhere else it floats with its grip under the pointer.
        /// </summary>
        private void MoveBar(int index, Point p)
        {
            DockEdge edge;
            if (hasSel && BarLayout.DockEdgeNear(p, sel, Px(30), out edge))
            {
                placements[index] = BarPlacement.Docked(edge);
            }
            else
            {
                bool vertical = placements[index].Vertical;
                Size size = MeasureBar(index == 0 ? sideButtons : bottomButtons, vertical);
                int g = Px(4) + Px(GripThickness) / 2; // from the bar's leading end to the middle of its grip
                var r = vertical
                    ? new Rectangle(p.X - size.Width / 2, p.Y - g, size.Width, size.Height)
                    : new Rectangle(p.X - g, p.Y - size.Height / 2, size.Width, size.Height);
                PointF at = BarLayout.Fraction(BarLayout.KeepOn(r, area), area);
                placements[index] = BarPlacement.Float(at.X, at.Y, vertical);
            }
            LayoutChrome();
            Invalidate();
        }

        private void SavePlacements()
        {
            AppSettings.ToolsBar = placements[0].Clone();
            AppSettings.ActionsBar = placements[1].Clone();
            AppSettings.Save();
        }

        private void SetPlacement(int index, BarPlacement placement)
        {
            placements[index] = placement;
            SavePlacements();
            LayoutChrome();
            Invalidate();
        }

        private void ShowBarMenu(int index)
        {
            BarPlacement now = placements[index];
            var menu = new ContextMenuStrip();
            foreach (DockEdge edge in new[] { DockEdge.Right, DockEdge.Left, DockEdge.Top, DockEdge.Bottom })
            {
                DockEdge chosen = edge;
                var item = new ToolStripMenuItem(BarPlacement.MenuTitle(edge), null, (s, e) => SetPlacement(index, BarPlacement.Docked(chosen)));
                item.Checked = !now.Floating && now.Edge == edge;
                menu.Items.Add(item);
            }
            var floatItem = new ToolStripMenuItem("Float (stays where you leave it)", null, (s, e) =>
            {
                if (placements[index].Floating) return;
                PointF at = BarLayout.Fraction(index == 0 ? sideRect : bottomRect, area);
                SetPlacement(index, BarPlacement.Float(at.X, at.Y, placements[index].Vertical));
            });
            floatItem.Checked = now.Floating;
            menu.Items.Add(floatItem);
            if (now.Floating)
            {
                menu.Items.Add(new ToolStripSeparator());
                menu.Items.Add(new ToolStripMenuItem(now.Vertical ? "Turn the bar sideways" : "Turn the bar upright", null, (s, e) =>
                {
                    BarPlacement at = placements[index];
                    if (at.Floating) SetPlacement(index, BarPlacement.Float(at.X, at.Y, !at.Vertical));
                }));
            }
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("Put both bars back", null, (s, e) =>
            {
                placements[0] = AppSettings.DefaultToolsBar.Clone();
                placements[1] = AppSettings.DefaultActionsBar.Clone();
                SavePlacements();
                LayoutChrome();
                Invalidate();
            }));
            BarButton grip = FindButton(index == 0 ? "grip0" : "grip1");
            ShowMenu(menu, new Point(grip.Bounds.Left, grip.Bounds.Bottom + Px(4)));
        }

        private BarButton ButtonAt(Point p)
        {
            if (!hasSel || drag == DragKind.Creating) return null;
            foreach (BarButton b in sideButtons) if (!b.IsSeparator && b.Bounds.Contains(p)) return b;
            foreach (BarButton b in bottomButtons) if (!b.IsSeparator && b.Bounds.Contains(p)) return b;
            return null;
        }

        private BarButton FindButton(string id)
        {
            foreach (BarButton b in sideButtons) if (b.Id == id) return b;
            foreach (BarButton b in bottomButtons) if (b.Id == id) return b;
            return null;
        }

        private bool IsOverChrome(Point p)
        {
            if (!hasSel) return false;
            if (pillRect.Contains(p)) return true;
            return drag != DragKind.Creating && (sideRect.Contains(p) || bottomRect.Contains(p));
        }

        // ---- Mouse -----------------------------------------------------------------------

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (e.Button != MouseButtons.Left) return;
            Point p = e.Location;
            mouse = p;
            mouseKnown = true;

            BarButton button = ButtonAt(p);
            if (button != null && IsGrip(button))
            {
                // A drag moves the bar; a click with no drag opens its menu (see OnMouseUp).
                CommitText();
                barDragIndex = button.Id == "grip0" ? 0 : 1;
                barDragDown = p;
                barDragMoved = false;
                drag = DragKind.MovingBar;
                return;
            }
            if (button != null)
            {
                CommitText();
                ClickButton(button);
                return;
            }
            if (hasSel && pillRect.Contains(p))
            {
                CommitText();
                ShowPresetMenu();
                return;
            }
            if (IsOverChrome(p)) return;

            CommitText();
            pendingSnapshot = null;
            lastDirty = Rectangle.Empty;

            ElementHandle eh;
            Grip fh;
            if (HasSelectedElement && ElementHandleAt(p, items[selectedIndex], out eh))
            {
                // The grab offset keeps the drawing from jumping when the handle isn't hit dead centre.
                Annotation a = items[selectedIndex];
                PointF trueOrigin = eh.IsEndpoint ? a.Points[eh.Endpoint] : HandlePoint(eh.Box, a.Box);
                grab = new PointF(p.X - trueOrigin.X, p.Y - trueOrigin.Y);
                elementHandle = eh;
                elementOriginal = a.Clone();
                pendingSnapshot = Annotation.CloneAll(items);
                lastDirty = DirtyRect(a);
                drag = DragKind.ResizingElement;
            }
            else if (FrameHandleAt(p, out fh))
            {
                dragHandle = fh;
                dragStart = sel;
                drag = DragKind.Resizing;
            }
            else if (hasSel && sel.Contains(p))
            {
                if (tool != null)
                {
                    selectedIndex = -1;
                    if (tool == Tool.Text)
                    {
                        BeginText(p);
                    }
                    else
                    {
                        inProgress = new Annotation
                        {
                            Tool = tool.Value, Color = color, Width = strokeWidth * S,
                            Style = LineStyles.AppliesTo(tool.Value) ? lineStyle : LineStyle.Solid,
                            Effect = Effects.AppliesTo(tool.Value) ? effect : Effect.None, Scale = S,
                        };
                        // A step drops the next number where you click; keep the button down to slide it into place.
                        if (tool == Tool.Step) inProgress.Text = NextStepNumber().ToString();
                        inProgress.Points.Add(p);
                        drag = DragKind.Drawing;
                    }
                }
                else
                {
                    int index = ElementIndexAt(p);
                    if (index >= 0)
                    {
                        selectedIndex = index;
                        if (e.Clicks >= 2 && items[index].Tool == Tool.Text)
                        {
                            EditText(index);
                        }
                        else
                        {
                            pendingSnapshot = Annotation.CloneAll(items);
                            lastElementPoint = p;
                            lastDirty = DirtyRect(items[index]);
                            drag = DragKind.MovingElement;
                        }
                    }
                    else
                    {
                        selectedIndex = -1;
                        moveOffset = new Point(p.X - sel.X, p.Y - sel.Y);
                        drag = DragKind.Moving;
                    }
                }
            }
            else
            {
                selectedIndex = -1;
                previousSel = sel;
                hadPrevious = hasSel;
                anchor = Clamp(p);
                hasSel = false;
                drag = DragKind.Creating;
            }
            Invalidate();
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            Point p = e.Location;
            Point oldMouse = mouse;
            mouse = p;
            mouseKnown = true;
            bool shift = (ModifierKeys & Keys.Shift) != 0;

            switch (drag)
            {
                case DragKind.None:
                    UpdateHover(p);
                    UpdateCursor(p);
                    if (tool != null) InvalidateCursor(oldMouse, p);
                    return;
                case DragKind.Creating:
                {
                    Point q = Clamp(p);
                    RectangleF r = preset != null ? Constrained(anchor, q, preset.Ratio) : FromPoints(anchor, q);
                    sel = RoundRect(r);
                    hasSel = sel.Width > 0 && sel.Height > 0;
                    LayoutChrome();
                    Invalidate();
                    break;
                }
                case DragKind.Moving:
                {
                    int x = Math.Min(Math.Max(p.X - moveOffset.X, canvas.Left), canvas.Right - sel.Width);
                    int y = Math.Min(Math.Max(p.Y - moveOffset.Y, canvas.Top), canvas.Bottom - sel.Height);
                    sel = new Rectangle(x, y, sel.Width, sel.Height);
                    LayoutChrome();
                    Invalidate();
                    break;
                }
                case DragKind.Resizing:
                    sel = RoundRect(ResizedFrame(dragStart, dragHandle, p));
                    LayoutChrome();
                    Invalidate();
                    break;
                case DragKind.Drawing:
                    if (inProgress == null) break;
                    if (inProgress.Tool == Tool.Pen || inProgress.Tool == Tool.Marker)
                    {
                        inProgress.Points.Add(p);
                    }
                    else if (inProgress.Tool == Tool.Step)
                    {
                        InvalidateAround(inProgress);
                        inProgress.Points = new List<PointF> { p };
                    }
                    else
                    {
                        PointF start = inProgress.Points[0];
                        inProgress.Points = new List<PointF> { start, Snapped(start, p, inProgress.Tool, shift) };
                    }
                    InvalidateAround(inProgress);
                    InvalidateCursor(oldMouse, p);
                    break;
                case DragKind.MovingElement:
                    if (!HasSelectedElement) break;
                    PushPendingSnapshot();
                    items[selectedIndex].Translate(p.X - lastElementPoint.X, p.Y - lastElementPoint.Y);
                    lastElementPoint = p;
                    InvalidateAround(items[selectedIndex]);
                    break;
                case DragKind.MovingBar:
                    // A few pixels of slack, so a click with a slightly unsteady hand still opens the menu.
                    if (!barDragMoved && Math.Abs(p.X - barDragDown.X) <= Px(3) && Math.Abs(p.Y - barDragDown.Y) <= Px(3)) break;
                    barDragMoved = true;
                    hoverId = null;
                    MoveBar(barDragIndex, Clamp(p));
                    break;
                case DragKind.ResizingElement:
                    if (!HasSelectedElement) break;
                    PushPendingSnapshot();
                    items[selectedIndex] = ResizedElement(elementOriginal, elementHandle, new PointF(p.X - grab.X, p.Y - grab.Y), shift);
                    InvalidateAround(items[selectedIndex]);
                    break;
            }
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            if (e.Button != MouseButtons.Left) return;
            mouse = e.Location;
            switch (drag)
            {
                case DragKind.None:
                    return;
                case DragKind.Creating:
                    if (hasSel && sel.Width >= 4 && sel.Height >= 4)
                    {
                        ResetDrawings();
                    }
                    else
                    {
                        // A stray click outside: keep what was there.
                        sel = previousSel;
                        hasSel = hadPrevious;
                    }
                    break;
                case DragKind.Resizing:
                    if (sel.Width < 4 || sel.Height < 4) sel = dragStart;
                    break;
                case DragKind.MovingBar:
                {
                    int index = barDragIndex;
                    bool moved = barDragMoved;
                    barDragIndex = -1;
                    barDragMoved = false;
                    drag = DragKind.None;
                    if (moved) SavePlacements();
                    LayoutChrome();
                    UpdateHover(mouse);
                    UpdateCursor(mouse);
                    Invalidate();
                    if (!moved && index >= 0) ShowBarMenu(index);
                    return;
                }
                case DragKind.Drawing:
                    if (inProgress != null && !inProgress.IsEmpty)
                    {
                        PushUndo();
                        items.Add(inProgress);
                    }
                    inProgress = null;
                    break;
            }
            drag = DragKind.None;
            pendingSnapshot = null;
            elementOriginal = null;
            LayoutChrome();
            UpdateHover(mouse);
            UpdateCursor(mouse);
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            mouseKnown = false;
            if (hoverId != null) hoverId = null;
            Invalidate();
        }

        protected override void OnMouseWheel(MouseEventArgs e)
        {
            base.OnMouseWheel(e);
            float steps = e.Delta / 120f;
            if (steps == 0) return;
            float delta = steps > 0 ? Math.Min(3f, Math.Max(1f, (float)Math.Round(steps))) : Math.Max(-3f, Math.Min(-1f, (float)Math.Round(steps)));

            if (editing != null)
            {
                // Scrolling while typing resizes the text being typed.
                if (reeditIndex < 0)
                {
                    ChangeStrokeWidth(delta);
                    editing.FontSize = FontPixels(strokeWidth);
                }
                else
                {
                    editing.FontSize = Math.Min(Math.Max(editing.FontSize + delta * 2f * S, MinFont), MaxFont);
                }
                UpdateEditRect();
            }
            else if (tool != null)
            {
                ChangeStrokeWidth(delta);
            }
            else if (HasSelectedElement)
            {
                // Scrolling with a drawing selected changes that drawing's weight (or text size).
                PushUndoCoalesced("scroll");
                Annotation a = items[selectedIndex];
                if (a.Tool == Tool.Text)
                {
                    float old = a.FontSize;
                    a.FontSize = Math.Min(Math.Max(old + delta * 2f * S, MinFont), MaxFont);
                    float w = (float)Math.Ceiling(a.TextRect.Width * a.FontSize / old);
                    a.TextRect = new RectangleF(a.TextRect.X, a.TextRect.Y, w, a.Measure(a.Text, w).Height);
                }
                else
                {
                    a.Width = Math.Min(Math.Max(a.Width + delta * S, MinStroke), MaxStroke);
                }
            }
            else
            {
                return;
            }
            Invalidate();
        }

        private void ChangeStrokeWidth(float delta)
        {
            strokeWidth = Math.Min(Math.Max(strokeWidth + delta, 1f), 30f);
        }

        private void InvalidateCursor(Point a, Point b)
        {
            int r = (int)Math.Ceiling(Math.Max(4f, CursorDiameter()) / 2f) + 6;
            Invalidate(new Rectangle(a.X - r, a.Y - r, r * 2, r * 2));
            Invalidate(new Rectangle(b.X - r, b.Y - r, r * 2, r * 2));
        }

        private void UpdateHover(Point p)
        {
            BarButton b = ButtonAt(p);
            string id = b != null ? b.Id : null;
            if (id == hoverId) return;
            hoverId = id;
            Invalidate();
        }

        private void UpdateCursor(Point p)
        {
            Cursor next;
            ElementHandle eh;
            Grip fh;
            BarButton under = ButtonAt(p);
            if (under != null && IsGrip(under))
            {
                next = Cursors.SizeAll;
            }
            else if (IsOverChrome(p))
            {
                next = Cursors.Default;
            }
            else if (HasSelectedElement && ElementHandleAt(p, items[selectedIndex], out eh))
            {
                next = Cursors.Cross;
            }
            else if (FrameHandleAt(p, out fh))
            {
                switch (fh)
                {
                    case Grip.TopLeft:
                    case Grip.BottomRight: next = Cursors.SizeNWSE; break;
                    case Grip.TopRight:
                    case Grip.BottomLeft: next = Cursors.SizeNESW; break;
                    case Grip.Top:
                    case Grip.Bottom: next = Cursors.SizeNS; break;
                    default: next = Cursors.SizeWE; break;
                }
            }
            else if (hasSel && sel.Contains(p))
            {
                if (tool == null) next = ElementIndexAt(p) >= 0 ? Cursors.Default : Cursors.SizeAll;
                else if (tool == Tool.Text) next = Cursors.IBeam;
                else next = Cursors.Cross;
            }
            else
            {
                next = Cursors.Cross;
            }
            if (Cursor != next) Cursor = next;
        }

        // ---- Keyboard --------------------------------------------------------------------

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            Keys code = keyData & Keys.KeyCode;
            bool ctrl = (keyData & Keys.Control) != 0, shift = (keyData & Keys.Shift) != 0;

            if (editing != null)
            {
                if (code == Keys.Enter)
                {
                    if (shift) { editing.Text += "\n"; UpdateEditRect(); Invalidate(); }
                    else CommitText();
                    return true;
                }
                if (code == Keys.Escape) { DiscardText(); return true; }
                if (ctrl && code == Keys.V)
                {
                    try
                    {
                        if (Clipboard.ContainsText())
                        {
                            editing.Text += Clipboard.GetText().Replace("\r\n", "\n").Replace('\r', '\n');
                            UpdateEditRect();
                            Invalidate();
                        }
                    }
                    catch { }
                    return true;
                }
                if (ctrl && code == Keys.S) { DoSave(); return true; }
                if (ctrl && code == Keys.C) { DoCopy(); return true; }
                if (ctrl && code == Keys.P) { DoPrint(); return true; }
                return base.ProcessCmdKey(ref msg, keyData); // ordinary typing arrives in OnKeyPress
            }

            int step = shift ? 10 : 1;
            switch (code)
            {
                case Keys.Escape:
                    if (HasSelectedElement) { selectedIndex = -1; Invalidate(); }
                    else Close();
                    return true;
                case Keys.Enter:
                    // Enter finishes: copies the picture and closes.
                    if (hasSel) DoCopy();
                    return true;
                case Keys.Delete:
                case Keys.Back:
                    DeleteSelectedElement();
                    return true;
                case Keys.Left: Nudge(-step, 0); return true;
                case Keys.Right: Nudge(step, 0); return true;
                case Keys.Up: Nudge(0, -step); return true;
                case Keys.Down: Nudge(0, step); return true;
            }
            if (ctrl)
            {
                switch (code)
                {
                    case Keys.C: DoCopy(); return true;
                    case Keys.S: DoSave(); return true;
                    case Keys.P: DoPrint(); return true;
                    case Keys.Z: Undo(); return true;
                    case Keys.A: SelectWholeMonitor(); return true;
                }
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        protected override void OnKeyPress(KeyPressEventArgs e)
        {
            base.OnKeyPress(e);
            if (editing == null) return;
            if (e.KeyChar == '\b')
            {
                if (editing.Text.Length > 0) editing.Text = editing.Text.Substring(0, editing.Text.Length - 1);
            }
            else if (!char.IsControl(e.KeyChar))
            {
                editing.Text += e.KeyChar;
            }
            else
            {
                return;
            }
            e.Handled = true;
            UpdateEditRect();
            Invalidate();
        }

        /// <summary>Arrow keys move the selected drawing, or the frame when nothing is selected.</summary>
        private void Nudge(int dx, int dy)
        {
            if (HasSelectedElement)
            {
                PushUndoCoalesced("nudge");
                items[selectedIndex].Translate(dx, dy);
                Invalidate();
                return;
            }
            if (!hasSel) return;
            int x = Math.Min(Math.Max(sel.X + dx, canvas.Left), canvas.Right - sel.Width);
            int y = Math.Min(Math.Max(sel.Y + dy, canvas.Top), canvas.Bottom - sel.Height);
            sel = new Rectangle(x, y, sel.Width, sel.Height);
            LayoutChrome();
            Invalidate();
        }

        private void DeleteSelectedElement()
        {
            if (!HasSelectedElement) return;
            PushUndo();
            items.RemoveAt(selectedIndex);
            RenumberSteps();
            selectedIndex = -1;
            Invalidate();
        }

        /// <summary>The number the next step marker gets.</summary>
        private int NextStepNumber()
        {
            int n = 1;
            foreach (Annotation a in items) if (a.Tool == Tool.Step) n++;
            return n;
        }

        /// <summary>Keeps the step numbers running 1, 2, 3 with no gap after one is deleted.</summary>
        private void RenumberSteps()
        {
            int n = 0;
            foreach (Annotation a in items)
                if (a.Tool == Tool.Step) a.Text = (++n).ToString();
        }

        /// <summary>Ctrl+A: select the whole monitor the mouse is on.</summary>
        private void SelectWholeMonitor()
        {
            Rectangle monitor = Screen.FromPoint(Cursor.Position).Bounds;
            monitor.Offset(-screenBounds.X, -screenBounds.Y);
            monitor.Intersect(canvas);
            if (monitor.IsEmpty) return;
            preset = null;
            sel = monitor;
            hasSel = true;
            LayoutChrome();
            Invalidate();
        }

        // ---- Toolbar actions -------------------------------------------------------------

        private void ClickButton(BarButton b)
        {
            switch (b.Id)
            {
                case "pointer": SetTool(null); break;
                case "color": ShowColorMenu(b); break;
                case "style": ShowStyleMenu(b); break;
                case "effect": ShowEffectMenu(b); break;
                case "undo": Undo(); break;
                case "print": DoPrint(); break;
                case "copy": DoCopy(); break;
                case "save": DoSave(); break;
                case "close": Close(); break;
                default:
                    Tool? t = ToolFor(b.Id);
                    if (t != null) SetTool(tool == t ? (Tool?)null : t);
                    break;
            }
        }

        private void SetTool(Tool? t)
        {
            CommitText();
            tool = t;
            if (t != null) selectedIndex = -1;
            Invalidate();
        }

        private void ShowMenu(ContextMenuStrip menu, Point at)
        {
            if (openMenu != null) openMenu.Dispose();
            openMenu = menu;
            hoverId = null;
            menu.Show(this, at);
        }

        private void ShowColorMenu(BarButton b)
        {
            Color current = (editing == null && HasSelectedElement) ? items[selectedIndex].Color : color;
            var menu = new ContextMenuStrip();
            int side = Px(16);
            menu.ImageScalingSize = new Size(side, side);
            foreach (KeyValuePair<string, Color> entry in Palette)
            {
                Color c = entry.Value;
                var item = new ToolStripMenuItem(entry.Key, Glyphs.SwatchImage(c, side), (s, e) => SetColor(c));
                item.Checked = c.ToArgb() == current.ToArgb();
                menu.Items.Add(item);
            }
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add(new ToolStripMenuItem("More colours…", null, (s, e) =>
            {
                using (var dialog = new ColorDialog { Color = current, FullOpen = true })
                    if (dialog.ShowDialog(this) == DialogResult.OK) SetColor(dialog.Color);
            }));
            ShowMenu(menu, new Point(b.Bounds.Right + Px(6), b.Bounds.Top));
        }

        /// <summary>Sets the drawing colour; also recolours the selected drawing, if there is one.</summary>
        private void SetColor(Color c)
        {
            color = Color.FromArgb(255, c.R, c.G, c.B);
            if (editing != null)
            {
                editing.Color = color;
            }
            else if (HasSelectedElement)
            {
                PushUndoCoalesced("colour");
                items[selectedIndex].Color = color;
            }
            Invalidate();
        }

        private void ShowStyleMenu(BarButton b)
        {
            LineStyle current = lineStyle;
            if (editing == null && HasSelectedElement && LineStyles.AppliesTo(items[selectedIndex].Tool))
                current = items[selectedIndex].Style;
            var menu = new ContextMenuStrip();
            var size = new Size(Px(76), Px(16));
            menu.ImageScalingSize = size;
            foreach (LineStyle style in LineStyles.All)
            {
                LineStyle chosen = style;
                var item = new ToolStripMenuItem(LineStyles.Title(style), Glyphs.StyleImage(style, size, S), (s, e) => SetLineStyle(chosen));
                item.Checked = style == current;
                menu.Items.Add(item);
            }
            ShowMenu(menu, new Point(b.Bounds.Right + Px(6), b.Bounds.Top));
        }

        /// <summary>Sets the line style for new drawings; also restyles the selected drawing, if it has an outline.</summary>
        private void SetLineStyle(LineStyle style)
        {
            lineStyle = style;
            if (editing == null && HasSelectedElement)
            {
                Annotation a = items[selectedIndex];
                if (LineStyles.AppliesTo(a.Tool) && a.Style != style)
                {
                    PushUndo();
                    a.Style = style;
                }
            }
            Invalidate();
        }

        private void ShowEffectMenu(BarButton b)
        {
            Effect current = effect;
            Color sampleColor = color;
            if (editing != null)
            {
                current = editing.Effect;
                sampleColor = editing.Color;
            }
            else if (HasSelectedElement && Effects.AppliesTo(items[selectedIndex].Tool))
            {
                current = items[selectedIndex].Effect;
                sampleColor = items[selectedIndex].Color;
            }
            var menu = new ContextMenuStrip();
            var size = new Size(Px(76), Px(20));
            menu.ImageScalingSize = size;
            foreach (Effect e in Effects.All)
            {
                Effect chosen = e;
                var item = new ToolStripMenuItem(Effects.Title(e), Glyphs.EffectImage(e, sampleColor, size, S), (s, args) => SetEffect(chosen));
                item.Checked = e == current;
                menu.Items.Add(item);
            }
            ShowMenu(menu, new Point(b.Bounds.Right + Px(6), b.Bounds.Top));
        }

        /// <summary>Sets the shadow and outline for new drawings; also changes the selected drawing, if there is one.</summary>
        private void SetEffect(Effect e)
        {
            effect = e;
            if (editing != null)
            {
                editing.Effect = e;
            }
            else if (HasSelectedElement)
            {
                Annotation a = items[selectedIndex];
                if (Effects.AppliesTo(a.Tool) && a.Effect != e)
                {
                    PushUndo();
                    a.Effect = e;
                }
            }
            Invalidate();
        }

        private void ShowPresetMenu()
        {
            var menu = new ContextMenuStrip();
            var free = new ToolStripMenuItem("Free (any shape)", null, (s, e) => ApplyPreset(null)) { Checked = preset == null };
            menu.Items.Add(free);
            menu.Items.Add(new ToolStripSeparator());
            foreach (SizePreset p in SizePreset.All)
            {
                SizePreset chosen = p;
                menu.Items.Add(new ToolStripMenuItem(p.MenuTitle, null, (s, e) => ApplyPreset(chosen)) { Checked = preset == p });
            }
            ShowMenu(menu, new Point(pillRect.Left, pillRect.Bottom + Px(4)));
        }

        private void ApplyPreset(SizePreset p)
        {
            preset = p;
            if (p != null && hasSel) sel = RoundRect(Reshaped(sel, p.Ratio));
            LayoutChrome();
            Invalidate();
        }

        // ---- Text tool -------------------------------------------------------------------

        private void BeginText(Point p)
        {
            reeditIndex = -1;
            editing = new Annotation
            {
                Tool = Tool.Text, Color = color, Width = strokeWidth * S, FontSize = FontPixels(strokeWidth),
                Effect = effect, Scale = S,
            };
            float lineHeight = editing.Measure("X", 100000f).Height;
            editing.TextRect = new RectangleF(p.X, p.Y - lineHeight / 2f, 0, 0);
            editMaxWidth = Math.Max(60f * S, sel.Right - p.X);
            UpdateEditRect();
            Invalidate();
        }

        /// <summary>Double-click on a text drawing: make it editable again.</summary>
        private void EditText(int index)
        {
            Annotation a = items[index];
            PushUndo();
            items.RemoveAt(index);
            selectedIndex = -1;
            reeditIndex = index;
            editing = a.Clone();
            color = a.Color;
            effect = a.Effect;
            editMaxWidth = Math.Max(Math.Max(60f * S, a.TextRect.Width), sel.Right - a.TextRect.X);
            UpdateEditRect();
            Invalidate();
        }

        private void UpdateEditRect()
        {
            if (editing == null) return;
            SizeF size = editing.Measure(editing.Text + "|", editMaxWidth);
            editing.TextRect = new RectangleF(editing.TextRect.Location, new SizeF(editMaxWidth, size.Height));
        }

        private void CommitText()
        {
            if (editing == null) return;
            Annotation a = editing;
            int index = reeditIndex;
            editing = null;
            reeditIndex = -1;
            Invalidate();
            // Re-editing already saved an undo step; emptying the text just deletes the drawing.
            if (string.IsNullOrWhiteSpace(a.Text)) return;

            SizeF wrapped = a.Measure(a.Text, editMaxWidth);
            SizeF free = a.Measure(a.Text, 100000f);
            bool didWrap = wrapped.Height > free.Height + 0.5f;
            a.TextRect = new RectangleF(a.TextRect.Location, new SizeF(didWrap ? editMaxWidth : wrapped.Width, wrapped.Height));
            if (index >= 0)
            {
                items.Insert(Math.Min(index, items.Count), a);
            }
            else
            {
                PushUndo();
                items.Add(a);
            }
        }

        private void DiscardText()
        {
            if (editing == null) return;
            editing = null;
            if (reeditIndex >= 0 && undoStack.Count > 0)
            {
                // Cancelled a re-edit: put the original text back.
                items = undoStack[undoStack.Count - 1];
                undoStack.RemoveAt(undoStack.Count - 1);
            }
            reeditIndex = -1;
            Invalidate();
        }

        // ---- Output ----------------------------------------------------------------------

        /// <summary>The selected area with the drawings on top.</summary>
        private Bitmap Render()
        {
            CommitText();
            if (!hasSel || sel.Width < 1 || sel.Height < 1) return null;
            var output = new Bitmap(sel.Width, sel.Height, PixelFormat.Format24bppRgb);
            using (Graphics g = Graphics.FromImage(output))
            {
                g.DrawImage(bright, new Rectangle(0, 0, sel.Width, sel.Height), sel, GraphicsUnit.Pixel);
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TranslateTransform(-sel.X, -sel.Y);
                DrawBlurs(g, items, sel);
                Spotlight.Draw(g, items, sel);
                foreach (Annotation a in items) a.Draw(g);
            }
            return output;
        }

        private void RememberArea()
        {
            Rectangle r = sel;
            r.Offset(screenBounds.X, screenBounds.Y);
            AppSettings.LastArea = r;
            AppSettings.LastPreset = preset != null ? preset.Id : "";
        }

        private void DoCopy()
        {
            try
            {
                using (Bitmap image = Render())
                {
                    if (image == null) { System.Media.SystemSounds.Beep.Play(); return; }
                    Output.CopyToClipboard(image);
                }
                RememberArea();
                Close();
            }
            catch (Exception ex) { Program.ReportError(ex); }
        }

        private void DoSave()
        {
            try
            {
                using (Bitmap image = Render())
                {
                    if (image == null) { System.Media.SystemSounds.Beep.Play(); return; }
                    using (var dialog = new SaveFileDialog())
                    {
                        dialog.Title = "Save screenshot";
                        dialog.Filter = "PNG image (*.png)|*.png|JPEG image (*.jpg)|*.jpg";
                        dialog.FilterIndex = AppSettings.SaveAsJpeg ? 2 : 1;
                        dialog.DefaultExt = AppSettings.SaveAsJpeg ? "jpg" : "png";
                        dialog.AddExtension = true;
                        dialog.OverwritePrompt = true;
                        dialog.FileName = "Screenshot " + DateTime.Now.ToString("yyyy-MM-dd HH.mm.ss");
                        string folder = AppSettings.LastSaveFolder;
                        if (string.IsNullOrEmpty(folder) || !Directory.Exists(folder))
                            folder = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
                        dialog.InitialDirectory = folder;
                        // Owned by the overlay, so the dialog opens on top of it; Cancel returns to the selection.
                        if (dialog.ShowDialog(this) != DialogResult.OK) return;
                        Output.Save(image, dialog.FileName, AppSettings.JpegQuality);
                        AppSettings.LastSaveFolder = Path.GetDirectoryName(dialog.FileName) ?? "";
                    }
                }
                RememberArea();
                Close();
            }
            catch (Exception ex) { Program.ReportError(ex); }
        }

        private void DoPrint()
        {
            try
            {
                string printer;
                using (Bitmap image = Render())
                {
                    if (image == null) { System.Media.SystemSounds.Beep.Play(); return; }
                    // Owned by the overlay, so the print window opens on top of it; Cancel returns to the selection.
                    if (!Output.Print(this, image, out printer)) return;
                }
                RememberArea();
                Action<string> notify = Printed;
                Close();
                if (notify != null) notify(printer);
            }
            catch (System.Drawing.Printing.InvalidPrinterException ex)
            {
                MessageBox.Show(this, "Windows could not use that printer:\n\n" + ex.Message, Program.AppName,
                                MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            catch (Exception ex) { Program.ReportError(ex); }
        }
    }
}
