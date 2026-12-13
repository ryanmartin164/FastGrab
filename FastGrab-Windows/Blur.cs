// FastGrab for Windows — Copyright (c) 2026 Ryan Martin. MIT License; see LICENSE.
using System;

namespace FastGrab
{
    /// <summary>
    /// The blur behind the redact tool. No drawing in here, only numbers, so it can be checked
    /// on a Mac. The Mac version uses a true Gaussian blur with the same strength; three box
    /// blurs in a row come within a few percent of it.
    /// </summary>
    internal static class Blur
    {
        /// <summary>Blur strength (Gaussian sigma) in points, as on the Mac. Strong enough that
        /// text of any normal size cannot be read back, however short it is.</summary>
        public const float Sigma = 10f;

        /// <summary>A box smaller than this (points) on either side is a stray click, not a redaction.</summary>
        public const float MinimumSide = 4f;

        /// <summary>Widths of three box blurs that, run one after another, match a Gaussian of `sigma`.</summary>
        public static int[] BoxSizes(float sigma)
        {
            const int n = 3;
            double ideal = Math.Sqrt(12.0 * sigma * sigma / n + 1);
            int wl = (int)Math.Floor(ideal);
            if (wl % 2 == 0) wl--;
            int wu = wl + 2;
            double mIdeal = (12.0 * sigma * sigma - n * wl * wl - 4.0 * n * wl - 3.0 * n) / (-4.0 * wl - 4);
            int m = (int)Math.Round(mIdeal);
            var sizes = new int[n];
            for (int i = 0; i < n; i++) sizes[i] = i < m ? wl : wu;
            return sizes;
        }

        /// <summary>
        /// Blurs 4-byte pixels in place. Edges repeat the outermost pixel, so the blur doesn't
        /// fade to black at the edge of the screen.
        /// </summary>
        public static void BlurPixels(byte[] px, int width, int height, int stride, float sigma)
        {
            if (width < 1 || height < 1 || sigma <= 0) return;
            var temp = new byte[px.Length];
            foreach (int size in BoxSizes(sigma))
            {
                int r = (size - 1) / 2;
                if (r < 1) continue;
                BoxPass(px, temp, width, height, stride, 4, r);   // across
                BoxPass(temp, px, height, width, 4, stride, r);   // down
            }
        }

        /// <summary>
        /// One running-average pass along each line. `count` lines of `length` pixels; `step` is
        /// the byte distance between neighbours on a line and `lineStep` between lines.
        /// </summary>
        private static void BoxPass(byte[] src, byte[] dst, int length, int count, int lineStep, int step, int r)
        {
            int span = 2 * r + 1;
            for (int line = 0; line < count; line++)
            {
                int start = line * lineStep;
                for (int ch = 0; ch < 4; ch++)
                {
                    int baseIndex = start + ch;
                    int sum = 0;
                    for (int k = -r; k <= r; k++) sum += src[baseIndex + Clamp(k, length) * step];
                    for (int i = 0; i < length; i++)
                    {
                        dst[baseIndex + i * step] = (byte)((sum + span / 2) / span);
                        sum += src[baseIndex + Clamp(i + r + 1, length) * step] - src[baseIndex + Clamp(i - r, length) * step];
                    }
                }
            }
        }

        private static int Clamp(int i, int length) { return i < 0 ? 0 : (i >= length ? length - 1 : i); }
    }
}
