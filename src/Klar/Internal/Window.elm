module Klar.Internal.Window exposing
    ( Geometry
    , Window
    , clampScroll
    , isDrawn
    , maxHeight
    , rowSpace
    , rowsPerScreen
    , scrollToRow
    , scrolledHeight
    , window
    )

{-| The arithmetic of a list that draws only the rows in view: which rows to draw
for a scroll offset, how much room the rows that are not drawn take, and where to
scroll to bring a row into view. Every row has the same height in pixels.

Browsers cannot draw an element taller than about 17 to 33 million pixels, so a
list of a million rows cannot be as tall as its rows. Above `maxHeight` the rows
are drawn in a room of `maxHeight` pixels: the scroll offset is scaled to the
rows (`rowSpace`), so the thumb at the end shows the last row, and the drawn
rows are placed where the offset says. Below it nothing is scaled.

`Klar.Table` (the rows of a long table) and `Klar.VirtualList` (the rows of a long
list) both use it, so a row that is at the top of one is at the top of the other.

-}


{-| What the arithmetic needs to know. `viewport` is the height in pixels of the
room the rows are seen in (a table does not count its sticky header), `count` the
number of rows and `rowHeight` the height of each.
-}
type alias Geometry =
    { rowHeight : Int
    , viewport : Int
    , count : Int
    }


{-| The rows to draw: from `first` up to, not including, `end`, and the height in
pixels of the empty room before them and after them.
-}
type alias Window =
    { first : Int
    , end : Int
    , before : Int
    , after : Int
    }


{-| The rows in view at this scroll offset, and `overscan` more on each side, so
that a quick scroll does not show empty room before the next message arrives.
The window starts and ends at a multiple of `chunk` rows (or at the end of the
list), so that it moves a chunk at a time: a few rows of scrolling change
nothing, and a screenful changes one chunk, which a keyed list diffs without
moving the rows that stay (moving a row takes the keyboard focus out of it).
-}
window : { overscan : Int, chunk : Int } -> Geometry -> Float -> Window
window { overscan, chunk } geometry scroll =
    let
        height =
            max 1 geometry.rowHeight

        size =
            max 1 chunk

        offset =
            clampScroll geometry scroll

        -- the offset among the rows; the same as `offset` unless scaled
        top =
            rowSpace geometry scroll

        firstInView =
            floor (top / toFloat height)

        inView =
            ceiling (toFloat (max 0 geometry.viewport) / toFloat height) + 1

        -- scaled, the rows drawn may not start above the room nor end below it:
        -- near either end fewer rows are drawn beyond the view
        shift =
            round (offset - top)

        first =
            max 0 (min geometry.count ((firstInView - max 0 overscan) // size * size))
                |> max (min firstInView (ceiling (toFloat (negate shift) / toFloat height)))

        -- the room before the drawn rows puts the row at `top` at the top of the view
        before =
            max 0 (first * height + shift)

        end =
            max first (min geometry.count (ceilingTo size (firstInView + inView + max 0 overscan)))
                |> min (first + max 0 (scrolledHeight geometry - before) // height)
                |> max (min geometry.count (firstInView + inView))
    in
    { first = first
    , end = end
    , before = before
    , after = max 0 (scrolledHeight geometry - before - (end - first) * height)
    }


ceilingTo : Int -> Int -> Int
ceilingTo size n =
    (n + size - 1) // size * size


{-| Is row `row` (counting from 0) among the rows of the window, so in the page? An
`aria-activedescendant` may only name a row that is drawn: ask this, with the window
the rows were drawn from, instead of working the range out again with another
overscan.
-}
isDrawn : Window -> Int -> Bool
isDrawn drawn row =
    row >= drawn.first && row < drawn.end


{-| The tallest room the rows are drawn in, in pixels: well below what browsers
can draw (Firefox stops near 17.9 million).
-}
maxHeight : Int
maxHeight =
    10000000


{-| The height in pixels of the room the rows scroll in: the height of the rows,
at most `maxHeight`.
-}
scrolledHeight : Geometry -> Int
scrolledHeight geometry =
    min maxHeight (geometry.count * max 1 geometry.rowHeight)


{-| How many pixels among the rows one pixel of scrolling moves: 1 unless the
rows are taller than `maxHeight`.
-}
ratio : Geometry -> Float
ratio geometry =
    let
        rows =
            toFloat (geometry.count * max 1 geometry.rowHeight)

        drawn =
            toFloat (scrolledHeight geometry)

        viewport =
            toFloat (max 0 geometry.viewport)
    in
    if rows <= drawn || drawn <= viewport then
        1

    else
        (rows - viewport) / (drawn - viewport)


{-| The offset among the rows (row `n` starts at `n * rowHeight`) for a scroll
offset: the same unless the rows are taller than `maxHeight`.
-}
rowSpace : Geometry -> Float -> Float
rowSpace geometry scroll =
    clampScroll geometry scroll * ratio geometry


{-| Keeps a scroll offset between the top and the furthest the rows can scroll.
-}
clampScroll : Geometry -> Float -> Float
clampScroll geometry scroll =
    let
        furthest =
            max 0 (scrolledHeight geometry - max 0 geometry.viewport)
    in
    clamp 0 (toFloat furthest) scroll


{-| The scroll offset that shows row `row` (counting from 0) in full, moving as
little as possible from the current one.
-}
scrollToRow : Geometry -> Float -> Int -> Float
scrollToRow geometry scroll row =
    let
        height =
            toFloat (max 1 geometry.rowHeight)

        scale =
            ratio geometry

        top =
            rowSpace geometry scroll

        rowTop =
            toFloat (clamp 0 (max 0 (geometry.count - 1)) row) * height

        rowBottom =
            rowTop + height

        viewport =
            toFloat (max 0 geometry.viewport)
    in
    if rowTop < top then
        clampScroll geometry (rowTop / scale)

    else if rowBottom > top + viewport then
        clampScroll geometry ((rowBottom - viewport) / scale)

    else
        clampScroll geometry scroll


{-| How many whole rows fit in the viewport, at least 1: what PageUp and
PageDown move by.
-}
rowsPerScreen : Geometry -> Int
rowsPerScreen geometry =
    max 1 (max 0 geometry.viewport // max 1 geometry.rowHeight)
