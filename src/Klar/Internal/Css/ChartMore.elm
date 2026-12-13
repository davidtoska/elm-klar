module Klar.Internal.Css.ChartMore exposing (css)

{-| The rules of the combo, scatter and heat map charts, part of the stylesheet of the
package. Edit the CSS here; `Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    """
/* ==========================================================================
   Combo, scatter and heat map charts. They share the frame, the plot, the
   axes and the legend of the line and bar charts (Display.elm).
   ========================================================================== */

.klar-chart--combo,
.klar-chart--scatter,
.klar-chart--heatmap {
  min-width: 0;
}

.klar-chart--combo .klar-chart__plot,
.klar-chart--scatter .klar-chart__plot,
.klar-chart--heatmap .klar-chart__plot {
  position: relative;
  min-width: 0;
}

/* Heat map: a grid of cells; seven steps of the first chart color. The first five are mixed
   into the surface and carry --klar-text; the last two are the chart color itself and the
   chart color darkened with the text color (lighter in a dark mode), and carry --klar-on-primary.
   A text color that works on every mix between the two does not exist, so there is a jump
   between the fifth and sixth step. scripts/chart-contrast.mjs checks 4.5:1 in every theme and mode. */
.klar-chart__cells {
  position: absolute;
  inset: 0;
  display: grid;
  grid-template-columns: repeat(var(--klar-cols, 1), minmax(0, 1fr));
  grid-template-rows: repeat(var(--klar-rows, 1), minmax(0, 1fr));
  gap: 1px;
}

.klar-chart--heatmap .klar-chart__slot:hover { background: transparent; }

.klar-chart--heatmap .klar-chart__slot--button:focus-visible { background: transparent; }

.klar-chart__cell {
  position: absolute;
  inset: 0;
  display: flex;
  align-items: center;
  justify-content: center;
  overflow: hidden;
  border-radius: var(--klar-radius-sm);
  font-size: var(--klar-text-xs);
}

.klar-chart--heatmap .klar-chart__slot--button:hover .klar-chart__cell,
.klar-chart--heatmap .klar-chart__slot--button:focus-visible .klar-chart__cell {
  box-shadow: inset 0 0 0 2px var(--klar-text);
}

.klar-chart__cell-value {
  max-width: 100%;
  overflow: hidden;
  text-overflow: clip;
  white-space: nowrap;
}

.klar-chart-h0 { background: color-mix(in srgb, var(--klar-chart-1) 6%, var(--klar-surface)); color: var(--klar-text); }
.klar-chart-h1 { background: color-mix(in srgb, var(--klar-chart-1) 14%, var(--klar-surface)); color: var(--klar-text); }
.klar-chart-h2 { background: color-mix(in srgb, var(--klar-chart-1) 23%, var(--klar-surface)); color: var(--klar-text); }
.klar-chart-h3 { background: color-mix(in srgb, var(--klar-chart-1) 32%, var(--klar-surface)); color: var(--klar-text); }
.klar-chart-h4 { background: color-mix(in srgb, var(--klar-chart-1) 40%, var(--klar-surface)); color: var(--klar-text); }
.klar-chart-h5 { background: color-mix(in srgb, var(--klar-chart-1) 100%, var(--klar-surface)); color: var(--klar-on-primary); }
.klar-chart-h6 { background: color-mix(in srgb, var(--klar-chart-1) 75%, var(--klar-text)); color: var(--klar-on-primary); }

.klar-chart__cell--gap {
  background: repeating-linear-gradient(
    135deg,
    transparent 0,
    transparent 3px,
    var(--klar-chart-track) 3px,
    var(--klar-chart-track) 4px
  );
  box-shadow: inset 0 0 0 1px var(--klar-chart-track);
  color: var(--klar-text-muted);
}

/* The legend: a gradient bar with the low and the high end written beside it. */
.klar-chart__scale {
  display: flex;
  align-items: center;
  gap: var(--klar-space-2);
  font-size: var(--klar-text-xs);
  color: var(--klar-text-secondary);
}

.klar-chart__scale-end { white-space: nowrap; }

.klar-chart__scale-bar {
  flex: 0 1 calc(5 * var(--klar-space-12));
  min-width: var(--klar-space-12);
  height: var(--klar-space-2);
  border-radius: var(--klar-radius-sm);
  background: linear-gradient(
    90deg,
    color-mix(in srgb, var(--klar-chart-1) 6%, var(--klar-surface)),
    color-mix(in srgb, var(--klar-chart-1) 75%, var(--klar-text))
  );
}

/* Combo: the second value axis stands in a third column, to the right of the plot. */
.klar-chart__frame--y2 {
  grid-template-columns:
    min(var(--klar-chart-gutter, 40px), 38%)
    minmax(0, 1fr)
    min(var(--klar-chart-gutter2, 40px), 38%);
  padding-right: 0;
}

.klar-chart__y2 {
  position: relative;
  grid-column: 3;
  grid-row: 1;
}

.klar-chart__y2 .klar-chart__tick {
  right: auto;
  left: 0;
  text-align: left;
}
"""
