// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;

namespace FastGrab
{
    internal enum Tool { Pen, Line, Arrow, Ellipse, Rectangle, Marker, Text, Step, Spotlight, Blur }

    /// <summary>The spotlight tool. The Mac version uses the same numbers.</summary>
    internal static class Spotlight
    {
        /// <summary>How dark everything outside the spotlight boxes gets.</summary>
        public const float Darkness = 0.55f;

        /// <summary>Darkens `area` except inside the spotlight boxes in `list`. Boxes may overlap.</summary>
        public static void Draw(Graphics g, List<Annotation> list, Rectangle area)
        {
            using (var region = new Region(area))
            {
                bool any = false;
                foreach (Annotation a in list)
                {
                    if (a == null || a.Tool != Tool.Spotlight || a.IsEmpty) continue;
                    region.Exclude(a.Box);
                    any = true;
                }
                if (!any) return;
                SmoothingMode saved = g.SmoothingMode;
                g.SmoothingMode = SmoothingMode.None;
                using (var shade = new SolidBrush(Color.FromArgb((int)Math.Round(Darkness * 255f), 0, 0, 0)))
                    g.FillRegion(shade, region);
                g.SmoothingMode = saved;
            }
        }
    }

    /// <summary>The numbered step marker. The Mac version uses the same numbers.</summary>
    internal static class Steps
    {
        /// <summary>Diameter of the disc, in pixels, for a line weight in pixels at display scaling `scale`.</summary>
        public static float Diameter(float width, float scale) { return 18f * Math.Max(0.5f, scale) + width * 2f; }

        /// <summary>Size of the number, as a share of the disc; two digits get a little less.</summary>
        public static float FontSize(float diameter, int digits) { return diameter * (digits > 1 ? 0.5f : 0.6f); }
    }

    /// <summary>One thing drawn on the screenshot. Coordinates are overlay pixels.</summary>
    internal sealed class Annotation
    {
        public Tool Tool;
        public List<PointF> Points = new List<PointF>();
        public Color Color;
        public float Width;          // stroke width in pixels
        public LineStyle Style;
        public Effect Effect;
        public float Scale = 1f;     // display scaling it was drawn at; sizes the shadow and outline
        public string Text = "";
        public float FontSize = 16;  // pixels
        public RectangleF TextRect;

        public Annotation Clone()
        {
            return new Annotation
            {
                Tool = Tool, Points = new List<PointF>(Points), Color = Color, Width = Width, Style = Style,
                Effect = Effect, Scale = Scale, Text = Text, FontSize = FontSize, TextRect = TextRect,
            };
        }

        public static List<Annotation> CloneAll(List<Annotation> list)
        {
            var copy = new List<Annotation>(list.Count);
            foreach (Annotation a in list) copy.Add(a.Clone());
            return copy;
        }

        public static float MarkerWidth(float w) { return Math.Max(10f, w * 4f); }

        /// <summary>Thickness of each of the two lines in the double style; the gap between them is the same.</summary>
        public static float DoubleLineWidth(float w) { return Math.Max(1f, w / 2f); }

        /// <summary>Stroke width as drawn (the marker and the double line are wider than their nominal width).</summary>
        public float DrawnWidth
        {
            get
            {
                if (Tool == Tool.Marker) return MarkerWidth(Width);
                if (Tool == Tool.Blur || Tool == Tool.Spotlight || Tool == Tool.Step) return 0f;
                if (Style == LineStyle.Double && LineStyles.AppliesTo(Tool)) return DoubleLineWidth(Width) * 3f;
                return Width;
            }
        }

        public bool IsEmpty
        {
            get
            {
                if (Tool == Tool.Text) return string.IsNullOrWhiteSpace(Text);
                if (Tool == Tool.Pen || Tool == Tool.Marker || Tool == Tool.Step) return Points.Count == 0;
                if (Points.Count != 2) return true;
                if (Tool == Tool.Blur || Tool == Tool.Spotlight)
                    return Math.Abs(Points[1].X - Points[0].X) < Blur.MinimumSide * Scale
                        || Math.Abs(Points[1].Y - Points[0].Y) < Blur.MinimumSide * Scale;
                return Dist(Points[0], Points[1]) < 1f;
            }
        }

        // ---- Drawing ---------------------------------------------------------------------

        public void Draw(Graphics g) { Draw(g, null); }

        /// <summary>Draws the shadow and outline, then the drawing itself.</summary>
        /// <param name="typing">Shown in place of Text while the text is still being typed.</param>
        public void Draw(Graphics g, string typing)
        {
            string text = typing ?? Text;
            DrawEffects(g, text, typing != null);
            DrawPlain(g, Color, text);
        }

        /// <summary>The drawing itself in colour `c`, with no shadow or outline.</summary>
        private void DrawPlain(Graphics g, Color c, string text)
        {
            switch (Tool)
            {
                case Tool.Pen:
                    if (Style == LineStyle.Solid || Points.Count < 2) DrawFreehand(g, c, Width);
                    else StrokeStyled(g, c, FreehandPoints(), false, LineJoin.Round);
                    break;
                case Tool.Marker:
                    DrawFreehand(g, Color.FromArgb(102, c), MarkerWidth(Width));
                    break;
                case Tool.Line:
                    if (Points.Count != 2) break;
                    if (Style == LineStyle.Solid)
                        using (Pen pen = RoundPen(c, Width)) g.DrawLine(pen, Points[0], Points[1]);
                    else
                        StrokeStyled(g, c, new[] { Points[0], Points[1] }, false, LineJoin.Round);
                    break;
                case Tool.Arrow:
                    DrawArrow(g, c);
                    break;
                case Tool.Rectangle:
                {
                    if (Points.Count != 2) break;
                    RectangleF r = Box;
                    if (Style == LineStyle.Solid)
                        using (var pen = new Pen(c, Width) { LineJoin = LineJoin.Miter })
                            g.DrawRectangle(pen, r.X, r.Y, r.Width, r.Height);
                    else
                        StrokeStyled(g, c, new[]
                        {
                            new PointF(r.Left, r.Top), new PointF(r.Right, r.Top),
                            new PointF(r.Right, r.Bottom), new PointF(r.Left, r.Bottom),
                        }, true, LineJoin.Miter);
                    break;
                }
                case Tool.Ellipse:
                    if (Points.Count != 2) break;
                    if (Style == LineStyle.Solid)
                        using (var pen = new Pen(c, Width)) g.DrawEllipse(pen, Box);
                    else
                        StrokeStyled(g, c, LineStyles.EllipsePoints(Box), true, LineJoin.Round);
                    break;
                case Tool.Text:
                    DrawText(g, c, text);
                    break;
                case Tool.Step:
                    DrawStep(g, c);
                    break;
                case Tool.Blur:
                case Tool.Spotlight:
                    // These change the screenshot under them, so the overlay draws them (see DrawBlur, Spotlight.Draw).
                    break;
            }
        }

        // True while the shadow and outline copies are drawn: they follow the disc of a step, not its digit.
        private bool stamping;

        private static readonly StringFormat StepFormat = MakeStepFormat();

        private static StringFormat MakeStepFormat()
        {
            var f = new StringFormat(StringFormat.GenericTypographic);
            f.Alignment = StringAlignment.Center;
            f.LineAlignment = StringAlignment.Center;
            f.FormatFlags |= StringFormatFlags.NoWrap | StringFormatFlags.NoClip;
            return f;
        }

        private void DrawStep(Graphics g, Color c)
        {
            if (Points.Count == 0) return;
            RectangleF disc = Box;
            using (var brush = new SolidBrush(c)) g.FillEllipse(brush, disc);
            if (stamping || string.IsNullOrEmpty(Text)) return;
            TextRenderingHint saved = g.TextRenderingHint;
            g.TextRenderingHint = TextRenderingHint.AntiAlias;
            using (Font font = MakeFont(Steps.FontSize(disc.Width, Text.Length)))
            using (var ink = new SolidBrush(OutlineColor))
                g.DrawString(Text, font, ink, disc, StepFormat);
            g.TextRenderingHint = saved;
        }

        /// <summary>Paints the part of `blurred` (a blurred copy of the whole screenshot, at the
        /// same pixel positions) that falls inside this redact box.</summary>
        public void DrawBlur(Graphics g, Image blurred)
        {
            if (Tool != Tool.Blur || IsEmpty) return;
            RectangleF r = Box;
            GraphicsState state = g.Save();
            g.SetClip(r, CombineMode.Intersect);
            g.InterpolationMode = InterpolationMode.NearestNeighbor;
            Rectangle src = Rectangle.Intersect(Rectangle.Round(RectangleF.Inflate(r, 1f, 1f)), new Rectangle(0, 0, blurred.Width, blurred.Height));
            g.DrawImage(blurred, src, src, GraphicsUnit.Pixel);
            g.Restore(state);
        }

        // ---- Shadow and outline ----------------------------------------------------------

        /// <summary>1 for ordinary drawings, up to 3 for the heaviest lines and biggest text, times the display scaling.</summary>
        public float EffectSize
        {
            get
            {
                float unit = Math.Max(0.5f, Scale);
                float weight = Tool == Tool.Text ? FontSize / 5f : Tool == Tool.Step ? Width : DrawnWidth;
                return Effects.Size(weight / unit) * unit;
            }
        }

        /// <summary>How far the shadow and outline can reach beyond the drawing itself.</summary>
        public float EffectReach
        {
            get { return Effects.AppliesTo(Tool) ? Effects.Reach(Effect, EffectSize) : 0f; }
        }

        /// <summary>Colour of the outline effect: whichever of white and near-black stands out from the drawing.</summary>
        public Color OutlineColor
        {
            get { return Effects.OutlineIsDark(Color.R, Color.G, Color.B) ? Color.FromArgb(255, 20, 20, 23) : Color.White; }
        }

        /// <summary>
        /// The shadow and outline that sit behind the drawing: copies of it in another colour,
        /// each nudged a little, so they follow any shape, line style or text exactly.
        /// </summary>
        private void DrawEffects(Graphics g, string text, bool typing)
        {
            if (Effect == Effect.None || !Effects.AppliesTo(Tool)) return;
            if (!typing && IsEmpty) return;
            float size = EffectSize;
            float radius = Effects.HasOutline(Effect) ? Effects.OutlineRadius(size) : 0f;
            if (Effects.HasShadow(Effect))
                Stamp(g, Color.FromArgb(Effects.ShadowCopyAlpha, 0, 0, 0), text, Effects.ShadowOffsets(size, radius));
            if (Effects.HasOutline(Effect))
                Stamp(g, OutlineColor, text, Effects.OutlineOffsets(radius, Math.Max(0.5f, Scale)));
        }

        private void Stamp(Graphics g, Color c, string text, PointF[] offsets)
        {
            stamping = true;
            try
            {
                foreach (PointF o in offsets)
                {
                    GraphicsState state = g.Save();
                    g.TranslateTransform(o.X, o.Y);
                    DrawPlain(g, c, text);
                    g.Restore(state);
                }
            }
            finally { stamping = false; }
        }

        private static Pen RoundPen(Color c, float w)
        {
            return new Pen(c, w) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round };
        }

        // ---- Line styles -----------------------------------------------------------------

        /// <summary>
        /// Strokes the line through `pts` in this drawing's colour, weight and line style.
        /// Dots are placed one by one so they come out round and evenly spaced.
        /// </summary>
        private void StrokeStyled(Graphics g, Color c, PointF[] pts, bool closed, LineJoin join)
        {
            if (pts == null || pts.Length < 2) return;
            if (Style == LineStyle.Dotted)
            {
                DrawDots(g, c, pts, closed);
                return;
            }
            using (var pen = new Pen(c, Width) { LineJoin = join, StartCap = LineCap.Flat, EndCap = LineCap.Flat })
            using (var path = new GraphicsPath())
            {
                if (Style == LineStyle.Double)
                {
                    // One wide pen split into line, gap, line.
                    pen.Width = DoubleLineWidth(Width) * 3f;
                    pen.CompoundArray = new[] { 0f, 1f / 3f, 2f / 3f, 1f };
                }
                else
                {
                    float[] dashes = LineStyles.Dashes(Style);
                    if (dashes != null)
                    {
                        // Dash lengths are counted in pen widths; very thin lines get dashes as if 2 px wide.
                        float k = Math.Max(Width, 2f) / Math.Max(Width, 0.1f);
                        for (int i = 0; i < dashes.Length; i++) dashes[i] *= k;
                        pen.DashCap = DashCap.Flat;
                        pen.DashPattern = dashes;
                    }
                }
                path.AddLines(pts);
                if (closed) path.CloseFigure();
                g.DrawPath(pen, path);
            }
        }

        private void DrawDots(Graphics g, Color c, PointF[] pts, bool closed)
        {
            float r = Width / 2f;
            using (var brush = new SolidBrush(c))
                foreach (PointF dot in LineStyles.DotCenters(pts, closed, Width))
                    g.FillEllipse(brush, dot.X - r, dot.Y - r, Width, Width);
        }

        /// <summary>The pen stroke's smooth curve as many short straight pieces.</summary>
        private PointF[] FreehandPoints()
        {
            if (Points.Count < 3) return Points.ToArray();
            using (var path = new GraphicsPath())
            {
                path.AddCurve(Points.ToArray(), 0.4f);
                path.Flatten(null, 0.25f);
                return path.PathPoints;
            }
        }

        private void DrawFreehand(Graphics g, Color c, float w)
        {
            if (Points.Count == 0) return;
            if (Points.Count == 1)
            {
                using (var brush = new SolidBrush(c))
                    g.FillEllipse(brush, Points[0].X - w / 2, Points[0].Y - w / 2, w, w);
                return;
            }
            using (Pen pen = RoundPen(c, w))
            using (var path = new GraphicsPath())
            {
                if (Points.Count == 2) path.AddLine(Points[0], Points[1]);
                else path.AddCurve(Points.ToArray(), 0.4f);
                g.DrawPath(pen, path);
            }
        }

        private void DrawArrow(Graphics g, Color c)
        {
            if (Points.Count != 2) return;
            PointF a = Points[0], b = Points[1];
            float length = Dist(a, b);
            if (length < 0.5f) return;
            float dx = (b.X - a.X) / length, dy = (b.Y - a.Y) / length;
            float nx = -dy, ny = dx;
            float head = Math.Min(Math.Max(12f, Width * 4.5f), length);
            float half = head * 0.42f;
            var basePoint = new PointF(b.X - dx * head, b.Y - dy * head);

            if (length > head)
            {
                var shaftEnd = new PointF(basePoint.X + dx, basePoint.Y + dy);
                if (Style == LineStyle.Solid)
                    using (var pen = new Pen(c, Width) { StartCap = LineCap.Round, EndCap = LineCap.Flat })
                        g.DrawLine(pen, a, shaftEnd);
                else
                    StrokeStyled(g, c, new[] { a, shaftEnd }, false, LineJoin.Round);
            }

            using (var brush = new SolidBrush(c))
                g.FillPolygon(brush, new[]
                {
                    b,
                    new PointF(basePoint.X + nx * half, basePoint.Y + ny * half),
                    new PointF(basePoint.X - nx * half, basePoint.Y - ny * half),
                });
        }

        // ---- Text ------------------------------------------------------------------------

        private static readonly StringFormat TextFormat = MakeTextFormat();
        private static readonly Bitmap MeasureBitmap = new Bitmap(1, 1);
        private static readonly Graphics MeasureGraphics = MakeMeasureGraphics();

        private static StringFormat MakeTextFormat()
        {
            var f = new StringFormat(StringFormat.GenericTypographic);
            f.FormatFlags |= StringFormatFlags.MeasureTrailingSpaces;
            f.FormatFlags &= ~StringFormatFlags.LineLimit;
            f.Trimming = StringTrimming.None;
            return f;
        }

        private static Graphics MakeMeasureGraphics()
        {
            Graphics g = Graphics.FromImage(MeasureBitmap);
            g.TextRenderingHint = TextRenderingHint.AntiAlias;
            g.PageUnit = GraphicsUnit.Pixel;
            return g;
        }

        public static Font MakeFont(float pixels)
        {
            return new Font("Segoe UI", Math.Max(4f, pixels), FontStyle.Bold, GraphicsUnit.Pixel);
        }

        /// <summary>Size of `text` at this annotation's font size when wrapped to `maxWidth`.</summary>
        public SizeF Measure(string text, float maxWidth)
        {
            using (Font font = MakeFont(FontSize))
            {
                string s = string.IsNullOrEmpty(text) ? " " : text;
                if (s.EndsWith("\n")) s += " ";
                SizeF size = MeasureGraphics.MeasureString(s, font, new SizeF(maxWidth, 100000f), TextFormat);
                return new SizeF((float)Math.Ceiling(size.Width) + 2f, (float)Math.Ceiling(size.Height) + 2f);
            }
        }

        private void DrawText(Graphics g, Color c, string text)
        {
            if (string.IsNullOrEmpty(text)) return;
            TextRenderingHint saved = g.TextRenderingHint;
            g.TextRenderingHint = TextRenderingHint.AntiAlias;
            using (Font font = MakeFont(FontSize))
            using (var brush = new SolidBrush(c))
            {
                // A little slack so rounding never pushes the last word onto a new line.
                var layout = new RectangleF(TextRect.X, TextRect.Y, TextRect.Width + 2f, TextRect.Height + FontSize);
                g.DrawString(text, font, brush, layout, TextFormat);
            }
            g.TextRenderingHint = saved;
        }

        // ---- Selecting, moving and resizing ----------------------------------------------

        /// <summary>Geometric bounding box, ignoring stroke width.</summary>
        public RectangleF Box
        {
            get
            {
                if (Tool == Tool.Text) return TextRect;
                if (Points.Count == 0) return RectangleF.Empty;
                if (Tool == Tool.Step)
                {
                    float d = Steps.Diameter(Width, Scale);
                    return new RectangleF(Points[0].X - d / 2f, Points[0].Y - d / 2f, d, d);
                }
                float minX = Points[0].X, maxX = minX, minY = Points[0].Y, maxY = minY;
                foreach (PointF p in Points)
                {
                    minX = Math.Min(minX, p.X); maxX = Math.Max(maxX, p.X);
                    minY = Math.Min(minY, p.Y); maxY = Math.Max(maxY, p.Y);
                }
                return RectangleF.FromLTRB(minX, minY, maxX, maxY);
            }
        }

        public bool HitTest(PointF p, float minTolerance)
        {
            float tol = Math.Max(minTolerance, DrawnWidth / 2f + 3f);
            RectangleF r = Box;
            switch (Tool)
            {
                case Tool.Text:
                    return RectangleF.Inflate(TextRect, 3f, 3f).Contains(p);
                case Tool.Step:
                    return Points.Count > 0 && Dist(p, Points[0]) <= r.Width / 2f + minTolerance * 0.5f;
                case Tool.Blur:
                case Tool.Spotlight:
                    // The whole box is solid, so a click anywhere in it picks it up.
                    return RectangleF.Inflate(r, minTolerance * 0.7f, minTolerance * 0.7f).Contains(p);
                case Tool.Rectangle:
                {
                    // Only the outline is clickable, so a big box doesn't block what's inside it.
                    if (!RectangleF.Inflate(r, tol, tol).Contains(p)) return false;
                    RectangleF inner = RectangleF.Inflate(r, -tol, -tol);
                    return inner.Width <= 0 || inner.Height <= 0 || !inner.Contains(p);
                }
                case Tool.Ellipse:
                {
                    float rx = r.Width / 2f, ry = r.Height / 2f;
                    if (rx <= 0.5f || ry <= 0.5f) return RectangleF.Inflate(r, tol, tol).Contains(p);
                    float cx = r.X + rx, cy = r.Y + ry;
                    double d = Math.Sqrt(Math.Pow((p.X - cx) / rx, 2) + Math.Pow((p.Y - cy) / ry, 2));
                    return Math.Abs(d - 1.0) * Math.Min(rx, ry) <= tol;
                }
                default:
                    if (Points.Count == 0) return false;
                    if (Points.Count == 1) return Dist(p, Points[0]) <= tol;
                    for (int i = 1; i < Points.Count; i++)
                        if (DistToSegment(p, Points[i - 1], Points[i]) <= tol) return true;
                    return false;
            }
        }

        public void Translate(float dx, float dy)
        {
            for (int i = 0; i < Points.Count; i++) Points[i] = new PointF(Points[i].X + dx, Points[i].Y + dy);
            TextRect.Offset(dx, dy);
        }

        /// <summary>Stretch the points so that `from` maps onto `to`.</summary>
        public void Remap(RectangleF from, RectangleF to)
        {
            bool wide = from.Width > 0.5f, tall = from.Height > 0.5f;
            float sx = wide ? to.Width / from.Width : 1f;
            float sy = tall ? to.Height / from.Height : 1f;
            float shiftX = (to.X + to.Width / 2f) - (from.X + from.Width / 2f);
            float shiftY = (to.Y + to.Height / 2f) - (from.Y + from.Height / 2f);
            for (int i = 0; i < Points.Count; i++)
            {
                PointF p = Points[i];
                Points[i] = new PointF(wide ? to.X + (p.X - from.X) * sx : p.X + shiftX,
                                       tall ? to.Y + (p.Y - from.Y) * sy : p.Y + shiftY);
            }
        }

        public static float Dist(PointF a, PointF b)
        {
            float dx = b.X - a.X, dy = b.Y - a.Y;
            return (float)Math.Sqrt(dx * dx + dy * dy);
        }

        public static float DistToSegment(PointF p, PointF a, PointF b)
        {
            float dx = b.X - a.X, dy = b.Y - a.Y;
            float len2 = dx * dx + dy * dy;
            if (len2 <= 0) return Dist(p, a);
            float t = Math.Min(1f, Math.Max(0f, ((p.X - a.X) * dx + (p.Y - a.Y) * dy) / len2));
            return Dist(p, new PointF(a.X + t * dx, a.Y + t * dy));
        }
    }
}
