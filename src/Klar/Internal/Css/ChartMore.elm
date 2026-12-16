module Klar.Internal.Css.ChartMore exposing (css)

{-| The rules of the combo, scatter and heat map charts and of the keyboard path of
every chart (`Klar.Chart.Keys`), part of the stylesheet of the
package. Edit the CSS here; `Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Combo, scatter and heat map charts. They share the frame, the plot, the
    -- axes and the legend of the line and bar charts (Display.elm).
    -- ==========================================================================
    """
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
}"""
        -- Heat map: a grid of cells; seven steps of the first chart color. The first five are mixed
        -- into the surface and carry --klar-text; the last two are the chart color itself and the
        -- chart color darkened with the text color (lighter in a dark mode), and carry --klar-on-primary.
        -- A text color that works on every mix between the two does not exist, so there is a jump
        -- between the fifth and sixth step. scripts/chart-contrast.mjs checks 4.5:1 in every theme and mode.
        ++ """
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
.klar-chart-h6 { background: color-mix(in srgb, var(--klar-chart-1) 75%, var(--klar-text)); color: var(--klar-on-primary); }"""
        -- A cell in a named zone (Chart.thresholds): the zone's tone (--_c from its
        -- klar-chart-t-* class) mixed into the surface, so the text color reads on it in
        -- light and dark mode. The state is also in words in the tooltip and the table.
        ++ """
.klar-chart__cell--state {
  background: color-mix(in srgb, var(--_c) 40%, var(--klar-surface));
  color: var(--klar-text);
}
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
}"""
        -- The legend: a gradient bar with the low and the high end written beside it.
        ++ """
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
}"""
        -- Combo: the second value axis stands in a third column, to the right of the plot.
        ++ """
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
}"""
        -- ==========================================================================
        -- The keyboard path of every chart (Klar.Chart.Keys): one hidden radio before
        -- each category, point, cell or legend button; one Tab stop per plot, the arrow
        -- keys move from radio to radio. The radio with the keyboard focus draws the
        -- slot after it as a hovered one: wash, guide line, quiet points, focus ring and
        -- tooltip (data-tip). The wrapper has no box, so the slot keeps its grid cell.
        -- ==========================================================================
        ++ """
.klar-chart__keyed { display: contents; }"""
        -- Out of flow at its static place, invisible and never hit by the pointer.
        ++ """
.klar-chart__key {
  position: absolute;
  width: 1px;
  height: 1px;
  margin: 0;
  padding: 0;
  overflow: hidden;
  clip-path: inset(50%);
  opacity: 0;
  pointer-events: none;
  appearance: none;
}
.klar-chart__key:focus-visible + .klar-chart__slot {
  z-index: 1;
  outline: 2px solid var(--klar-focus-color);
  outline-offset: -2px;
  background: var(--klar-chart-hover);
}
.klar-chart__slots:not(.klar-chart__bars) .klar-chart__key:focus-visible + .klar-chart__slot::before { opacity: 1; }
.klar-chart__key:focus-visible + .klar-chart__slot .klar-chart__point--quiet { opacity: 1; }"""
        -- The tip is data-keytip on a plain slot and data-tip on a button slot. display: the
        -- generic [data-tip]::after of the tooltips (Overlay.elm) is hidden until hover or
        -- focus of its own element. No animation: the tip follows the keys.
        ++ """
.klar-chart__key:focus-visible + .klar-chart__slot::after {
  content: attr(data-keytip);
  display: block;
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
.klar-chart__key:focus-visible + .klar-chart__slot--button::after { content: attr(data-tip); }
.klar-chart__key:focus-visible + .klar-chart__slot--tip-start::after {
  left: 0;
  translate: none;
}
.klar-chart__key:focus-visible + .klar-chart__slot--tip-end::after {
  left: auto;
  right: 0;
  translate: none;
}
.klar-chart__plot--horizontal .klar-chart__key:focus-visible + .klar-chart__slot::after {
  bottom: auto;
  top: 50%;
  left: auto;
  right: var(--klar-space-1);
  translate: 0 -50%;
}"""
        -- A heat map cell keeps its color: the ring is drawn inside the cell, as on hover.
        ++ """
.klar-chart--heatmap .klar-chart__key:focus-visible + .klar-chart__slot { background: transparent; }
.klar-chart--heatmap .klar-chart__key:focus-visible + .klar-chart__slot .klar-chart__cell {
  box-shadow: inset 0 0 0 2px var(--klar-text);
}
.klar-chart__key:focus-visible + .klar-chart__legend-item--button {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: 0;
  background: var(--klar-chart-hover);
}
@media (forced-colors: active) {
  .klar-chart__key:focus-visible + .klar-chart__slot,
  .klar-chart__key:focus-visible + .klar-chart__legend-item--button {
    outline: 2px solid Highlight;
  }
  .klar-chart__key:focus-visible + .klar-chart__slot::after {
    border: 1px solid CanvasText;
    background: Canvas;
    color: CanvasText;
  }
}
"""
