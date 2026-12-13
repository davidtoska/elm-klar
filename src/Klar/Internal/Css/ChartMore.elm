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
"""
