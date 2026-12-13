// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Collections.Generic;
using System.Drawing;

namespace FastGrab
{
    /// <summary>How a drawing's outline is stroked. Weight is separate: it follows the mouse wheel.</summary>
    internal enum LineStyle { Solid, Dotted, Dashed, LongDash, DashDot, DashDotDot, Double }

    internal static class LineStyles
    {
        public static readonly LineStyle[] All =
        {
            LineStyle.Solid, LineStyle.Dotted, LineStyle.Dashed, LineStyle.LongDash,
            LineStyle.DashDot, LineStyle.DashDotDot, LineStyle.Double,
        };

        public static string Title(LineStyle s)
        {
            switch (s)
            {
                case LineStyle.Dotted: return "Dotted";
                case LineStyle.Dashed: return "Dashed";
                case LineStyle.LongDash: return "Long dash";
                case LineStyle.DashDot: return "Dash dot";
                case LineStyle.DashDotDot: return "Dash dot dot";
                case LineStyle.Double: return "Double";
                default: return "Solid";
            }
        }

        /// <summary>Dash and gap lengths in multiples of the line width; null for the styles that aren't plain dashes.</summary>
        public static float[] Dashes(LineStyle s)
        {
            switch (s)
            {
                case LineStyle.Dashed: return new[] { 3f, 2f };
                case LineStyle.LongDash: return new[] { 6f, 3f };
                case LineStyle.DashDot: return new[] { 4f, 2f, 1f, 2f };
                case LineStyle.DashDotDot: return new[] { 4f, 2f, 1f, 2f, 1f, 2f };
                default: return null;
            }
        }

        /// <summary>The marker and text have no outline to restyle.</summary>
        public static bool AppliesTo(Tool t) { return t != Tool.Marker && t != Tool.Text && t != Tool.Blur && t != Tool.Step && t != Tool.Spotlight; }

        public static LineStyle Parse(string name)
        {
            foreach (LineStyle s in All)
                if (string.Equals(s.ToString(), name, StringComparison.OrdinalIgnoreCase)) return s;
            return LineStyle.Solid;
        }

        /// <summary>
        /// Where the dots of a dotted line go along the line through `pts`: evenly spaced, all the
        /// way round a closed shape, or with one on each end of an open line.
        /// </summary>
        public static List<PointF> DotCenters(PointF[] pts, bool closed, float width)
        {
            var dots = new List<PointF>();
            if (pts == null || pts.Length < 2) return dots;
            int segments = closed ? pts.Length : pts.Length - 1;
            float total = 0f;
            for (int i = 0; i < segments; i++) total += Dist(pts[i], pts[(i + 1) % pts.Length]);
            if (total < 0.5f) return dots;

            float gap = Math.Max(width * 2f, 3f);
            int spaces = Math.Max(1, (int)Math.Round(total / gap));
            gap = total / spaces;
            int count = closed ? spaces : spaces + 1;

            int seg = 0;
            float segStart = 0f, segLength = Dist(pts[0], pts[1]);
            for (int n = 0; n < count; n++)
            {
                float at = n * gap;
                while (seg < segments - 1 && at > segStart + segLength)
                {
                    segStart += segLength;
                    seg++;
                    segLength = Dist(pts[seg], pts[(seg + 1) % pts.Length]);
                }
                PointF a = pts[seg], b = pts[(seg + 1) % pts.Length];
                float t = segLength > 0f ? Math.Min(1f, Math.Max(0f, (at - segStart) / segLength)) : 0f;
                dots.Add(new PointF(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t));
            }
            return dots;
        }

        /// <summary>An ellipse as many short straight pieces.</summary>
        public static PointF[] EllipsePoints(RectangleF r)
        {
            float rx = r.Width / 2f, ry = r.Height / 2f, cx = r.X + rx, cy = r.Y + ry;
            int n = Math.Min(720, Math.Max(48, (int)(Math.Max(rx, ry) * 1.5f)));
            var pts = new PointF[n];
            for (int i = 0; i < n; i++)
            {
                double a = 2.0 * Math.PI * i / n;
                pts[i] = new PointF(cx + rx * (float)Math.Cos(a), cy + ry * (float)Math.Sin(a));
            }
            return pts;
        }

        private static float Dist(PointF a, PointF b)
        {
            float dx = b.X - a.X, dy = b.Y - a.Y;
            return (float)Math.Sqrt(dx * dx + dy * dy);
        }
    }

    internal static class PrintLayout
    {
        /// <summary>
        /// Where a picture goes on a printed page: inside the margins and the part of the sheet the
        /// printer can reach, centred, as large as fits without stretching.
        /// </summary>
        public static RectangleF Fit(SizeF image, RectangleF insideMargins, RectangleF reachable)
        {
            RectangleF area = insideMargins;
            RectangleF both = RectangleF.Intersect(insideMargins, reachable);
            if (both.Width > 1f && both.Height > 1f) area = both;
            if (image.Width <= 0f || image.Height <= 0f || area.Width <= 0f || area.Height <= 0f) return RectangleF.Empty;
            float k = Math.Min(area.Width / image.Width, area.Height / image.Height);
            float w = image.Width * k, h = image.Height * k;
            return new RectangleF(area.X + (area.Width - w) / 2f, area.Y + (area.Height - h) / 2f, w, h);
        }
    }
}
