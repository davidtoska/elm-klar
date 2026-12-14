module Klar.PermissionMatrix.Columns exposing
    ( Span
    , chunk
    , overscan
    , span
    )

{-| The window of role columns of a wide matrix: which columns are drawn for a sideways
scroll offset.

Every change of the drawn columns is a render of the whole matrix (the pass over every cell
and every drawn row), and a scroll event that does not change them sends no message at all.
So the window depends on the offset only through one number, the chunk of `chunk` columns
that the first column in view falls in: a sideways scroll draws again once per `chunk`
columns, and then the columns at both ends change in the same render. (A window whose start
and end are each rounded to a chunk, as `Klar.Internal.Window` does for rows, moves its start
and its end at different offsets, so it renders twice as often for the same columns drawn.)

The columns in view are always drawn, with at least `overscan` columns more on each side; at
most `chunk - 1` columns more trail behind the view, and as many lead ahead of it.

-}

import Klar.Internal.Window as Window


{-| The role columns drawn: from `first` up to, not including, `end` (role places, from 0).
-}
type alias Span =
    { first : Int
    , end : Int
    }


{-| How many columns the window moves at a time.
-}
chunk : Int
chunk =
    16


{-| How many columns are drawn at least beyond each side of the view.
-}
overscan : Int
overscan =
    4


{-| The columns drawn for a sideways scroll offset, with the role columns as
`Klar.Internal.Window` sees rows: `rowHeight` is the width of a column, `viewport` the width
they are seen in and `count` how many there are. The offset is clamped to the columns.
-}
span : Window.Geometry -> Float -> Span
span geometry left =
    let
        width =
            max 1 geometry.rowHeight

        count =
            max 0 geometry.count

        viewport =
            max 0 geometry.viewport

        farthest =
            max 0 (count * width - viewport)

        offset =
            clamp 0 (toFloat farthest) left

        firstInView =
            min (max 0 (count - 1)) (floor (offset / toFloat width))

        -- the columns in view: a column cut at the left edge, and the ones the box shows
        inView =
            ceiling (toFloat viewport / toFloat width) + 1

        start =
            firstInView // chunk * chunk
    in
    { first = max 0 (start - overscan)
    , end = min count (start + chunk + inView + overscan)
    }
