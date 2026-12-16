module Klar.Internal.Css.Display exposing (css)

{-| The rules of `display`, part of the stylesheet of the package. Edit the CSS here;
`Klar.Internal.Css` puts the parts together in order.
-}

import Klar.Internal.Palette as Palette


css : String
css =
    -- ==========================================================================
    -- Data display: avatar, progress, chart, stat, list item, timeline,
    -- JSON viewer, tree.
    -- Owned by the display component group.
    -- ==========================================================================
    --
    -- ---- Palette tokens -------------------------------------------------------
    -- Categorical chart colors, in a FIXED order (the order is what keeps
    -- neighbouring series apart for color-blind readers - never cycle or shuffle).
    -- Slots 1-5 are in the lightness band with real chroma, and the adjacent pairs
    -- clear the normal-vision floor (dE >= 15) and the color-blind floor (dE >= 8);
    -- checked with the dataviz palette validator. Slot 4 (amber) is below 3:1
    -- against white as a token, so its series draws it darkened (.klar-chart-s3
    -- below). Color is never the only cue, since every slot also has its own
    -- marker shape on line and scatter points and in the legend (.klar-chart__shape--*),
    -- and every chart has a legend with names, tooltips and a data table for screen
    -- readers. Slots 6-8 are the neutral
    -- "rest" colors (charcoal, pale blue, gray). Status colors are reserved for
    -- series that MEAN good/bad: use a tone for those, not slot 2 or 5.
    -- ------------------------------------------------------------------------
    """
:root {
  --klar-chart-1: var(--klar-blue-600);
  --klar-chart-2: var(--klar-green-500);
  --klar-chart-3: var(--klar-blue-400);
  --klar-chart-4: var(--klar-amber-500);
  --klar-chart-5: var(--klar-red-500);
  --klar-chart-6: var(--klar-gray-700);
  --klar-chart-7: var(--klar-blue-300);
  --klar-chart-8: var(--klar-gray-500);
  --klar-chart-grid: var(--klar-gray-150);
  --klar-chart-axis: var(--klar-gray-300);
  --klar-chart-label: var(--klar-gray-600);
  --klar-chart-track: var(--klar-gray-100);
"""
        -- Avatar palette: muted tint + readable ink, assigned from the name. The
        -- values are computed by Klar.Internal.Palette (stylesheetAvatars), with the
        -- rule every theme follows: no hue within 40 degrees of the accent, 4.6 : 1.
        ++ Palette.stylesheetAvatars
        ++ """}
@property --klar-p {
  syntax: "<number>";
  inherits: true;
  initial-value: 0;
}"""
        -- ==========================================================================
        -- Avatar
        -- ==========================================================================
        ++ """
.klar-avatar {
  --_bg: var(--klar-avatar-0-bg);
  --_fg: var(--klar-avatar-0-fg);
  --_size: 30px;
  position: relative;
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  box-sizing: border-box;
  width: var(--_size);
  height: var(--_size);
  border-radius: 50%;
  background: var(--_bg);
  color: var(--_fg);
  font-size: max(8px, calc(var(--_size) * 0.38));
  font-weight: var(--klar-weight-bold);
  line-height: 1;
  letter-spacing: 0.02em;
  vertical-align: middle;
  -webkit-user-select: none;
  user-select: none;
}
.klar-avatar--xs { --_size: 18px; }
.klar-avatar--sm { --_size: 22px; }
.klar-avatar--lg { --_size: 40px; }
.klar-avatar--xl { --_size: 64px; }
.klar-avatar--square { border-radius: var(--klar-radius-lg); }
.klar-avatar--xl.klar-avatar--square { border-radius: 8px; }
.klar-avatar--c0 { --_bg: var(--klar-avatar-0-bg); --_fg: var(--klar-avatar-0-fg); }
.klar-avatar--c1 { --_bg: var(--klar-avatar-1-bg); --_fg: var(--klar-avatar-1-fg); }
.klar-avatar--c2 { --_bg: var(--klar-avatar-2-bg); --_fg: var(--klar-avatar-2-fg); }
.klar-avatar--c3 { --_bg: var(--klar-avatar-3-bg); --_fg: var(--klar-avatar-3-fg); }
.klar-avatar--c4 { --_bg: var(--klar-avatar-4-bg); --_fg: var(--klar-avatar-4-fg); }
.klar-avatar--c5 { --_bg: var(--klar-avatar-5-bg); --_fg: var(--klar-avatar-5-fg); }
.klar-avatar--c6 { --_bg: var(--klar-avatar-6-bg); --_fg: var(--klar-avatar-6-fg); }
.klar-avatar--c7 { --_bg: var(--klar-avatar-7-bg); --_fg: var(--klar-avatar-7-fg); }
.klar-avatar--neutral { --_bg: var(--klar-gray-100); --_fg: var(--klar-gray-600); }
.klar-avatar__initials,
.klar-avatar__glyph {
  display: flex;
  align-items: center;
  justify-content: center;
}
.klar-avatar__glyph .klar-icon {
  --klar-icon-size: calc(var(--_size) * 0.55);
}
.klar-avatar__image {
  position: absolute;
  inset: 0;
  border-radius: inherit;
  background-position: center;
  background-size: cover;
  background-repeat: no-repeat;
}
.klar-avatar__status {
  position: absolute;
  right: -1px;
  bottom: -1px;
  width: max(8px, calc(var(--_size) * 0.3));
  height: max(8px, calc(var(--_size) * 0.3));
  border-radius: 50%;
  background: var(--klar-gray-400);
  box-shadow: 0 0 0 2px var(--klar-surface);
}
.klar-avatar--xs .klar-avatar__status,
.klar-avatar--sm .klar-avatar__status { width: 8px; height: 8px; box-shadow: 0 0 0 1.5px var(--klar-surface); }
.klar-avatar__status--online { background: var(--klar-green-500); }
.klar-avatar__status--away { background: var(--klar-amber-500); }
.klar-avatar__status--busy { background: var(--klar-red-500); }
.klar-avatar__status--offline { background: var(--klar-gray-400); }
.klar-avatar-group {
  display: inline-flex;
  align-items: center;
  vertical-align: middle;
}
.klar-avatar-group > .klar-avatar {
  box-shadow: 0 0 0 2px var(--klar-surface);
}
.klar-avatar-group > .klar-avatar + .klar-avatar { margin-left: calc(var(--klar-space-1h) * -1); }
.klar-avatar-group--xs > .klar-avatar + .klar-avatar { margin-left: calc(var(--klar-space-1) * -1); }
.klar-avatar-group--sm > .klar-avatar + .klar-avatar { margin-left: -5px; }
.klar-avatar-group--lg > .klar-avatar + .klar-avatar { margin-left: calc(var(--klar-space-2) * -1); }
.klar-avatar-group--xl > .klar-avatar + .klar-avatar { margin-left: -14px; }
.klar-avatar--more {
  --_bg: var(--klar-gray-150);
  --_fg: var(--klar-gray-700);
  width: auto;
  min-width: var(--_size);
  padding: 0 var(--klar-space-1h);
  border-radius: var(--klar-radius-full);
  font-variant-numeric: tabular-nums;
}"""
        -- ==========================================================================
        -- Progress
        -- ==========================================================================
        ++ """
.klar-progress,
.klar-progress-ring {
  --_c: var(--klar-primary);
  --_track: var(--klar-blue-100);
}
.klar-progress--neutral { --_c: var(--klar-gray-500); --_track: var(--klar-gray-150); }
.klar-progress--success { --_c: var(--klar-success); --_track: var(--klar-green-100); }
.klar-progress--warning { --_c: var(--klar-warning); --_track: var(--klar-amber-100); }
.klar-progress--danger { --_c: var(--klar-danger); --_track: var(--klar-red-100); }
.klar-progress {
  --_h: 8px;
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1h);
  width: 100%;
  min-width: 0;
}
.klar-progress--sm { --_h: 4px; }
.klar-progress--lg { --_h: 12px; }
.klar-progress__head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: var(--klar-space-3);
  font-size: var(--klar-text-sm);
  line-height: 1.2;
}
.klar-progress__label { color: var(--klar-text); font-weight: var(--klar-weight-medium); min-width: 0; }
.klar-progress__value { color: var(--klar-text-secondary); flex: none; }
.klar-progress__track {
  position: relative;
  height: var(--_h);
  overflow: hidden;
  border-radius: var(--klar-radius-full);
  background: var(--_track);
}
.klar-progress__bar {
  height: 100%;
  width: calc(var(--klar-p) * 1%);
  border-radius: inherit;
  background: var(--_c);
  transition: width var(--klar-dur-slow) var(--klar-ease);
}
.klar-progress--striped .klar-progress__bar {
  background-image: repeating-linear-gradient(
    45deg,
    color-mix(in srgb, var(--klar-white) 28%, transparent) 0,
    color-mix(in srgb, var(--klar-white) 28%, transparent) 6px,
    transparent 6px,
    transparent 12px
  );
  background-size: 17px 17px;
  animation: klar-progress-stripes 0.9s linear infinite;
}
.klar-progress--indeterminate .klar-progress__bar {
  width: 38%;
  transition: none;
  animation: klar-progress-slide 1.35s cubic-bezier(0.4, 0, 0.2, 1) infinite;
}
.klar-progress__segments {
  display: flex;
  gap: var(--klar-space-1);
}
.klar-progress__segment {
  flex: 1 1 0;
  height: var(--_h);
  min-width: 0;
  border-radius: var(--klar-radius-sm);
  background: var(--_track);
  transition: background-color var(--klar-dur) var(--klar-ease);
}
.klar-progress__segment--filled { background: var(--_c); }"""
        -- An indeterminate bar with steps fills none of them: a highlight runs over the
        -- steps instead. Every step starts later by its place in the row (--klar-seg of
        -- --klar-segs steps), so the wave crosses the bar once per round.
        ++ """
.klar-progress--indeterminate .klar-progress__segment {
  --_wave: 1.35s;
  animation: klar-progress-wave var(--_wave) ease-in-out infinite;
  animation-delay: calc(var(--klar-seg, 0) / var(--klar-segs, 1) * var(--_wave));
}
@keyframes klar-progress-wave {
  0%, 60%, 100% { background-color: var(--_track); }
  25% { background-color: var(--_c); }
}
@keyframes klar-progress-slide {
  from { transform: translateX(-100%); }
  to { transform: translateX(263%); }
}
@keyframes klar-progress-stripes {
  from { background-position: 0 0; }
  to { background-position: 17px 0; }
}
@keyframes klar-progress-ring-spin {
  to { transform: rotate(360deg); }
}"""
        -- High contrast paints the track as the page: an outline keeps the length of the
        -- bar readable (the bar, the steps and the arc keep their colors, below).
        ++ """
@media (forced-colors: active) {
  .klar-progress__track { outline: 1px solid CanvasText; }
  .klar-progress__segment:not(.klar-progress__segment--filled) { outline: 1px solid CanvasText; outline-offset: -1px; }
}"""
        -- Ring: a conic-gradient arc masked into a ring, text in the middle.
        ++ """
.klar-progress-ring {
  --_d: 64px;
  --_t: 6px;
  position: relative;
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  width: var(--_d);
  height: var(--_d);
  vertical-align: middle;
}
.klar-progress-ring--sm { --_d: 36px; --_t: 4px; }
.klar-progress-ring--lg { --_d: 88px; --_t: 8px; }
.klar-progress-ring__arc {
  position: absolute;
  inset: 0;
  border-radius: 50%;
  background: conic-gradient(var(--_c) calc(var(--klar-p) * 1%), var(--_track) 0);
  -webkit-mask: radial-gradient(farthest-side, transparent calc(100% - var(--_t)), #000 calc(100% - var(--_t) + 0.5px));
  mask: radial-gradient(farthest-side, transparent calc(100% - var(--_t)), #000 calc(100% - var(--_t) + 0.5px));
  transition: --klar-p var(--klar-dur-slow) var(--klar-ease);
}
.klar-progress--indeterminate.klar-progress-ring .klar-progress-ring__arc {
  background: conic-gradient(from 0deg, transparent 0, transparent 22%, var(--_c) 100%);
  background-color: var(--_track);
  background-blend-mode: normal;
  animation: klar-progress-ring-spin 0.95s linear infinite;
}
.klar-progress-ring__center {
  position: relative;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  max-width: calc(var(--_d) - 2 * var(--_t) - 4px);
  text-align: center;
  line-height: 1.1;
}
.klar-progress-ring__value {
  font-size: max(10px, calc(var(--_d) * 0.24));
  font-weight: var(--klar-weight-bold);
  color: var(--klar-text);
}
.klar-progress-ring__label {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: max(9px, calc(var(--_d) * 0.14));
  color: var(--klar-text-muted);
}
.klar-progress-ring--sm .klar-progress-ring__label { display: none; }"""
        -- ==========================================================================
        -- Chart
        -- Charts are plain HTML and CSS: bars, markers, donut slices and tooltips are
        -- elements, text is HTML, geometry is percentages. Only lines and areas are
        -- SVG - a data-URI mask made by Klar.Chart, painted with the series color - so
        -- a chart fills its container and keeps 11px text and 2px lines at any width.
        -- ==========================================================================
        ++ """
@property --klar-f {
  syntax: "<number>";
  inherits: true;
  initial-value: 0;
}"""
        -- the one root of a chart in every state: it holds the status region and the chart
        ++ """
.klar-chart-state { min-width: 0; }
.klar-chart-s0, .klar-chart-t-primary, .klar-chart-t-info { --_c: var(--klar-chart-1); --_t: var(--klar-blue-100); }
.klar-chart-s1 { --_c: var(--klar-chart-2); --_t: var(--klar-green-100); }
.klar-chart-s2 { --_c: var(--klar-chart-3); --_t: var(--klar-blue-100); }"""
        -- Slot 4: the amber of --klar-chart-4 is 2.8:1 on a light surface, under the 3:1 a
        -- point, a line or a swatch needs (WCAG 1.4.11). The series draws it mixed with the
        -- text color: darker in a light mode, lighter in a dark one, so it moves away from the
        -- surface in both and stays amber (3.5:1 or more in every theme and mode). The token
        -- itself is left as it is (a time grid category). scripts/chart-contrast.mjs checks
        -- slots 1-5 at 3:1.
        ++ """
.klar-chart-s3 { --_c: color-mix(in oklab, var(--klar-chart-4) 86%, var(--klar-text)); --_t: var(--klar-amber-100); }
.klar-chart-s4 { --_c: var(--klar-chart-5); --_t: var(--klar-red-100); }
.klar-chart-s5 { --_c: var(--klar-chart-6); --_t: var(--klar-gray-150); }
.klar-chart-s6 { --_c: var(--klar-chart-7); --_t: var(--klar-blue-100); }
.klar-chart-s7, .klar-chart-t-neutral { --_c: var(--klar-chart-8); --_t: var(--klar-gray-150); }
.klar-chart-t-success { --_c: var(--klar-green-500); --_t: var(--klar-green-100); }
.klar-chart-t-warning { --_c: var(--klar-amber-500); --_t: var(--klar-amber-100); }
.klar-chart-t-danger { --_c: var(--klar-red-500); --_t: var(--klar-red-100); }
.klar-chart-t-primary, .klar-chart-t-info { --_c: var(--klar-primary); }
.klar-chart {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-3);
  min-width: 0;
  max-width: 100%;
  margin: 0;
}
.klar-chart__caption {
  display: flex;
  flex-direction: column;
  gap: 2px;
}
.klar-chart__title {
  font-size: var(--klar-text-md);
  font-weight: var(--klar-weight-bold);
  color: var(--klar-text);
}
.klar-chart__description {
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}"""
        -- The plot grid: value axis | plot, with the category axis underneath.
        ++ """
.klar-chart__frame {
  display: grid;"""
        -- The label gutter never takes more than 38% of the chart: on a phone the
        -- long category names of a horizontal bar chart are cut with an ellipsis and
        -- the bars keep room.
        ++ """
  grid-template-columns: min(var(--klar-chart-gutter, 40px), 38%) minmax(0, 1fr);
  grid-template-rows: var(--klar-chart-h, 220px) auto;
  column-gap: var(--klar-space-2);
  padding: var(--klar-space-2) 18px 0 0;
  font-size: var(--klar-text-xs);
  line-height: 1.2;
  color: var(--klar-chart-label);
}
.klar-chart__y {
  position: relative;
  grid-column: 1;
  grid-row: 1;
}
.klar-chart__plot {
  position: relative;
  grid-column: 2;
  grid-row: 1;
  min-width: 0;
}
.klar-chart__x {
  position: relative;
  grid-column: 2;
  grid-row: 2;
  height: 18px;
  margin-top: var(--klar-space-1h);
}
.klar-chart__tick,
.klar-chart__ylabel {
  position: absolute;
  right: 0;
  text-align: right;
  white-space: nowrap;
  transform: translateY(-50%);
}
.klar-chart__ylabel {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
}
.klar-chart__xlabel {
  position: absolute;
  top: 0;
  overflow: hidden;
  text-align: center;
  text-overflow: ellipsis;
  white-space: nowrap;
  transform: translateX(-50%);
}
.klar-chart__xtick {
  position: absolute;
  top: 0;
  white-space: nowrap;
  transform: translateX(-50%);
}"""
        -- In a narrow plot every second tick of the value axis is left out (the last
        -- one stays), so the labels do not run into each other.
        ++ """
.klar-chart__x { container-type: inline-size; }
@container (max-width: 250px) {
  .klar-chart__xtick:nth-child(even):not(:last-child) { display: none; }
}"""
        -- Gridlines and the baseline: one hairline each, never dashed.
        ++ """
.klar-chart__grid,
.klar-chart__axis {
  position: absolute;
  left: 0;
  right: 0;
  height: 0;
  border-top: 1px solid var(--klar-chart-grid);
  pointer-events: none;
}
.klar-chart__axis { border-top-color: var(--klar-chart-axis); }"""
        -- The floor of an axis that does not include zero is not a zero baseline: dashed.
        ++ """
.klar-chart__axis--floor { border-top-style: dashed; }
.klar-chart__grid--v,
.klar-chart__axis--v {
  top: 0;
  bottom: 0;
  left: auto;
  right: auto;
  width: 0;
  height: auto;
  border-top: 0;
  border-left: 1px solid var(--klar-chart-grid);
}
.klar-chart__axis--v { border-left-color: var(--klar-chart-axis); }"""
        -- A reference line (Chart.referenceLine): dashed, in the text color, never a
        -- series color, drawn over the data. Its label sits above the start (left) end,
        -- where the data is oldest, so the newest values stay in view, and below the line
        -- near the top of the plot (--flip). The label has no box, only a halo, so data
        -- under it still shows. The left is physical, like the y axis beside it.
        ++ """
.klar-chart__reference {
  position: absolute;
  left: 0;
  right: 0;
  height: 0;
  border-top: 2px dashed var(--klar-text);
  pointer-events: none;
}
.klar-chart__reference-label {
  position: absolute;
  left: var(--klar-space-1);
  bottom: var(--klar-space-1h);
  max-width: 60%;
  overflow: hidden;
  font-size: var(--klar-text-xs);
  color: var(--klar-text);
  text-overflow: ellipsis;
  white-space: nowrap;
  text-shadow:
    0 0 2px var(--klar-surface),
    1px 1px 0 var(--klar-surface),
    -1px -1px 0 var(--klar-surface),
    1px -1px 0 var(--klar-surface),
    -1px 1px 0 var(--klar-surface);
}
.klar-chart__reference--flip .klar-chart__reference-label {
  top: var(--klar-space-1h);
  bottom: auto;
}"""
        -- Upright, in a horizontal bar chart: the element spans the plot and draws the
        -- line at --_at, so its label is bounded by the plot. The label sits at the
        -- bottom, just above the value axis, right of the line (left of it past the
        -- middle, --flip).
        ++ """
.klar-chart__reference--v {
  top: 0;
  bottom: 0;
  height: auto;
  border-top: 0;
}
.klar-chart__reference--v::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: var(--_at);
  border-left: 2px dashed var(--klar-text);
}
.klar-chart__reference--v .klar-chart__reference-label,
.klar-chart__reference--v.klar-chart__reference--flip .klar-chart__reference-label {
  top: auto;
  bottom: var(--klar-space-1);
  left: calc(var(--_at) + var(--klar-space-1));
  right: auto;
  max-width: calc(100% - var(--_at) - var(--klar-space-2));
}
.klar-chart__reference--v.klar-chart__reference--flip .klar-chart__reference-label {
  left: auto;
  right: calc(100% - var(--_at) + var(--klar-space-1));
  max-width: calc(var(--_at) - var(--klar-space-2));
}"""
        -- Annotations (Chart.annotations): upright dotted lines at points of the
        -- horizontal axis, in the secondary text color (never a series color), with a
        -- label at the top, right of the line (left of it in the last third, --flip) and
        -- one row lower when it is close to the one before (--low). Hidden from screen
        -- readers, which hear them in the trend note.
        ++ """
.klar-chart__annotations {
  position: absolute;
  inset: 0;
  pointer-events: none;
}
.klar-chart__annotation {
  position: absolute;
  top: 0;
  bottom: 0;
  width: 0;
  border-left: 2px dotted var(--klar-text-secondary);
}
.klar-chart__annotation-label {
  position: absolute;
  top: var(--klar-space-1);
  left: var(--klar-space-1);
  font-size: var(--klar-text-xs);
  color: var(--klar-text-secondary);
  white-space: nowrap;
  text-shadow:
    0 0 2px var(--klar-surface),
    1px 1px 0 var(--klar-surface),
    -1px -1px 0 var(--klar-surface),
    1px -1px 0 var(--klar-surface),
    -1px 1px 0 var(--klar-surface);
}
.klar-chart__annotation--flip .klar-chart__annotation-label {
  left: auto;
  right: var(--klar-space-1);
}
.klar-chart__annotation--low .klar-chart__annotation-label {
  top: calc(var(--klar-space-1) + 1.5em);
}
.klar-chart__swatch.klar-chart__swatch--reference {
  width: 18px;
  height: 0;
  border-top: 2px dashed var(--klar-text);
  border-radius: 0;
  background: none;
  clip-path: none;
}
.klar-chart__swatch.klar-chart__swatch--reference::after { content: none; }"""
        -- Lines and areas: a mask in the shape of the data, filled with the series
        -- color. `vector-effect` in the mask keeps the stroke 2px at any stretch.
        ++ """
.klar-chart__line,
.klar-chart__area {
  position: absolute;
  inset: 0;
  background: var(--_c);
  -webkit-mask: var(--klar-mask) center / 100% 100% no-repeat;
  mask: var(--klar-mask) center / 100% 100% no-repeat;
  pointer-events: none;
}
.klar-chart__area { opacity: 0.1; }"""
        -- The dashed bridge over a gap in the dates (no data there).
        ++ """
.klar-chart__line--gap { opacity: 0.55; }"""
        -- The line of a joined point series (Chart.joined), under its points, and the
        -- point labels of a labelled one (Chart.labelled): right of the point, or left
        -- of it near the right edge (--end), with a halo so the data under it shows.
        ++ """
.klar-chart__route { opacity: 0.7; }
.klar-chart__point-label {
  position: absolute;
  transform: translate(8px, -50%);
  font-size: var(--klar-text-xs);
  color: var(--klar-text);
  white-space: nowrap;
  pointer-events: none;
  text-shadow:
    0 0 2px var(--klar-surface),
    1px 1px 0 var(--klar-surface),
    -1px -1px 0 var(--klar-surface),
    1px -1px 0 var(--klar-surface),
    -1px 1px 0 var(--klar-surface);
}
.klar-chart__point-label--end { transform: translate(calc(-100% - 8px), -50%); }"""
        -- One slot per category, laid over the plot: it carries the tooltip, the hover
        -- wash and the markers of that category.
        ++ """
.klar-chart__slots {
  position: absolute;
  inset: 0;
  display: grid;
  grid-template-columns: repeat(var(--klar-n, 1), minmax(0, 1fr));
}
.klar-chart__plot--horizontal .klar-chart__slots {
  grid-template-columns: none;
  grid-template-rows: repeat(var(--klar-n, 1), minmax(0, 1fr));
}
.klar-chart__slot {
  position: relative;
  min-width: 0;
  min-height: 0;
}
@media (hover: hover) {
  .klar-chart__slot:hover { background: var(--klar-chart-hover); }
}
.klar-chart__slots:not(.klar-chart__bars) .klar-chart__slot::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: var(--_at, 50%);
  width: 1px;
  margin-left: -0.5px;
  background: var(--klar-chart-axis);
  opacity: 0;
}
.klar-chart__slots:not(.klar-chart__bars) .klar-chart__slot:hover::before { opacity: 1; }"""
        -- A point is an unclipped 8px box: ::before is a 2px surface halo and ::after the
        -- marker, both clipped to the series' shape (--_shape, a circle without one). It sits
        -- at the slot's moment: --_at, set on a line slot of a time axis whose moment is off
        -- the slot's centre (uneven moments), else the centre.
        ++ """
.klar-chart__point {
  position: absolute;
  left: var(--_at, 50%);
  width: 8px;
  height: 8px;
  margin: calc(var(--klar-space-1) * -1) 0 0 calc(var(--klar-space-1) * -1);
}
.klar-chart__point::before,
.klar-chart__point::after {
  content: "";
  position: absolute;
  inset: 0;
  clip-path: var(--_shape, circle(50%));
}
.klar-chart__point::before {
  inset: -2px;
  background: var(--klar-surface);
}
.klar-chart__point::after { background: var(--_c); }"""
        -- Marker shapes by palette slot (Klar.Chart.Colors.shapeClass): the second cue beside
        -- the color, so series are told apart without color (WCAG 1.4.11) and in forced
        -- colors. The same shape is on the line's points, the scatter dots and the legend.
        ++ """
.klar-chart__shape--circle { --_shape: circle(50%); }
.klar-chart__shape--square { --_shape: inset(9%); }
.klar-chart__shape--triangle { --_shape: polygon(50% 0%, 100% 92%, 0% 92%); }
.klar-chart__shape--diamond { --_shape: polygon(50% 0%, 100% 50%, 50% 100%, 0% 50%); }
.klar-chart__shape--triangle-down { --_shape: polygon(0% 8%, 100% 8%, 50% 100%); }
.klar-chart__shape--plus {
  --_shape: polygon(32% 0%, 68% 0%, 68% 32%, 100% 32%, 100% 68%, 68% 68%, 68% 100%, 32% 100%, 32% 68%, 0% 68%, 0% 32%, 32% 32%);
}
.klar-chart__shape--cross {
  --_shape: polygon(0% 22%, 22% 0%, 50% 28%, 78% 0%, 100% 22%, 72% 50%, 100% 78%, 78% 100%, 50% 72%, 22% 100%, 0% 78%, 28% 50%);
}
.klar-chart__shape--star {
  --_shape: polygon(50% 0%, 63% 35%, 100% 36%, 71% 59%, 82% 96%, 50% 75%, 18% 96%, 29% 59%, 0% 36%, 37% 35%);
}
.klar-chart__point--quiet { opacity: 0; }
.klar-chart__slot:hover .klar-chart__point--quiet { opacity: 1; }"""
        -- Bars: a lane is never wider than 24px (18px tall when horizontal), however
        -- wide the slot is; only the data end is rounded; stacked segments are
        -- separated by a 2px surface-colored gap.
        ++ """
.klar-chart__lanes {
  position: absolute;
  inset: 0 14%;
  display: flex;
  justify-content: center;
  gap: 2px;
}
.klar-chart__lane {
  position: relative;
  flex: 1 1 0;
  min-width: 1px;
  max-width: 24px;
}
.klar-chart__bar {
  position: absolute;
  left: 0;
  right: 0;
  min-height: 2px;
  background: var(--_c);
  transition: opacity var(--klar-dur-fast) var(--klar-ease);
}
.klar-chart__bar--up { border-radius: 4px 4px 0 0; }
.klar-chart__bar--down { border-radius: 0 0 4px 4px; }
.klar-chart__bar--right { border-radius: 0 4px 4px 0; }
.klar-chart__bar--left { border-radius: 4px 0 0 4px; }
.klar-chart__bar--stacked.klar-chart__bar--pos { box-shadow: 0 2px 0 var(--klar-surface); }
.klar-chart__bar--stacked.klar-chart__bar--neg { box-shadow: 0 -2px 0 var(--klar-surface); }
.klar-chart__plot--horizontal .klar-chart__lanes {
  inset: 14% 0;
  flex-direction: column;
}
.klar-chart__plot--horizontal .klar-chart__lane {
  flex: 1 1 0;
  min-width: 0;
  min-height: 1px;
  max-width: none;
  max-height: 18px;
}
.klar-chart__plot--horizontal .klar-chart__bar {
  top: 0;
  bottom: 0;
  left: auto;
  right: auto;
  min-height: 0;
  min-width: 2px;
}
.klar-chart__plot--horizontal .klar-chart__bar--stacked.klar-chart__bar--pos { box-shadow: -2px 0 0 var(--klar-surface); }
.klar-chart__plot--horizontal .klar-chart__bar--stacked.klar-chart__bar--neg { box-shadow: 2px 0 0 var(--klar-surface); }
.klar-chart__bars:has(.klar-chart__bar:hover) .klar-chart__bar:not(:hover) { opacity: 0.5; }
.klar-chart__value {
  position: absolute;
  left: 50%;
  margin-top: calc(var(--klar-space-1) * -1);
  font-size: var(--klar-text-xs);
  color: var(--klar-text-secondary);
  white-space: nowrap;
  transform: translate(-50%, -100%);
  pointer-events: none;
}
.klar-chart__value--neg {
  margin-top: var(--klar-space-1);
  transform: translate(-50%, 0);
}
.klar-chart__plot--horizontal .klar-chart__value {
  top: 50%;
  left: auto;
  margin: 0 0 0 5px;
  transform: translateY(-50%);
}
.klar-chart__plot--horizontal .klar-chart__value--neg {
  margin: 0 5px 0 0;
  transform: translate(-100%, -50%);
}"""
        -- Legend
        ++ """
.klar-chart__legend {
  display: flex;
  flex-wrap: wrap;
  gap: var(--klar-space-1) var(--klar-space-4);
  margin: 0;
  padding: 0;
  list-style: none;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-secondary);
}
.klar-chart__legend-item {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-chart__swatch {
  flex: none;
  background: var(--_c);
}
.klar-chart__swatch--bar {
  width: 10px;
  height: 10px;
  border-radius: 2px;
}
.klar-chart__swatch--line {
  position: relative;
  width: 18px;
  height: 2px;
  border-radius: 1px;
}"""
        -- The series' marker shape on the middle of its line swatch, as on its points.
        ++ """
.klar-chart__swatch--line::after {
  content: "";
  position: absolute;
  top: 50%;
  left: 50%;
  width: 8px;
  height: 8px;
  margin: calc(var(--klar-space-1) * -1) 0 0 calc(var(--klar-space-1) * -1);
  background: var(--_c);
  clip-path: var(--_shape, circle(50%));
}
.klar-chart__swatch--dashed {
  background: repeating-linear-gradient(90deg, var(--_c) 0, var(--_c) 4px, transparent 4px, transparent 7px);
}
.klar-chart__legend-label {
  max-width: calc(5 * var(--klar-space-12));
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-chart__legend-detail { color: var(--klar-text-muted); white-space: nowrap; }"""
        -- Donut: every slice is a full-size element clipped to a ring sector, so the
        -- pointer hits (and the tooltip belongs to) the slice, not the whole disc.
        ++ """
.klar-chart__donut {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-4) var(--klar-space-8);
}
.klar-chart__donut-frame {
  position: relative;
  flex: none;
  width: var(--klar-chart-w, 168px);
  max-width: 100%;
  aspect-ratio: 1;
}
.klar-chart__segments {
  position: absolute;
  inset: 0;
}
.klar-chart__segment {
  position: absolute;
  inset: 0;
  background: var(--_c);
  transition: opacity var(--klar-dur-fast) var(--klar-ease);
}
.klar-chart__segments:has(.klar-chart__segment:hover) .klar-chart__segment:not(:hover) { opacity: 0.45; }
.klar-chart__center {
  position: absolute;
  inset: 20%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 2px;
  text-align: center;
  pointer-events: none;
}
.klar-chart__center-value {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--klar-text-2xl);
  font-weight: var(--klar-weight-bold);
  line-height: 1.1;
  letter-spacing: -0.01em;
  color: var(--klar-text);
}
.klar-chart__center-caption {
  max-width: 100%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--klar-text-xs);
  color: var(--klar-text-muted);
}
.klar-chart__donut .klar-chart__legend {
  flex: 0 1 360px;
  flex-direction: column;
  flex-wrap: nowrap;
  gap: var(--klar-space-2);
  min-width: 0;
}
.klar-chart__donut .klar-chart__legend-item {
  display: grid;
  grid-template-columns: 10px minmax(0, 1fr) auto;
  gap: var(--klar-space-2);
}"""
        -- Gauge: a conic-gradient half disc cut into a ring. The value arc is the
        -- zone color, the rest of the ring a light step of the same color.
        ++ """
.klar-chart__gauge {
  position: relative;
  width: var(--klar-chart-w, 200px);
  max-width: 100%;
}
.klar-chart__gauge-arc {
  width: 100%;
  aspect-ratio: 2 / 1;
  background: conic-gradient(
    from -90deg at 50% 100%,
    var(--_c) calc(var(--klar-f) * 180deg),
    var(--_t) 0 180deg,
    transparent 0
  );
  -webkit-mask: radial-gradient(farthest-side at 50% 100%, transparent 86%, #000 86.6%, #000 99.4%, transparent 100%);
  mask: radial-gradient(farthest-side at 50% 100%, transparent 86%, #000 86.6%, #000 99.4%, transparent 100%);
  transition: --klar-f var(--klar-dur-slow) var(--klar-ease);
}
.klar-chart__gauge-mark {
  position: absolute;
  bottom: 0;
  left: 50%;
  width: 50%;
  height: 2px;
  margin-bottom: -1px;
  background: var(--klar-surface);
  transform: rotate(calc((1 - var(--klar-f)) * -180deg));
  transform-origin: 0 50%;
  pointer-events: none;
}
.klar-chart__center--gauge {
  inset: auto 18% 22px 18%;
  justify-content: flex-end;
}
.klar-chart__gauge-scale {
  display: flex;
  justify-content: space-between;
  margin-top: var(--klar-space-1);
  padding: 0 2%;
  font-size: var(--klar-text-xs);
  color: var(--klar-chart-label);
}"""
        -- Meter
        ++ """
.klar-chart--meter { gap: var(--klar-space-2); min-width: 220px; }
.klar-meter__head {
  display: flex;
  align-items: baseline;
  justify-content: space-between;
  gap: var(--klar-space-3);
  font-size: var(--klar-text-sm);
}
.klar-meter__label { font-weight: var(--klar-weight-medium); color: var(--klar-text); }
.klar-meter__value { font-weight: var(--klar-weight-bold); color: var(--klar-text); }
.klar-meter__track {
  position: relative;
  height: 10px;
  border-radius: var(--klar-radius-full);
  background: var(--klar-chart-track);
}
.klar-meter__zone {
  position: absolute;
  top: 0;
  bottom: 0;
  background: var(--_t);
}
.klar-meter__zone:first-child { border-radius: var(--klar-radius-full) 0 0 var(--klar-radius-full); }
.klar-meter__zone:nth-last-child(2) { border-radius: 0 var(--klar-radius-full) var(--klar-radius-full) 0; }
.klar-meter__zone:first-child:nth-last-child(2) { border-radius: var(--klar-radius-full); }
.klar-meter__marker {
  position: absolute;
  top: -3px;
  bottom: -3px;
  width: 4px;
  margin-left: -2px;
  border-radius: 2px;
  background: var(--_c);
  box-shadow: 0 0 0 2px var(--klar-surface);
}
.klar-meter__scale {
  display: flex;
  justify-content: space-between;
  font-size: var(--klar-text-xs);
  color: var(--klar-chart-label);
}"""
        -- Sparkline
        ++ """
.klar-chart-spark {
  position: relative;
  display: inline-block;
  box-sizing: border-box;
  width: var(--klar-chart-w, 100%);
  max-width: 100%;
  height: var(--klar-chart-sh, 28px);
  vertical-align: middle;
}
.klar-chart-spark__field {
  position: absolute;
  inset: 2px;
}
.klar-chart-spark--empty,
.klar-chart-spark--loading {
  display: inline-flex;
  align-items: center;
  justify-content: center;
}
.klar-chart-spark--empty { color: var(--klar-text-disabled); }
.klar-chart-spark--loading > * { width: 100%; }"""
        -- Selectable categories (Chart.onSelect): every slot is a button with a
        -- visible focus ring and a tooltip of its values (data-tip) on hover and on
        -- keyboard focus, so a keyboard or touch user can read every value.
        ++ """
.klar-chart__slot--button {
  display: block;
  margin: 0;
  padding: 0;
  border: 0;
  border-radius: 0;
  background: transparent;
  color: inherit;
  font: inherit;
  text-align: inherit;
  cursor: pointer;
}
.klar-chart__slot--button:focus-visible {
  z-index: 1;
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
  background: var(--klar-chart-hover);
}
.klar-chart__slots:not(.klar-chart__bars) .klar-chart__slot--button:focus-visible::before { opacity: 1; }
.klar-chart__slot--button:focus-visible .klar-chart__point--quiet { opacity: 1; }
.klar-chart__slot--button:hover::after,
.klar-chart__slot--button:focus-visible::after {
  content: attr(data-tip);
  position: absolute;
  bottom: calc(100% + var(--klar-space-1));
  left: var(--_at, 50%);
  z-index: var(--klar-z-tooltip);
  width: max-content;
  max-width: calc(5 * var(--klar-space-12));
  padding: var(--klar-space-1) var(--klar-space-2);
  border-radius: var(--klar-radius-sm);
  background: var(--klar-text);
  color: var(--klar-surface);
  font-size: var(--klar-text-xs);
  line-height: 1.4;
  text-align: start;
  white-space: pre-line;
  pointer-events: none;
  translate: -50% 0;
}"""
        -- A category in the first or last third of the plot aligns its tooltip with its
        -- start or its end, so the tooltip stays over the chart and never widens the page.
        ++ """
.klar-chart__slot--tip-start:hover::after,
.klar-chart__slot--tip-start:focus-visible::after {
  left: 0;
  translate: none;
}
.klar-chart__slot--tip-end:hover::after,
.klar-chart__slot--tip-end:focus-visible::after {
  left: auto;
  right: 0;
  translate: none;
}"""
        -- A horizontal bar's slot is a whole row: the tooltip sits inside it, at its end.
        ++ """
.klar-chart__plot--horizontal .klar-chart__slot--button:hover::after,
.klar-chart__plot--horizontal .klar-chart__slot--button:focus-visible::after {
  bottom: auto;
  top: 50%;
  left: auto;
  right: var(--klar-space-1);
  translate: 0 -50%;
}"""
        -- No hover on touch screens: a tap (focus) or a held finger (active) shows the
        -- same tooltip, guide line and point as hovering, and quiet points stay visible.
        ++ """
@media (hover: none) {
  .klar-chart__point--quiet { opacity: 1; }
  .klar-chart__slot--button:focus,
  .klar-chart__slot--button:active { background: var(--klar-chart-hover); }
  .klar-chart__slots:not(.klar-chart__bars) .klar-chart__slot--button:focus::before,
  .klar-chart__slots:not(.klar-chart__bars) .klar-chart__slot--button:active::before { opacity: 1; }
  .klar-chart__slot--button:focus::after,
  .klar-chart__slot--button:active::after {
    content: attr(data-tip);
    position: absolute;
    bottom: calc(100% + var(--klar-space-1));
    left: 50%;
    z-index: var(--klar-z-tooltip);
    width: max-content;
    max-width: calc(5 * var(--klar-space-12));
    padding: var(--klar-space-1) var(--klar-space-2);
    border-radius: var(--klar-radius-sm);
    background: var(--klar-text);
    color: var(--klar-surface);
    font-size: var(--klar-text-xs);
    line-height: 1.4;
    text-align: start;
    white-space: pre-line;
    pointer-events: none;
    translate: -50% 0;
  }
  .klar-chart__slot--tip-start:focus::after,
  .klar-chart__slot--tip-start:active::after {
    left: 0;
    translate: none;
  }
  .klar-chart__slot--tip-end:focus::after,
  .klar-chart__slot--tip-end:active::after {
    left: auto;
    right: 0;
    translate: none;
  }
  .klar-chart__plot--horizontal .klar-chart__slot--button:focus::after,
  .klar-chart__plot--horizontal .klar-chart__slot--button:active::after {
    bottom: auto;
    top: 50%;
    left: auto;
    right: var(--klar-space-1);
    translate: 0 -50%;
  }
}"""
        -- A donut with hideLegend and onSelect keeps its legend buttons for the keyboard,
        -- out of sight until one of them has the focus.
        ++ """
.klar-chart__legend-hidden:not(:focus-within) {
  position: absolute;
  width: 1px;
  height: 1px;
  margin: -1px;
  overflow: hidden;
  clip-path: inset(50%);
  white-space: nowrap;
}
.klar-chart__segment--button { cursor: pointer; }
.klar-chart__legend-entry {
  display: contents;
}
.klar-chart__legend-item--button {
  margin: calc(-1 * var(--klar-space-1));
  padding: var(--klar-space-1);
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: transparent;
  color: inherit;
  font: inherit;
  text-align: start;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-chart__legend-item--button:hover { background: var(--klar-chart-hover); }
}
.klar-chart__legend-item--button:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: 0;
}
@media (forced-colors: active) {
  .klar-chart__slot--button:focus-visible,
  .klar-chart__legend-item--button:focus-visible {
    outline: 2px solid Highlight;
  }
  .klar-chart__slot--button:hover::after,
  .klar-chart__slot--button:focus-visible::after {
    border: 1px solid CanvasText;
    background: Canvas;
    color: CanvasText;
  }
}"""
        -- ==========================================================================
        -- Stat (KPI tile)
        -- Values use the default proportional figures: tabular digits are for
        -- columns that must line up, not for a big standalone number.
        -- ==========================================================================
        ++ """
.klar-stat {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  min-width: 0;
  padding: var(--klar-space-3) var(--klar-space-4) 14px;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  color: var(--klar-text);
  font: inherit;
  text-align: left;
}
.klar-stat--flat {
  padding-left: 0;
  padding-right: 0;
  background: transparent;
  border-color: transparent;
}
.klar-stat--interactive {
  cursor: pointer;
  transition: border-color var(--klar-dur-fast) var(--klar-ease), background-color var(--klar-dur-fast) var(--klar-ease);
}
@media (hover: hover) {
  .klar-stat--interactive:hover { border-color: var(--klar-gray-300); background: var(--klar-surface-subtle); }
}
.klar-stat--interactive:focus-visible { outline: 2px solid var(--klar-focus-color); outline-offset: -2px; }
.klar-stat__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--klar-space-2);
  min-height: 16px;
}
.klar-stat__label {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--klar-text-sm);
  font-weight: var(--klar-weight-medium);
  color: var(--klar-text-secondary);
}
.klar-stat__icon {
  display: flex;
  flex: none;
  color: var(--klar-text-muted);
}
.klar-stat__body {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-1h);
  min-width: 0;
}
.klar-stat__figure {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 0 var(--klar-space-1h);
  min-width: 0;
}"""
        -- A number is never cut off with an ellipsis (a truncated figure reads as a
        -- different figure). Long ones get a smaller size from the component, and what
        -- still does not fit breaks onto a second line.
        ++ """
.klar-stat { --_fs: 26px; }
.klar-stat--sm { --_fs: 20px; }
.klar-stat--lg { --_fs: 34px; }
.klar-stat__value {
  min-width: 0;
  max-width: 100%;
  overflow-wrap: anywhere;
  font-size: var(--_fs);
  font-weight: var(--klar-weight-bold);
  line-height: 1.1;
  letter-spacing: -0.015em;
  color: var(--klar-text);
}
.klar-stat__value--long { font-size: calc(var(--_fs) * 0.8); }
.klar-stat__value--xlong { font-size: calc(var(--_fs) * 0.64); }
.klar-stat__value--missing { color: var(--klar-text-disabled); }
.klar-stat__unit {
  flex: none;
  font-size: var(--klar-text-md);
  color: var(--klar-text-muted);
}
.klar-stat__change {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px var(--klar-space-2);
  font-size: var(--klar-text-sm);
}
.klar-stat__delta {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  font-weight: var(--klar-weight-medium);
  color: var(--klar-gray-600);
}
.klar-stat__delta--success { color: var(--klar-green-700); }
.klar-stat__delta--danger { color: var(--klar-red-700); }
.klar-stat__delta--warning { color: var(--klar-amber-700); }
.klar-stat__delta--primary, .klar-stat__delta--info { color: var(--klar-blue-700); }
.klar-stat__delta-label,
.klar-stat__caption {
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}
.klar-stat__trend {
  display: block;
  margin: 2px calc(var(--klar-space-1) * -1) calc(var(--klar-space-1) * -1);
}
.klar-stat__skeleton {
  display: block;
  width: 56%;
}
.klar-stat__skeleton--short { width: 36%; }
.klar-stat__failure {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  gap: var(--klar-space-1);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-secondary);
}
.klar-stat__failure-text {
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  color: var(--klar-red-700);
}"""
        -- A row of tiles: one bordered strip, hairlines between the tiles.
        ++ """
.klar-stat-row {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
  overflow: hidden;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
}"""
        -- Each tile draws the hairline on its own top and left edge and overlaps its
        -- neighbour by that one pixel; for the first column and row the line falls
        -- outside the strip and is clipped by it.
        ++ """
.klar-stat-row > .klar-stat {
  margin: -1px 0 0 -1px;
  border: 0;
  border-top: 1px solid var(--klar-border);
  border-left: 1px solid var(--klar-border);
  border-radius: 0;
}"""
        -- ==========================================================================
        -- List item
        -- ==========================================================================
        ++ """
.klar-list {
  display: flex;
  flex-direction: column;
  min-width: 0;
  margin: 0;
  padding: 0;
  list-style: none;
}
.klar-list--scroll {
  overflow-y: auto;
}"""
        -- A scrolling list takes keyboard focus (tabindex 0): the ring goes inside.
        ++ """
.klar-list--scroll:focus-visible { outline-offset: -2px; }
.klar-list--bordered,
.klar-list-state--bordered {
  overflow: hidden;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
}
.klar-list-item {
  --_a: transparent;
  position: relative;
  display: flex;
  align-items: stretch;
  min-width: 0;
  list-style: none;
}
.klar-list-item::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  width: 3px;
  background: var(--_a);
  pointer-events: none;
}
.klar-list--divided > .klar-list-item + .klar-list-item,
.klar-list--divided > .klar-list__heading + .klar-list-item { border-top: 1px solid var(--klar-border-subtle); }
.klar-list-item__main {
  display: flex;
  flex: 1 1 auto;
  align-items: center;
  gap: var(--klar-space-2h);
  min-width: 0;
  min-height: 44px;
  padding: 7px 12px;
  background: transparent;
  border: 0;
  border-radius: 0;
  color: inherit;
  font: inherit;
  text-align: left;
  text-decoration: none;
}"""
        -- The density of the list (`ListItem.density`), or else the density of the application.
        ++ """
.klar-list--compact .klar-list-item__main,
:where([data-klar-density="compact"]) .klar-list:where(:not(.klar-list--normal, .klar-list--comfortable)) .klar-list-item__main {
  gap: var(--klar-space-2);
  min-height: 32px;
  padding: var(--klar-space-1) var(--klar-space-2h);
}
.klar-list--comfortable .klar-list-item__main,
:where([data-klar-density="comfortable"]) .klar-list:where(:not(.klar-list--compact, .klar-list--normal)) .klar-list-item__main {
  gap: var(--klar-space-3);
  min-height: 52px;
  padding: var(--klar-space-2) var(--klar-space-4);
}
.klar-list-item--interactive .klar-list-item__main { cursor: pointer; }
@media (hover: hover) {
  .klar-list-item--interactive:hover { background: var(--klar-surface-hover); }
}
@media (hover: hover) {
  .klar-list-item--interactive .klar-list-item__main:hover { text-decoration: none; }
}
.klar-list-item__main:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-list-item--selected {
  --_a: var(--klar-primary);
  background: var(--klar-primary-subtle);
}
@media (hover: hover) {
  .klar-list-item--selected.klar-list-item--interactive:hover { background: var(--klar-primary-subtle-hover); }
}
.klar-list-item--accent-neutral { --_a: var(--klar-gray-400); }
.klar-list-item--accent-primary { --_a: var(--klar-primary); }
.klar-list-item--accent-info { --_a: var(--klar-info); }
.klar-list-item--accent-success { --_a: var(--klar-success); }
.klar-list-item--accent-warning { --_a: var(--klar-warning); }
.klar-list-item--accent-danger { --_a: var(--klar-danger); }"""
        -- The strip of the selected row wins over the strip of its `accent`, which only repeats what
        -- the text of the row says.
        ++ """
.klar-list-item--selected.klar-list-item--accent { --_a: var(--klar-primary); }
.klar-list-item--disabled { opacity: 0.55; }
.klar-list-item--disabled .klar-list-item__main { cursor: not-allowed; }
.klar-list-item__leading {
  display: flex;
  flex: none;
  align-items: center;
  justify-content: center;
}
.klar-list-item__leading--icon {
  width: 30px;
  height: 30px;
  background: var(--klar-gray-100);
  border-radius: var(--klar-radius-lg);
  color: var(--klar-gray-600);
}
.klar-list--compact .klar-list-item__leading--icon,
:where([data-klar-density="compact"]) .klar-list:where(:not(.klar-list--normal, .klar-list--comfortable)) .klar-list-item__leading--icon { width: 22px; height: 22px; }
.klar-list-item__body {
  display: flex;
  flex: 1 1 auto;
  flex-direction: column;
  gap: 1px;
  min-width: 0;
}
.klar-list-item__title {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-weight: var(--klar-weight-medium);
  color: var(--klar-text);
}
.klar-list-item__secondary {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-secondary);
}"""
        -- A long meta text is cut (the whole text is the tooltip); it never pushes the
        -- title out of the row.
        ++ """
.klar-list-item__meta {
  flex: 0 1 auto;
  min-width: 0;
  max-width: 45%;
  overflow: hidden;
  text-overflow: ellipsis;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
  white-space: nowrap;
}
.klar-list-item__trailing {
  display: flex;
  flex: none;
  align-items: center;
  gap: var(--klar-space-1);
  padding: 0 var(--klar-space-2) 0 0;
}
.klar-list__heading {
  padding: var(--klar-space-3) var(--klar-space-3) var(--klar-space-1);
  font-size: var(--klar-text-xs);
  font-weight: var(--klar-weight-bold);
  letter-spacing: 0.06em;
  text-transform: uppercase;
  color: var(--klar-text-muted);
  list-style: none;
}
.klar-list-item--skeleton .klar-list-item__main { pointer-events: none; }"""
        -- A disabled row keeps its button or link, so it must not look clickable.
        ++ """
.klar-list-item--disabled a.klar-list-item__main { text-decoration: none; }
@media (forced-colors: active) {"""
        -- The colored strip of `accent` is a background, which the high-contrast mode removes.
        ++ """
  .klar-list-item--accent::before {
    forced-color-adjust: none;
    background: CanvasText;
  }"""
        -- The tint of the selected row is a background too: its strip is drawn in Highlight, beside
        -- the Highlight outline of the selected rows below.
        ++ """
  .klar-list-item--selected::before {
    forced-color-adjust: none;
    background: Highlight;
  }
  .klar-list-item--disabled .klar-list-item__main { color: GrayText; }
}"""
        -- ==========================================================================
        -- Timeline
        -- ==========================================================================
        ++ """
.klar-timeline {
  --_time-w: 52px;
  --_rail-w: 24px;
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-4);
  min-width: 0;
}
.klar-timeline--scroll {
  overflow-y: auto;
  padding-right: var(--klar-space-1);
}"""
        -- Until the application gives the zone every time ends in " UTC": the time
        -- column is wide enough for "14:05 UTC", so the text never runs under the rail.
        ++ """
.klar-timeline--utc { --_time-w: calc(var(--klar-space-12) + var(--klar-space-8) + var(--klar-space-1)); }
.klar-timeline__days {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-4);
  min-width: 0;
}
.klar-timeline__day {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  min-width: 0;
}
.klar-timeline__day-title {
  display: flex;
  align-items: baseline;
  gap: var(--klar-space-2);
  margin: 0;
  padding-left: calc(var(--_time-w) + var(--_rail-w) + var(--klar-space-2h));
  font-size: var(--klar-text-sm);
  line-height: 1.3;
}
.klar-timeline__day-name { font-weight: var(--klar-weight-bold); color: var(--klar-text); }
.klar-timeline__day-date { color: var(--klar-text-muted); }
.klar-timeline__list {
  display: flex;
  flex-direction: column;
  margin: 0;
  padding: 0;
  list-style: none;
}
.klar-timeline__item {
  --_c: var(--klar-gray-400);
  position: relative;
  display: grid;
  grid-template-columns: var(--_time-w) var(--_rail-w) minmax(0, 1fr);
  padding-bottom: 14px;
}
.klar-timeline__item:last-child { padding-bottom: 2px; }
.klar-timeline__item--primary, .klar-timeline__item--info { --_c: var(--klar-blue-500); }
.klar-timeline__item--success { --_c: var(--klar-green-500); }
.klar-timeline__item--warning { --_c: var(--klar-amber-500); }
.klar-timeline__item--danger { --_c: var(--klar-red-500); }"""
        -- The thin gray line between the markers of one day.
        ++ """
.klar-timeline__item::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: calc(var(--_time-w) + var(--_rail-w) / 2);
  width: 1px;
  margin-left: -0.5px;
  background: var(--klar-border);
}
.klar-timeline__item:first-child::before { top: var(--klar-space-2h); }
.klar-timeline__item:last-child::before { bottom: auto; height: 10px; }
.klar-timeline__item:only-child::before { display: none; }
.klar-timeline__item:first-child:last-child::before { display: none; }
.klar-timeline__time {
  padding-right: var(--klar-space-2);
  font-size: var(--klar-text-sm);
  line-height: 20px;
  text-align: right;
  color: var(--klar-text-muted);
  white-space: nowrap;
}
.klar-timeline__rail {
  position: relative;
  z-index: 1;
  display: flex;
  justify-content: center;
  align-items: flex-start;
}
.klar-timeline__marker {
  display: flex;
  align-items: center;
  justify-content: center;
  box-sizing: border-box;
  width: 20px;
  height: 20px;
  background: var(--klar-surface);
  border: 1px solid var(--_c);
  border-radius: 50%;
  color: var(--_c);
}
.klar-timeline__marker .klar-icon { --klar-icon-size: 12px; }
.klar-timeline__marker--dot {
  width: 9px;
  height: 9px;
  margin-top: 5.5px;
  background: var(--_c);
  box-shadow: 0 0 0 3px var(--klar-surface);
}
.klar-timeline__content {
  min-width: 0;
  padding-left: var(--klar-space-2h);
}
.klar-timeline__headline {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 2px var(--klar-space-3);
  min-height: 20px;
}
.klar-timeline__title {
  font-weight: var(--klar-weight-medium);
  line-height: 20px;
  color: var(--klar-text);
  overflow-wrap: anywhere;
}"""
        -- The chosen event (Timeline.selected): a tint and an accent bar on its content.
        ++ """
.klar-timeline__item--selected .klar-timeline__content {
  background: var(--klar-primary-subtle);
  border-radius: var(--klar-radius);
  box-shadow: inset 2px 0 0 var(--klar-primary);
}
@media (forced-colors: active) {
  .klar-timeline__item--selected .klar-timeline__content { outline: 2px solid Highlight; }
}"""
        -- An event that leads somewhere (withHref, withOnClick): a link in the title.
        ++ """
.klar-timeline__title--link {
  margin: 0;
  padding: 0;
  border: 0;
  border-radius: var(--klar-radius-sm);
  background: none;
  color: var(--klar-text-link);
  font: inherit;
  font-weight: var(--klar-weight-medium);
  text-align: start;
  text-decoration: none;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-timeline__title--link:hover { text-decoration: underline; }
}
.klar-timeline__title--link:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: 1px;
}
@media (forced-colors: active) {
  .klar-timeline__title--link { color: LinkText; }
  .klar-timeline__title--link:focus-visible { outline-color: Highlight; }
}
.klar-timeline__author {
  display: inline-flex;
  flex: 0 1 auto;
  min-width: 0;
  max-width: 100%;
  white-space: nowrap;
  align-items: center;
  gap: var(--klar-space-1h);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-secondary);
}
.klar-timeline__author > .klar-avatar { flex: none; }
.klar-timeline__author-name {
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
}
.klar-timeline__description {
  max-width: 76ch;
  margin: 2px 0 0;
  font-size: var(--klar-text-sm);
  line-height: 1.5;
  color: var(--klar-text-secondary);
  overflow-wrap: anywhere;
}
.klar-timeline__details { margin-top: var(--klar-space-1); }
.klar-timeline__summary {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
  padding: 2px 0;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-link);
  cursor: pointer;
  list-style: none;
  -webkit-user-select: none;
  user-select: none;
}
.klar-timeline__summary::-webkit-details-marker { display: none; }
@media (hover: hover) {
  .klar-timeline__summary:hover { text-decoration: underline; }
}
.klar-timeline__summary .klar-icon { transition: transform var(--klar-dur-fast) var(--klar-ease); }
.klar-timeline__details[open] > .klar-timeline__summary .klar-icon { transform: rotate(90deg); }
.klar-timeline__summary-hide { display: none; }
.klar-timeline__details[open] > .klar-timeline__summary .klar-timeline__summary-show { display: none; }
.klar-timeline__details[open] > .klar-timeline__summary .klar-timeline__summary-hide { display: inline; }
.klar-timeline__details-body {
  max-width: 76ch;
  margin-top: var(--klar-space-1h);
  padding: var(--klar-space-2) var(--klar-space-3);
  background: var(--klar-surface-subtle);
  border-left: 2px solid var(--klar-border-strong);
  border-radius: 0 var(--klar-radius) var(--klar-radius) 0;
  font-size: var(--klar-text-sm);
}
.klar-timeline__footer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1) var(--klar-space-3);
  min-height: 32px;
  padding-left: calc(var(--_time-w) + var(--_rail-w) + var(--klar-space-2h));
}
.klar-timeline__footer-text {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}
.klar-timeline__footer-text--error { color: var(--klar-red-700); }
.klar-timeline__list--skeleton .klar-timeline__time { display: block; padding-top: 5px; }
.klar-timeline__list--skeleton .klar-timeline__content { display: flex; flex-direction: column; gap: var(--klar-space-2); padding-top: 5px; }
.klar-timeline__list--skeleton .klar-timeline__rail { padding-top: 0; }"""
        -- Compact: a dot, one line per event, the time at the right.
        ++ """
.klar-timeline--compact {
  --_time-w: 0px;
  --_rail-w: 16px;
  gap: var(--klar-space-2h);
}
.klar-timeline--compact .klar-timeline__days { gap: var(--klar-space-2h); }
.klar-timeline--compact .klar-timeline__day-title { padding-left: 0; }
.klar-timeline--compact .klar-timeline__footer { padding-left: 0; }
.klar-timeline--compact .klar-timeline__item {
  grid-template-columns: var(--_rail-w) minmax(0, 1fr);
  padding-bottom: var(--klar-space-1);
}
.klar-timeline--compact .klar-timeline__item:last-child { padding-bottom: 0; }
.klar-timeline--compact .klar-timeline__item::before { left: calc(var(--_rail-w) / 2); }
.klar-timeline--compact .klar-timeline__item:first-child::before { top: var(--klar-space-2h); }
.klar-timeline--compact .klar-timeline__item:last-child::before { height: 10px; }
.klar-timeline--compact .klar-timeline__marker--dot {
  width: 7px;
  height: 7px;
  margin-top: 6.5px;
  box-shadow: 0 0 0 2px var(--klar-surface);
}
.klar-timeline--compact .klar-timeline__content { padding-left: var(--klar-space-1h); }
.klar-timeline__line {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  min-height: 20px;
  min-width: 0;
}
.klar-timeline--compact .klar-timeline__title {
  flex: none;
  max-width: 55%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}"""
        -- The description gives way first (shrink factor 20), then the author's name.
        ++ """
.klar-timeline--compact .klar-timeline__description {
  flex: 1 20 auto;
  min-width: 0;
  max-width: none;
  margin: 0;
  color: var(--klar-text-muted);
}
.klar-timeline--compact .klar-timeline__time {
  flex: none;
  margin-left: auto;
  padding: 0;
}
.klar-timeline--compact .klar-timeline__details-body { margin-top: var(--klar-space-1); }
.klar-timeline--compact .klar-timeline__details { margin-top: 0; }"""
        -- ==========================================================================
        -- JSON viewer
        -- ==========================================================================
        ++ """
.klar-json {
  min-width: 0;
  background: var(--klar-surface);
  border: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg);
  font-family: var(--klar-font-mono);
  font-size: var(--klar-text-sm);
  line-height: 20px;
  color: var(--klar-text);
}
.klar-json--error {
  padding: var(--klar-space-3) var(--klar-space-4);
  color: var(--klar-red-700);
  font-family: var(--klar-font);
}
.klar-json__toolbar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: var(--klar-space-1);
  padding: var(--klar-space-1h) var(--klar-space-2);
  background: var(--klar-surface-subtle);
  border-bottom: 1px solid var(--klar-border);
  border-radius: var(--klar-radius-lg) var(--klar-radius-lg) 0 0;
  font-family: var(--klar-font);
}
.klar-json__find {
  display: flex;
  flex: 1 1 auto;
  align-items: center;
  justify-content: flex-end;
  gap: var(--klar-space-1);
  min-inline-size: 0;
}
.klar-json__find-input { flex: 1 1 8rem; max-inline-size: 18rem; min-inline-size: 6rem; }
.klar-json__find-count {
  min-inline-size: 4.5em;
  color: var(--klar-text-secondary);
  font-size: var(--klar-text-xs);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}"""
        -- The current match: its row is tinted and its marks get a ring, so it stands out among the others.
        ++ """
.klar-json__row--found,
.klar-json__node--found > .klar-json__toggle {
  background: var(--klar-primary-subtle);
  border-radius: var(--klar-radius);
}
.klar-json__row--found .klar-highlight,
.klar-json__node--found > .klar-json__toggle .klar-highlight {
  box-shadow: 0 0 0 2px var(--klar-primary);
}
@media (forced-colors: active) {
  .klar-json__row--found .klar-highlight,
  .klar-json__node--found > .klar-json__toggle .klar-highlight {
    outline: 2px solid CanvasText;
  }
}
.klar-json__scroll {
  overflow: auto;
  padding: var(--klar-space-2) var(--klar-space-3) var(--klar-space-2h);
}
.klar-json__tree,
.klar-json__children {
  margin: 0;
  padding: 0;
  list-style: none;
}
.klar-json__children {
  margin-left: 5px;
  padding-left: 15px;
  border-left: 1px solid var(--klar-border-subtle);
}"""
        -- Every row is about 24px high, so that a toggle is a target of at least 24px (WCAG 2.5.8).
        ++ """
.klar-json__row {
  display: block;
  padding: 3px 0 3px 17px;
  overflow-wrap: anywhere;
}
.klar-json__node { display: block; }"""
        -- Every row is a treeitem with one tab stop: the ring goes around the row's own
        -- line, never around a whole open node.
        ++ """
.klar-json__row:focus-visible,
.klar-json__node:focus-visible { outline: none; }
.klar-json__row:focus-visible,
.klar-json__node:focus-visible > .klar-json__toggle {
  border-radius: var(--klar-radius);
  box-shadow: inset 0 0 0 2px var(--klar-focus-color);
}
.klar-json__toggle {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1h);
  max-width: 100%;
  min-height: 24px;
  padding: 0 var(--klar-space-1) 0 0;
  background: transparent;
  border: 0;
  border-radius: var(--klar-radius);
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
@media (hover: hover) {
  .klar-json__toggle:hover { background: var(--klar-gray-100); }
  .klar-json__node--found > .klar-json__toggle:hover { background: var(--klar-primary-subtle-hover); }
}
.klar-json__text {
  min-width: 0;
  overflow-wrap: anywhere;
}
.klar-json__chevron {
  display: inline-flex;
  flex: none;
  align-self: center;
  width: 12px;
  color: var(--klar-gray-500);
}
.klar-json__chevron .klar-icon { transition: transform var(--klar-dur-fast) var(--klar-ease); }
.klar-json__node--open > .klar-json__toggle .klar-json__chevron .klar-icon { transform: rotate(90deg); }
.klar-json__key { color: var(--klar-blue-800); }
.klar-json__index { color: var(--klar-text-muted); }
.klar-json__string { color: var(--klar-green-700); }
.klar-json__string--cut { cursor: help; }
.klar-json__number { color: var(--klar-blue-600); }
.klar-json__boolean { color: var(--klar-amber-700); }
.klar-json__null { color: var(--klar-text-muted); font-style: italic; }
.klar-json__punct { color: var(--klar-text-muted); }
.klar-json__hint { color: var(--klar-text-muted); white-space: pre-wrap; }
.klar-json__summary {
  margin-left: var(--klar-space-2);
  font-family: var(--klar-font);
  font-size: var(--klar-text-xs);
  color: var(--klar-text-muted);
}
.klar-json__close { padding-left: 17px; }
.klar-json__more {
  padding: 0;
  background: none;
  border: 0;
  font-family: var(--klar-font);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-link);
  cursor: pointer;
}
@media (hover: hover) {
  .klar-json__more:hover { text-decoration: underline; }
}"""
        -- "Show all" after a cut string: for the mouse; the keyboard uses Enter on the row.
        ++ """
.klar-json__expand {
  margin-left: var(--klar-space-2);
  font-family: var(--klar-font);
  font-size: var(--klar-text-xs);
  color: var(--klar-text-link);
  cursor: pointer;
}
@media (hover: hover) {
  .klar-json__expand:hover { text-decoration: underline; }
}
@media (forced-colors: active) {
  .klar-json__row:focus-visible,
  .klar-json__node:focus-visible > .klar-json__toggle {
    outline: 2px solid Highlight;
    outline-offset: -2px;
  }
}"""
        -- ==========================================================================
        -- Tree
        -- ==========================================================================
        ++ """
.klar-tree-wrap {
  --_h: 28px;
  position: relative;
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-2);
  min-width: 0;
}"""
        -- The element with the id of the tree lies over it and takes no clicks. It holds
        -- the focus only for a moment (after "Try again", or from Klar.focus) and hands
        -- it to a node when there is one; while there is none it shows the focus.
        ++ """
.klar-tree__anchor {
  position: absolute;
  inset: 0;
  pointer-events: none;
  border-radius: var(--klar-radius);
}
.klar-tree__anchor:focus { outline: none; }
.klar-tree__anchor:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: 2px;
}"""
        -- The slot of the "Old data" marker: always there, and no box of its own.
        ++ """
.klar-tree__notice { display: contents; }
.klar-tree__state { display: flex; flex-direction: column; }
.klar-tree--compact,
:where([data-klar-density="compact"]) .klar-tree:where(:not(.klar-tree--compact, .klar-tree--comfortable)) { --_h: 24px; }
.klar-tree__scroll { overflow: auto; }"""
        -- Tree.virtual: every row has the height the tree is given, and the spacers that
        -- stand for the rows not drawn are not list items.
        ++ """
.klar-tree__scroll--virtual .klar-tree__item,
.klar-tree__scroll--virtual .klar-tree__status { box-sizing: border-box; overflow: hidden; }
.klar-tree__scroll--virtual li[role="presentation"] { list-style: none; }
.klar-tree,
.klar-tree__group {
  margin: 0;
  padding: 0;
  list-style: none;
}
.klar-tree__item {
  list-style: none;
}
.klar-tree__item:focus,
.klar-tree__item:focus-visible { outline: none; }
.klar-tree__row {
  position: relative;
  display: flex;
  align-items: center;
  gap: var(--klar-space-1h);
  height: var(--_h);
  padding: 0 var(--klar-space-2) 0 calc(var(--klar-space-2) + var(--klar-level, 0) * var(--klar-space-4));
  border-radius: var(--klar-radius);
  color: var(--klar-text);
  cursor: pointer;
  touch-action: manipulation;
  -webkit-user-select: none;
  user-select: none;
}"""
        -- Thin gray guide lines: one per level, drawn in the row's indent so they
        -- join from row to row.
        ++ """
.klar-tree__row::before,
.klar-tree__status::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: var(--klar-space-2);
  width: calc(var(--klar-level, 0) * 16px);
  background-image: repeating-linear-gradient(
    90deg,
    transparent 0,
    transparent 7px,
    var(--klar-border) 7px,
    var(--klar-border) 8px,
    transparent 8px,
    transparent 16px
  );
  pointer-events: none;
}
@media (hover: hover) {
  .klar-tree__row:hover { background: var(--klar-surface-hover); }
}
.klar-tree__row--selected { background: var(--klar-selection); }
@media (hover: hover) {
  .klar-tree__row--selected:hover { background: var(--klar-primary-subtle-hover); }
}
.klar-tree__item:focus-visible > .klar-tree__row {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
}
.klar-tree__row--disabled {
  color: var(--klar-text-disabled);
  cursor: not-allowed;
}"""
        -- A node that cannot be selected does not light up under the pointer.
        ++ """
@media (hover: hover) {
  .klar-tree__row--disabled:not(.klar-tree__row--selected):hover { background: transparent; }
}
.klar-tree__toggle {
  display: inline-flex;
  flex: none;
  align-items: center;
  justify-content: center;
  width: 16px;
  height: 16px;
  padding: 0;
  background: transparent;
  border: 0;
  border-radius: var(--klar-radius-sm);
  color: var(--klar-gray-500);
  cursor: pointer;
  position: relative;
  touch-action: manipulation;
}
@media (hover: hover) {
  .klar-tree__toggle:hover { background: var(--klar-gray-150); color: var(--klar-text); }
}"""
        -- A finger needs a 24px target; the hit box grows, the 16px box does not.
        ++ """
@media (any-pointer: coarse) {
  .klar-tree__toggle::after {
    content: "";
    position: absolute;
    inset: -4px;
  }
}
.klar-tree__toggle .klar-icon { transition: transform var(--klar-dur-fast) var(--klar-ease); }
.klar-tree__item[aria-expanded="true"] > .klar-tree__row .klar-tree__toggle .klar-icon { transform: rotate(90deg); }
.klar-tree__spacer {
  flex: none;
  width: 16px;
}
.klar-tree__check {
  display: inline-flex;
  flex: none;
  align-items: center;
}
.klar-tree__icon {
  display: inline-flex;
  flex: none;
  color: var(--klar-gray-600);
}
.klar-tree__label {
  flex: 1 1 auto;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-tree__description,
.klar-tree__count {
  flex: none;
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
}
.klar-tree__description {
  max-width: 40%;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.klar-tree__badge { display: inline-flex; flex: none; }"""
        -- The trailing amount (a balance): last on the row, never cut before the label is
        -- (the label shrinks first; it takes the free space, so the amount is at the end).
        ++ """
.klar-tree__amount {
  flex: none;
  padding-inline-start: var(--klar-space-2);
  text-align: end;
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}
.klar-tree__status {
  position: relative;
  display: flex;
  align-items: center;
  min-height: var(--_h);
  padding: 0 var(--klar-space-2) 0 calc(var(--klar-space-2) + var(--klar-level, 0) * var(--klar-space-4) + 22px);
  font-size: var(--klar-text-sm);
  color: var(--klar-text-muted);
  list-style: none;
}
.klar-tree__status-text {
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-2);
}
.klar-tree__status-text--error { color: var(--klar-red-700); }
.klar-tree__skeleton {
  display: flex;
  flex-direction: column;
  gap: var(--klar-space-3);
  padding: var(--klar-space-2);
}
.klar-tree__skeleton-row { padding-left: calc(var(--klar-level, 0) * var(--klar-space-4) + 22px); }"""
        -- Under an open lazy node whose children nobody has asked for: the start of this
        -- animation (it does nothing visible) is the message that asks for them. Its
        -- length is not a motion token, so reduced motion does not switch it off.
        ++ """
.klar-tree__autoload {
  position: absolute;
  width: 0;
  height: 0;
  pointer-events: none;
  animation: klar-tree-autoload 1ms;
}
@keyframes klar-tree-autoload {
  from { opacity: 0.99; }
  to { opacity: 1; }
}"""
        -- "Load" beside it: hidden for its first second, the time the automatic request
        -- normally takes to turn the row into a loading one, and shown at once where all
        -- animations are switched off, so an open lazy node is never a dead end.
        ++ """
.klar-tree__load {
  display: inline-flex;
  margin-inline-start: var(--klar-space-2);
  animation: klar-tree-wait 1s;
}
@keyframes klar-tree-wait {
  from, to { visibility: hidden; }
}"""
        -- Windows high contrast: the states that only a background or a color shows.
        ++ """
@media (forced-colors: active) {
  .klar-tree__row--selected {
    forced-color-adjust: none;
    background: Highlight;
    color: HighlightText;
  }
  .klar-tree__row--selected .klar-tree__icon,
  .klar-tree__row--selected .klar-tree__description,
  .klar-tree__row--selected .klar-tree__count,
  .klar-tree__row--selected .klar-tree__toggle {
    color: HighlightText;
  }
  .klar-tree__item:focus-visible > .klar-tree__row,
  .klar-tree__anchor:focus-visible {
    outline: 2px solid CanvasText;
  }
  .klar-tree__row--disabled,
  .klar-tree__row--disabled .klar-tree__description,
  .klar-tree__row--disabled .klar-tree__count {
    color: GrayText;
  }
}"""
        -- ==========================================================================
        -- Forced colors (Windows high contrast): keep the marks that carry data.
        -- ==========================================================================
        ++ """
@media (forced-colors: active) {
  .klar-chart__bar,
  .klar-chart__segment,
  .klar-chart__point,
  .klar-chart__line,
  .klar-chart__area,
  .klar-chart__swatch,
  .klar-chart__gauge-arc,
  .klar-meter__zone,
  .klar-meter__marker,
  .klar-progress__bar,
  .klar-progress__segment,
  .klar-progress-ring__arc,
  .klar-avatar,
  .klar-timeline__marker {
    forced-color-adjust: none;
  }"""
        -- the halo that parts a marker from its line takes the high contrast canvas
        ++ """
  .klar-chart__point::before { background: Canvas; }"""
        -- a reference line, its label and its legend swatch in the text color
        ++ """
  .klar-chart__reference,
  .klar-chart__reference--v::before,
  .klar-chart__swatch.klar-chart__swatch--reference { border-color: CanvasText; }
  .klar-chart__annotation { border-color: CanvasText; }
  .klar-chart__annotation-label,
  .klar-chart__reference-label {
    border: 1px solid CanvasText;
    background: Canvas;
    color: CanvasText;
  }
  .klar-list-item--selected {
    outline: 2px solid Highlight;
    outline-offset: -2px;
  }
}
"""
