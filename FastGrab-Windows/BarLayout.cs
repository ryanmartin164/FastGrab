// FastGrab for Windows
// Where the toolbars and the size pill go round the selection frame, and which part of the
// frame is under the pointer. Plain arithmetic with no drawing in it, so it can be run and
// checked on any machine. It mirrors the Mac version's layout (OverlayView.swift), with the
// one difference that here y grows downward.

using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;

namespace FastGrab
{
    /// <summary>A side of the selection frame that a toolbar can be docked to.</summary>
    internal enum DockEdge { Right, Left, Top, Bottom }

    /// <summary>
    /// Where a toolbar sits: docked to the middle of one side of the frame (it follows the frame),
    /// or floating at a fixed spot. A floating spot is the bar's centre as a fraction of the
    /// monitor, so it lands in the same place on a monitor of another size.
    /// </summary>
    internal sealed class BarPlacement
    {
        public bool Floating;
        public DockEdge Edge;
        public float X, Y;
        public bool FloatVertical;

        /// <summary>Bars on the left and right run top to bottom; bars above and below run left to right.</summary>
        public bool Vertical
        {
            get { return Floating ? FloatVertical : (Edge == DockEdge.Left || Edge == DockEdge.Right); }
        }

        public static BarPlacement Docked(DockEdge edge) { return new BarPlacement { Edge = edge }; }

        public static BarPlacement Float(float x, float y, bool vertical)
        {
            return new BarPlacement { Floating = true, X = Math.Min(1f, Math.Max(0f, x)), Y = Math.Min(1f, Math.Max(0f, y)), FloatVertical = vertical };
        }

        public BarPlacement Clone() { return (BarPlacement)MemberwiseClone(); }

        public string Stored()
        {
            if (!Floating) return Edge.ToString().ToLowerInvariant();
            return "float:" + X.ToString("0.0000", CultureInfo.InvariantCulture) + "," +
                   Y.ToString("0.0000", CultureInfo.InvariantCulture) + "," + (FloatVertical ? "v" : "h");
        }

        public static BarPlacement Parse(string text, BarPlacement fallback)
        {
            if (string.IsNullOrEmpty(text)) return fallback.Clone();
            foreach (DockEdge e in new[] { DockEdge.Right, DockEdge.Left, DockEdge.Top, DockEdge.Bottom })
                if (string.Equals(text, e.ToString(), StringComparison.OrdinalIgnoreCase)) return Docked(e);
            if (!text.StartsWith("float:", StringComparison.OrdinalIgnoreCase)) return fallback.Clone();
            string[] parts = text.Substring(6).Split(',');
            float x, y;
            if (parts.Length != 3 ||
                !float.TryParse(parts[0], NumberStyles.Float, CultureInfo.InvariantCulture, out x) ||
                !float.TryParse(parts[1], NumberStyles.Float, CultureInfo.InvariantCulture, out y) ||
                x < 0f || x > 1f || y < 0f || y > 1f) return fallback.Clone();
            return Float(x, y, parts[2] == "v");
        }

        public static string MenuTitle(DockEdge edge)
        {
            switch (edge)
            {
                case DockEdge.Right: return "Dock on the right of the frame";
                case DockEdge.Left: return "Dock on the left of the frame";
                case DockEdge.Top: return "Dock above the frame";
                default: return "Dock below the frame";
            }
        }
    }

    internal static class BarLayout
    {
        /// <summary>Slides a rectangle back inside <paramref name="area"/>, two pixels clear of its edges.</summary>
        public static Rectangle KeepOn(Rectangle r, Rectangle area)
        {
            int x = Math.Min(Math.Max(r.X, area.Left + 2), Math.Max(area.Left + 2, area.Right - r.Width - 2));
            int y = Math.Min(Math.Max(r.Y, area.Top + 2), Math.Max(area.Top + 2, area.Bottom - r.Height - 2));
            return new Rectangle(x, y, r.Width, r.Height);
        }

        private static int Taken(Dictionary<string, int> used, string spot)
        {
            int v;
            return used.TryGetValue(spot, out v) ? v : 0;
        }

        private static Rectangle Attempt(Size size, DockEdge edge, Rectangle sel, Rectangle area, int gap, int extra, out string spot)
        {
            if (edge == DockEdge.Left || edge == DockEdge.Right)
            {
                int y = sel.Top + (sel.Height - size.Height) / 2;
                int right = sel.Right + gap + extra, left = sel.Left - gap - size.Width - extra;
                bool fitsRight = right + size.Width <= area.Right, fitsLeft = left >= area.Left;
                bool wantRight = edge == DockEdge.Right;
                int x;
                if (wantRight ? fitsRight : fitsLeft) { x = wantRight ? right : left; spot = wantRight ? "right" : "left"; }
                else if (wantRight ? fitsLeft : fitsRight) { x = wantRight ? left : right; spot = wantRight ? "left" : "right"; }
                else { x = wantRight ? sel.Right - gap - size.Width - extra : sel.Left + gap + extra; spot = wantRight ? "right-in" : "left-in"; }
                return new Rectangle(x, y, size.Width, size.Height);
            }
            else
            {
                int x = sel.Left + (sel.Width - size.Width) / 2;
                int above = sel.Top - gap - size.Height - extra, below = sel.Bottom + gap + extra;
                bool fitsAbove = above >= area.Top, fitsBelow = below + size.Height <= area.Bottom;
                bool wantTop = edge == DockEdge.Top;
                int y;
                if (wantTop ? fitsAbove : fitsBelow) { y = wantTop ? above : below; spot = wantTop ? "top" : "bottom"; }
                else if (wantTop ? fitsBelow : fitsAbove) { y = wantTop ? below : above; spot = wantTop ? "bottom" : "top"; }
                else { y = wantTop ? sel.Top + gap + extra : sel.Bottom - gap - size.Height - extra; spot = wantTop ? "top-in" : "bottom-in"; }
                return new Rectangle(x, y, size.Width, size.Height);
            }
        }

        /// <summary>
        /// Where a bar docked to <paramref name="edge"/> goes: centred on that side of the frame, just
        /// outside it. With no room there it goes outside the opposite side, and failing that inside
        /// its own side. <paramref name="used"/> holds the room already taken at each spot, so two bars
        /// on one side sit side by side; <paramref name="others"/> are things it must not cover.
        /// </summary>
        public static Rectangle Docked(Size size, DockEdge edge, Rectangle sel, Rectangle area, int gap,
                                       Dictionary<string, int> used, List<Rectangle> others)
        {
            // The room taken depends on the spot, and the spot on the room taken; settle in a few rounds.
            string spot;
            Rectangle found = Attempt(size, edge, sel, area, gap, 0, out spot);
            for (int i = 0; i < 3; i++)
            {
                string nextSpot;
                Rectangle next = Attempt(size, edge, sel, area, gap, Taken(used, spot), out nextSpot);
                bool settled = nextSpot == spot;
                found = next;
                spot = nextSpot;
                if (settled) break;
            }
            bool vertical = edge == DockEdge.Left || edge == DockEdge.Right;
            used[spot] = Taken(used, spot) + (vertical ? size.Width : size.Height) + gap;

            Rectangle r = KeepOn(found, area);
            Rectangle inner = Rectangle.Inflate(area, -2, -2);
            // A bar on a neighbouring side can reach round the corner of a small frame. Move clear of it, the shortest way.
            foreach (Rectangle o in others)
            {
                if (!r.IntersectsWith(Rectangle.Inflate(o, gap / 2, gap / 2))) continue;
                var choices = new[]
                {
                    new Rectangle(r.X, o.Bottom + gap, r.Width, r.Height),
                    new Rectangle(r.X, o.Top - gap - r.Height, r.Width, r.Height),
                    new Rectangle(o.Right + gap, r.Y, r.Width, r.Height),
                    new Rectangle(o.Left - gap - r.Width, r.Y, r.Width, r.Height),
                };
                bool any = false;
                double best = 0;
                Rectangle pick = r;
                foreach (Rectangle c in choices)
                {
                    if (!inner.Contains(c)) continue;
                    double d = Math.Sqrt(Math.Pow(c.X - r.X, 2) + Math.Pow(c.Y - r.Y, 2));
                    if (!any || d < best) { any = true; best = d; pick = c; }
                }
                r = pick;
            }
            return r;
        }

        /// <summary>
        /// The size pill: centred above the frame, or just inside its top when there is no room above.
        /// </summary>
        public static Rectangle Pill(Size size, Rectangle sel, Rectangle area, int gap, out bool outside)
        {
            int x = sel.Left + (sel.Width - size.Width) / 2, y = sel.Top - size.Height - gap;
            outside = y >= area.Top;
            if (!outside) y = sel.Top + gap;
            x = Math.Min(Math.Max(x, area.Left + 2), Math.Max(area.Left + 2, area.Right - size.Width - 2));
            return new Rectangle(x, y, size.Width, size.Height);
        }

        /// <summary>A floating bar's rectangle from its stored centre.</summary>
        public static Rectangle Floating(Size size, float x, float y, Rectangle area)
        {
            int cx = area.Left + (int)Math.Round(x * area.Width), cy = area.Top + (int)Math.Round(y * area.Height);
            return KeepOn(new Rectangle(cx - size.Width / 2, cy - size.Height / 2, size.Width, size.Height), area);
        }

        /// <summary>The stored centre for a floating bar that is at <paramref name="r"/>.</summary>
        public static PointF Fraction(Rectangle r, Rectangle area)
        {
            return new PointF((r.Left + r.Width / 2f - area.Left) / Math.Max(1, area.Width),
                              (r.Top + r.Height / 2f - area.Top) / Math.Max(1, area.Height));
        }

        /// <summary>The side of the frame the pointer is close enough to for a dragged bar to dock there.</summary>
        public static bool DockEdgeNear(Point p, Rectangle sel, int reach, out DockEdge edge)
        {
            edge = DockEdge.Right;
            if (!Rectangle.Inflate(sel, reach, reach).Contains(p)) return false;
            int best = Math.Abs(p.X - sel.Right);
            int d = Math.Abs(p.X - sel.Left);
            if (d < best) { best = d; edge = DockEdge.Left; }
            d = Math.Abs(p.Y - sel.Top);
            if (d < best) { best = d; edge = DockEdge.Top; }
            d = Math.Abs(p.Y - sel.Bottom);
            if (d < best) { best = d; edge = DockEdge.Bottom; }
            return best <= reach;
        }

        /// <summary>
        /// Which side of the frame is under <paramref name="p"/>, anywhere along its length:
        /// 0 top, 1 right, 2 bottom, 3 left, or -1 for none. A side lying on the edge of the
        /// screen has a wider band just inside it (<paramref name="edgeBand"/>), so a frame that
        /// fills the whole screen can still be grabbed and pulled in.
        /// </summary>
        public static int FrameSideAt(Point p, Rectangle sel, Rectangle canvas, Rectangle area, int outside, int band, int edgeBand)
        {
            bool topOnEdge = sel.Top <= canvas.Top || sel.Top == area.Top;
            bool bottomOnEdge = sel.Bottom >= canvas.Bottom || sel.Bottom == area.Bottom;
            bool leftOnEdge = sel.Left <= canvas.Left || sel.Left == area.Left;
            bool rightOnEdge = sel.Right >= canvas.Right || sel.Right == area.Right;
            if (p.X >= sel.Left - outside && p.X <= sel.Right + outside)
            {
                if (p.Y >= sel.Top - outside && p.Y <= sel.Top + (topOnEdge ? edgeBand : band)) return 0;
                if (p.Y <= sel.Bottom + outside && p.Y >= sel.Bottom - (bottomOnEdge ? edgeBand : band)) return 2;
            }
            if (p.Y >= sel.Top - outside && p.Y <= sel.Bottom + outside)
            {
                if (p.X <= sel.Right + outside && p.X >= sel.Right - (rightOnEdge ? edgeBand : band)) return 1;
                if (p.X >= sel.Left - outside && p.X <= sel.Left + (leftOnEdge ? edgeBand : band)) return 3;
            }
            return -1;
        }
    }
}
