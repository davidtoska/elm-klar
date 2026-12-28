module Klar.PermissionMatrix.Helpers exposing (..)

{-| The pure helpers and limits of `Klar.PermissionMatrix` that do not mention its opaque
types (`Access`, `Cell`, `Msg`): the geometry of the rows and columns that are drawn, the
limits of a render, the lines of refused changes and the filter of repeated keys. It is not
exposed: `Klar.PermissionMatrix` imports it.
-}

import Klar.Internal.Window as Window
import Klar.PermissionMatrix.Columns as Columns
import Klar.PermissionMatrix.Types exposing (..)
import Set


{-| How long an announcement stays in the live region: long enough to be read, short
enough that a later refresh of the data is not announced as what the person did.
-}
announcementMs : Float
announcementMs =
    5000


{-| The rows of a `virtual` matrix as `Klar.Internal.Window` sees them, in a box `height`
pixels high: the header row is sticky at its top, so the rows are seen below it.
-}
followGeometry : Follow -> Int -> Window.Geometry
followGeometry follow height =
    { rowHeight = follow.rowHeight, viewport = max follow.rowHeight (height - follow.rowHeight), count = follow.count }


{-| A matrix with more roles than this draws only the role columns in view and a few on
each side (the window of columns); the other columns keep an empty cell in their place.
-}
windowColumnsAbove : Int
windowColumnsAbove =
    48


{-| The role columns as `Klar.Internal.Window` sees them: a column is a "row" as wide as a
role's column, seen in the box less the sticky column of the labels. Before the first scroll
event has measured the box, a wide screen and the narrowest columns of the stylesheet
(compact) are assumed, so that more columns are drawn rather than fewer.
-}
acrossGeometry : Across -> Int -> Window.Geometry
acrossGeometry across count =
    let
        column =
            if across.column > 0 then
                across.column

            else
                108

        label =
            if across.width > 0 then
                across.label

            else
                0

        width =
            if across.width > 0 then
                across.width

            else
                2560
    in
    { rowHeight = column, viewport = max column (width - label), count = count }


{-| The role columns drawn for this sideways scroll: from `first` up to, not including,
`end` (role places, from 0). They change once per chunk of columns scrolled (see
`Klar.PermissionMatrix.Columns`), so most scroll events send no message.
-}
columnWindow : Across -> Int -> Columns.Span
columnWindow across count =
    Columns.span (acrossGeometry across count) across.left


{-| The DOM id of the box the grid scrolls in.
-}
scrollDomId : String -> String
scrollDomId id =
    id ++ "-scroll"


{-| How many lines of refused changes are written under the grid; the others are counted in a
line of their own and kept, hidden, as what their cells are described by.
-}
refusalLines : Int
refusalLines =
    20


{-| Is the role at this place drawn?
-}
columnDrawn : { first : Int, end : Int, pinned : Int } -> Int -> Bool
columnDrawn span index =
    (index >= span.first && index < span.end) || index == span.pinned


maxRows : Int
maxRows =
    500


pageRows : Int
pageRows =
    10


{-| The first role or permission with each key, in the order given.
-}
firstOfEachKey : (a -> String) -> List a -> ( List a, Int )
firstOfEachKey keyOf items =
    let
        ( _, kept ) =
            List.foldl
                (\item ( seen, found ) ->
                    let
                        key =
                            keyOf item
                    in
                    if Set.member key seen then
                        ( seen, found )

                    else
                        ( Set.insert key seen, item :: found )
                )
                ( Set.empty, [] )
                items
    in
    ( List.reverse kept, List.length items - List.length kept )
