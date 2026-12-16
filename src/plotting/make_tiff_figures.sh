#!/usr/bin/env bash
# make_tiff_figures.sh
#
# Converts every paper figure to a journal-ready TIFF (PLOS Computational Biology
# figure requirements) and saves it next to its source file, named after the
# figure label: Fig1.tif ... Fig5.tif, S1_Fig.tif ... S8_Fig.tif.
#
#   width  <= 2250 px and height <= 2625 px at 300 dpi (7.5 x 8.75 in)
#   RGB, 8 bit per channel, no alpha channel, one flattened page
#   LZW compression, white background, excess white space trimmed and a
#   2 pt (8 px) white border added
#
# The source is the vector PDF written by each plotting script. S2 and S3 Figs
# are drawn by MATLAB as 400-500 dpi PNGs, which are used directly.
#
# Needs ImageMagick 7 (`magick`) and Ghostscript (`gs`) on the PATH.
#
#   bash src/plotting/make_tiff_figures.sh

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

for tool in magick gs; do
  command -v "$tool" >/dev/null || { echo "error: $tool not found on the PATH" >&2; exit 1; }
done

MAX_W=2250       # px at 300 dpi
MAX_H=2625
BORDER=8         # 2 pt at 300 dpi
OVERSAMPLE=2.5   # PDFs are rendered at 2.5x the final size, then downsampled

# label | source file
FIGURES="
Fig1  | results/00-network/figures/plot_NAR_5070_legend.pdf
Fig2  | results/00-network/figures/Matrix-air-flow-tri2.pdf
Fig3  | results/01-synth/figures/rel_bars_synth_onset100.pdf
Fig4  | results/02-real/figures/rel_bars_real_onset50.pdf
Fig5  | results/02-real/figures/fan_real_3states.pdf
S1_Fig | results/00-network/figures/GravitiyModel_loglog.pdf
S2_Fig | results/01-synth/figures/synthetic_truths_weekly.png
S3_Fig | results/02-real/figures/reported_incidence_weekly.png
S4_Fig | results/01-synth/figures/rel_bars_synth_onset150.pdf
S5_Fig | results/02-real/figures/rel_bars_real_onset100.pdf
S6_Fig | results/00-network/figures/flight_scaling.pdf
S7_Fig | results/03-real-flight-scaled/figures/rel_bars_real_onset50.pdf
S8_Fig | results/03-real-flight-scaled/figures/rel_bars_real_onset100.pdf
"

fit_w=$((MAX_W - 2 * BORDER))
fit_h=$((MAX_H - 2 * BORDER))
failed=0

while IFS='|' read -r label src; do
  label="$(echo "$label" | xargs)"
  src="$(echo "$src" | xargs)"
  [ -z "$label" ] && continue
  if [ ! -f "$src" ]; then
    echo "missing: $src ($label)" >&2
    failed=1
    continue
  fi
  out="$(dirname "$src")/$label.tif"

  read_opts=()
  case "$src" in
    *.pdf)
      # page width in points (72 per inch) -> rendering density for OVERSAMPLE
      page_w=$(magick identify -format "%w" "${src}[0]")
      density=$(awk -v w="$page_w" -v t="$MAX_W" -v k="$OVERSAMPLE" \
        'BEGIN { d = int(t * k * 72 / w + 0.5); if (d < 300) d = 300; print d }')
      read_opts=(-density "$density")
      ;;
  esac

  magick ${read_opts[@]+"${read_opts[@]}"} "${src}[0]" \
    -background white -alpha remove -alpha off \
    -fuzz 1% -trim +repage \
    -colorspace sRGB -filter Lanczos -resize "${fit_w}x${fit_h}" \
    -bordercolor white -border "$BORDER" \
    -type TrueColor -depth 8 \
    -units PixelsPerInch -density 300 \
    -compress LZW \
    "TIFF:$out"

  # check the result against the requirements
  # (%[channels] is "srgb  3.0" for RGB without alpha, "srgba  4.0" with it)
  info=$(magick identify -format "%w|%h|%x|%[channels]|%z|%C|%n" "$out")
  IFS='|' read -r w h dpi channels depth compression pages <<< "$info"
  channels="$(echo "$channels" | xargs)"
  size_kb=$(( $(wc -c < "$out") / 1024 ))
  status="ok"
  if [ "$w" -gt "$MAX_W" ] || [ "$w" -lt 789 ] || [ "$h" -gt "$MAX_H" ] ||
     [ "${dpi%%.*}" -ne 300 ] || [ "$channels" != "srgb 3.0" ] || [ "$depth" -ne 8 ] ||
     [ "$compression" != "LZW" ] || [ "$pages" -ne 1 ] || [ "$size_kb" -gt 10240 ]; then
    status="OUT OF SPEC"
    failed=1
  fi
  printf "%-6s %4d x %4d px  %s dpi  RGB %s-bit  %s  %5d KB  %-11s %s\n" \
    "$label" "$w" "$h" "${dpi%%.*}" "$depth" "$compression" "$size_kb" "$status" "$out"
done <<< "$FIGURES"

exit "$failed"
