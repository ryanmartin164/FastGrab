// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;
using System.Drawing;

namespace FastGrab
{
    /// <summary>A finish that lifts a drawing off a busy screenshot.</summary>
    internal enum Effect { None, Shadow, Outline, Both }

    /// <summary>
    /// Where the copies of a drawing go that make up its shadow and outline. The Mac version uses
    /// the same numbers, so both look alike. Nothing here draws, so it can be checked on any machine.
    /// </summary>
    internal static class Effects
    {
        public static readonly Effect[] All = { Effect.None, Effect.Shadow, Effect.Outline, Effect.Both };

        public static string Title(Effect e)
        {
            switch (e)
            {
                case Effect.Shadow: return "Shadow";
                case Effect.Outline: return "Outline";
                case Effect.Both: return "Shadow and outline";
                default: return "No effect";
            }
        }

        public static bool HasShadow(Effect e) { return e == Effect.Shadow || e == Effect.Both; }
        public static bool HasOutline(Effect e) { return e == Effect.Outline || e == Effect.Both; }

        /// <summary>The marker is see-through on purpose, so it gets no shadow or outline.</summary>
        public static bool AppliesTo(Tool t) { return t != Tool.Marker && t != Tool.Blur && t != Tool.Spotlight; }

        public static Effect Parse(string name)
        {
            foreach (Effect e in All)
                if (string.Equals(e.ToString(), name, StringComparison.OrdinalIgnoreCase)) return e;
            return Effect.None;
        }

        /// <summary>1 for ordinary lines and text, growing to 3 for the heaviest, so the effect keeps pace.</summary>
        public static float Size(float weight) { return Math.Min(3f, Math.Max(1f, 0.75f + weight / 12f)); }

        /// <summary>How far the outline stands out from the drawing.</summary>
        public static float OutlineRadius(float size) { return 1.5f * size; }

        /// <summary>A ring of copies around the drawing; filled in, they read as one even outline.</summary>
        /// <param name="unit">One logical pixel: the display scaling the drawing was made at.</param>
        public static PointF[] OutlineOffsets(float radius, float unit)
        {
            int count = radius <= 2f * unit ? 8 : 12;
            var offsets = new PointF[count];
            for (int i = 0; i < count; i++)
            {
                double angle = 2.0 * Math.PI * i / count;
                offsets[i] = new PointF((float)(Math.Cos(angle) * radius), (float)(Math.Sin(angle) * radius));
            }
            return offsets;
        }

        /// <summary>
        /// Nine faint copies, down and to the right: one in the middle and a ring round it, which
        /// gives the shadow its soft edge. `extra` pushes it clear of an outline.
        /// </summary>
        public static PointF[] ShadowOffsets(float size, float extra)
        {
            float dx = 1.25f * size + extra * 0.5f, dy = 2f * size + extra * 0.5f;
            float blur = 1.5f * size;
            var offsets = new PointF[9];
            offsets[0] = new PointF(dx, dy);
            for (int i = 0; i < 8; i++)
            {
                double angle = Math.PI / 4.0 * i;
                offsets[i + 1] = new PointF(dx + (float)(Math.Cos(angle) * blur), dy + (float)(Math.Sin(angle) * blur));
            }
            return offsets;
        }

        /// <summary>How far the shadow and outline can reach beyond the drawing itself.</summary>
        public static float Reach(Effect e, float size)
        {
            if (e == Effect.None) return 0f;
            float outline = HasOutline(e) ? OutlineRadius(size) : 0f;
            return HasShadow(e) ? 2f * size + outline * 0.5f + 1.5f * size + 1f : outline + 1f;
        }

        /// <summary>How dark the shadow is where all nine copies overlap.</summary>
        public const double ShadowDarkness = 0.55;

        /// <summary>Opacity (0 to 255) of each copy, so that nine of them add up to ShadowDarkness.</summary>
        public static readonly int ShadowCopyAlpha = (int)Math.Round(255.0 * (1.0 - Math.Pow(1.0 - ShadowDarkness, 1.0 / 9.0)));

        /// <summary>White round most colours, near-black round the light ones, where white would not show.</summary>
        public static bool OutlineIsDark(int red, int green, int blue)
        {
            return 0.299 * red + 0.587 * green + 0.114 * blue > 0.7 * 255.0;
        }
    }
}
