// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;

namespace FastGrab
{
    /// <summary>Toolbar icons, drawn as vectors so they stay sharp at any display scaling.</summary>
    internal static class Glyphs
    {
        public static GraphicsPath RoundedRect(RectangleF r, float radius)
        {
            float d = Math.Max(0.1f, Math.Min(radius * 2f, Math.Min(r.Width, r.Height)));
            var path = new GraphicsPath();
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        /// <param name="box">Square the icon is drawn inside.</param>
        public static void Draw(Graphics g, string id, RectangleF box, Color fg, Color swatch)
        {
            float u = box.Width / 20f; // design grid: 20 x 20
            Func<float, float, PointF> P = (x, y) => new PointF(box.X + x * u, box.Y + y * u);
            float w = Math.Max(1.2f, 1.6f * u);

            using (var pen = new Pen(fg, w) { StartCap = LineCap.Round, EndCap = LineCap.Round, LineJoin = LineJoin.Round })
            using (var brush = new SolidBrush(fg))
            {
                switch (id)
                {
                    case "pointer":
                        g.FillPolygon(brush, new[] { P(5.5f, 3), P(5.5f, 16), P(8.8f, 12.9f), P(11, 17.5f), P(13, 16.5f), P(10.8f, 12), P(15, 12) });
                        break;
                    case "pen":
                        g.DrawBezier(pen, P(3.5f, 14), P(7, 3), P(11, 18), P(16.5f, 6));
                        break;
                    case "line":
                        g.DrawLine(pen, P(4.5f, 15.5f), P(15.5f, 4.5f));
                        break;
                    case "arrow":
                        g.DrawLine(pen, P(4.5f, 15.5f), P(13, 7));
                        g.FillPolygon(brush, new[] { P(16, 4), P(15, 10.5f), P(9.5f, 5) });
                        break;
                    case "ellipse":
                        g.DrawEllipse(pen, box.X + 3.5f * u, box.Y + 4.5f * u, 13 * u, 11 * u);
                        break;
                    case "rectangle":
                        g.DrawRectangle(pen, box.X + 3.5f * u, box.Y + 5 * u, 13 * u, 10 * u);
                        break;
                    case "marker":
                        using (var thick = new Pen(Color.FromArgb(150, fg), 5.5f * u) { StartCap = LineCap.Round, EndCap = LineCap.Round })
                            g.DrawLine(thick, P(5.5f, 9), P(14.5f, 9));
                        g.DrawLine(pen, P(4, 15.5f), P(16, 15.5f));
                        break;
                    case "text":
                        g.DrawLine(pen, P(5, 5), P(15, 5));
                        g.DrawLine(pen, P(10, 5), P(10, 15.5f));
                        break;
                    case "step":
                        // A 1 in a circle.
                        g.DrawEllipse(pen, box.X + 3.5f * u, box.Y + 3.5f * u, 13 * u, 13 * u);
                        g.DrawLines(pen, new[] { P(8.6f, 8.2f), P(10.3f, 6.8f), P(10.3f, 13.4f) });
                        break;
                    case "spotlight":
                        // A frame with a solid box in the middle: the part that stays lit.
                        using (GraphicsPath outer = RoundedRect(new RectangleF(box.X + 2.5f * u, box.Y + 4.5f * u, 15 * u, 11 * u), 1.8f * u))
                            g.DrawPath(pen, outer);
                        g.FillRectangle(brush, box.X + 6 * u, box.Y + 7.5f * u, 8 * u, 5 * u);
                        break;
                    case "blur":
                        // An eye with a slash through it.
                        using (var eye = new GraphicsPath())
                        {
                            eye.AddBezier(P(2.5f, 10), P(6, 4.5f), P(14, 4.5f), P(17.5f, 10));
                            eye.AddBezier(P(17.5f, 10), P(14, 15.5f), P(6, 15.5f), P(2.5f, 10));
                            g.DrawPath(pen, eye);
                        }
                        g.DrawEllipse(pen, box.X + 7.6f * u, box.Y + 7.6f * u, 4.8f * u, 4.8f * u);
                        g.DrawLine(pen, P(4, 16), P(16, 4));
                        break;
                    case "color":
                        using (GraphicsPath path = RoundedRect(new RectangleF(box.X + 4 * u, box.Y + 4 * u, 12 * u, 12 * u), 2.5f * u))
                        using (var fill = new SolidBrush(swatch))
                        using (var edge = new Pen(Color.FromArgb(110, 0, 0, 0), Math.Max(1f, u)))
                        {
                            g.FillPath(fill, path);
                            g.DrawPath(edge, path);
                        }
                        break;
                    case "style":
                        // A solid, a dashed and a dotted line.
                        g.DrawLine(pen, P(4.3f, 5.5f), P(15.7f, 5.5f));
                        using (var flat = new Pen(fg, w))
                        {
                            g.DrawLine(flat, P(3.5f, 10), P(6.9f, 10));
                            g.DrawLine(flat, P(8.3f, 10), P(11.7f, 10));
                            g.DrawLine(flat, P(13.1f, 10), P(16.5f, 10));
                        }
                        for (int i = 0; i < 5; i++)
                            g.FillEllipse(brush, box.X + (4.3f + i * 2.85f) * u - w / 2f, box.Y + 14.5f * u - w / 2f, w, w);
                        break;
                    case "effect":
                        // A square with its shadow showing behind it.
                        using (GraphicsPath back = RoundedRect(new RectangleF(box.X + 7.5f * u, box.Y + 7.5f * u, 10 * u, 10 * u), 2.2f * u))
                        using (var shade = new SolidBrush(Color.FromArgb(105, fg)))
                            g.FillPath(shade, back);
                        using (GraphicsPath front = RoundedRect(new RectangleF(box.X + 2.5f * u, box.Y + 2.5f * u, 10 * u, 10 * u), 2.2f * u))
                            g.FillPath(brush, front);
                        break;
                    case "undo":
                        g.DrawArc(pen, box.X + 5 * u, box.Y + 6.5f * u, 10 * u, 9 * u, 200, 250);
                        g.FillPolygon(brush, new[] { P(2.5f, 8.2f), P(8.4f, 6.2f), P(6.6f, 11.6f) });
                        break;
                    case "print":
                        g.DrawLines(pen, new[] { P(6.5f, 7.5f), P(6.5f, 3.5f), P(13.5f, 3.5f), P(13.5f, 7.5f) });
                        using (GraphicsPath body = RoundedRect(new RectangleF(box.X + 3.5f * u, box.Y + 7.5f * u, 13 * u, 6.5f * u), 1.6f * u))
                            g.DrawPath(pen, body);
                        using (var clear = new SolidBrush(Color.FromArgb(255, 246, 246, 248)))
                            g.FillRectangle(clear, box.X + 6.5f * u, box.Y + 11.5f * u, 7 * u, 5 * u);
                        g.DrawRectangle(pen, box.X + 6.5f * u, box.Y + 11.5f * u, 7 * u, 5 * u);
                        break;
                    case "copy":
                        using (GraphicsPath back = RoundedRect(new RectangleF(box.X + 7.5f * u, box.Y + 3.5f * u, 8.5f * u, 10 * u), 1.6f * u))
                        using (GraphicsPath front = RoundedRect(new RectangleF(box.X + 4 * u, box.Y + 6.5f * u, 8.5f * u, 10 * u), 1.6f * u))
                        {
                            g.DrawPath(pen, back);
                            using (var clear = new SolidBrush(Color.FromArgb(255, 246, 246, 248))) g.FillPath(clear, front);
                            g.DrawPath(pen, front);
                        }
                        break;
                    case "save":
                        g.DrawLine(pen, P(10, 3.5f), P(10, 12));
                        g.DrawLines(pen, new[] { P(6.3f, 8.6f), P(10, 12.3f), P(13.7f, 8.6f) });
                        g.DrawLines(pen, new[] { P(4, 12.5f), P(4, 16), P(16, 16), P(16, 12.5f) });
                        break;
                    case "close":
                        g.DrawLine(pen, P(5.5f, 5.5f), P(14.5f, 14.5f));
                        g.DrawLine(pen, P(14.5f, 5.5f), P(5.5f, 14.5f));
                        break;
                }
            }
        }

        /// <summary>A short sample of a line style for the menu, drawn with the same code as the drawings.</summary>
        public static Bitmap StyleImage(LineStyle style, Size size, float scale)
        {
            var bmp = new Bitmap(Math.Max(8, size.Width), Math.Max(4, size.Height));
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                float y = bmp.Height / 2f, pad = 3f * scale;
                var sample = new Annotation { Tool = Tool.Line, Color = Color.FromArgb(30, 30, 34), Width = 2f * scale, Style = style };
                sample.Points.Add(new PointF(pad, y));
                sample.Points.Add(new PointF(bmp.Width - pad, y));
                sample.Draw(g);
            }
            return bmp;
        }

        /// <summary>
        /// A word and a short line in `color` with `effect` for the menu, on a grey chip so that both
        /// a white outline and a dark shadow show up.
        /// </summary>
        public static Bitmap EffectImage(Effect effect, Color color, Size size, float scale)
        {
            var bmp = new Bitmap(Math.Max(16, size.Width), Math.Max(8, size.Height));
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath chip = RoundedRect(new RectangleF(0.5f, 0.5f, bmp.Width - 1f, bmp.Height - 1f), 4f * scale))
                using (var back = new SolidBrush(Color.FromArgb(143, 145, 153)))
                    g.FillPath(back, chip);

                var word = new Annotation { Tool = Tool.Text, Color = color, Width = 2f * scale, FontSize = 13f * scale, Text = "Abc", Effect = effect, Scale = scale };
                SizeF wordSize = word.Measure(word.Text, 1000f);
                word.TextRect = new RectangleF(6f * scale, (bmp.Height - wordSize.Height) / 2f, wordSize.Width, wordSize.Height);
                word.Draw(g);

                float y = bmp.Height / 2f;
                var line = new Annotation { Tool = Tool.Line, Color = color, Width = 2.5f * scale, Effect = effect, Scale = scale };
                line.Points.Add(new PointF(Math.Max(42f * scale, word.TextRect.Right + 6f * scale), y));
                line.Points.Add(new PointF(bmp.Width - 8f * scale, y));
                line.Draw(g);
            }
            return bmp;
        }

        public static Bitmap SwatchImage(Color c, int side)
        {
            var bmp = new Bitmap(side, side);
            using (Graphics g = Graphics.FromImage(bmp))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                Draw(g, "color", new RectangleF(-side * 0.2f, -side * 0.2f, side * 1.4f, side * 1.4f), Color.Black, c);
            }
            return bmp;
        }
    }
}
