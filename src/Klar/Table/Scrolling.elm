module Klar.Table.Scrolling exposing
    ( BlockRequest
    , blockRequests
    , gotBlock
    , queryKey
    , restWindow
    , scrollToTop
    )

{-| The application's side of a server table that scrolls over blocks, exposed by
`Klar.Table` (`serverScroll`, `blockRequests`, `gotBlock`). The application keeps the
`Blocks` beside the table's `State`, asks `blockRequests` after every table message
and every answer, sends each request to its server and hands the answer to
`gotBlock`.

The table asks for the rows where scrolling came to rest (`Model.settled`, set
120 ms after the last scroll event), not for every offset the thumb passes. The
height of the scrolling area comes from the last scroll event; before one, the
default height of a table that scrolls.

-}

import Browser.Dom as Dom
import Json.Encode as Encode
import Klar.Internal.Window as Window
import Klar.Remote as Remote
import Klar.Table.Blocks as Blocks exposing (Blocks)
import Klar.Table.DomIds exposing (scrollDomId)
import Klar.Table.Query exposing (encodeQuery)
import Klar.Table.State as State
import Klar.Table.Types exposing (Model, Query, State(..))
import Klar.Table.Window exposing (defaultVirtualHeight, headPx, rowPx, virtualWindow)
import Task


{-| A block to ask the server for: the query of the table (its search, sort and
filters, with the block as a page: `page` is `offset // limit + 1` and `pageSize` is
`limit`), the first row of the block from 0, how many rows, and the ticket the
answer is taken with.
-}
type alias BlockRequest =
    { query : Query
    , offset : Int
    , limit : Int
    , ticket : Int
    }


{-| The query of the table with the paging left out, as text: blocks loaded for
another key are dropped.
-}
queryKey : Query -> String
queryKey q =
    Encode.encode 0 (encodeQuery { q | page = 1, pageSize = 0 })


{-| The rows drawn when scrolling is at rest at this offset: from `first` up to,
not including, `end`, for this many rows.
-}
restWindow : Model -> Float -> Int -> { first : Int, end : Int }
restWindow model settled count =
    let
        rowHeight =
            rowPx model.density

        area =
            if model.viewport > 0 then
                model.viewport

            else
                defaultVirtualHeight - headPx model.density

        shown =
            Window.window virtualWindow
                { rowHeight = rowHeight, viewport = max rowHeight area, count = count }
                settled
    in
    { first = shown.first, end = shown.end }


{-| The blocks to ask for now: those that hold rows drawn at rest and are not
asked, loaded or failed yet (at most three in flight). A changed search, sort or
filter drops every block first. After `Blocks.resetToTop` they are the first rows
until scrolling rests somewhere else. Call it after every `update` of the table,
after every `gotBlock` and at the start (block 0).
-}
blockRequests : State id -> Blocks row -> ( Blocks row, List BlockRequest )
blockRequests ((State model) as state) blocks =
    let
        q =
            State.query state

        key =
            queryKey q

        ( settled, resting ) =
            Blocks.restOffset model.settled blocks

        window =
            restWindow model settled (Blocks.estimateCount resting)

        ( next, made ) =
            Blocks.requests { queryKey = key, first = window.first, end = window.end } resting

        -- a block is a page of the block size, for a backend that pages
        asked r =
            { q | page = r.offset // max 1 r.limit + 1, pageSize = r.limit }
    in
    ( next
    , List.map (\r -> { query = asked r, offset = r.offset, limit = r.limit, ticket = r.ticket }) made
    )


{-| The server's answer to a request: the rows of the block and the total when the
server counts it. An answer to a request that is no longer wanted (the query
changed, the block was dropped, or it was answered already) changes nothing.
-}
gotBlock : BlockRequest -> Result Remote.Problem { rows : List row, total : Maybe Int } -> Blocks row -> Blocks row
gotBlock request result blocks =
    Blocks.received { offset = request.offset, limit = request.limit, ticket = request.ticket } result blocks


{-| Moves the scroll area of the table with this id to the top, keeping its
horizontal position, then sends `done` (also when the table is not on the page).
With `Blocks.resetToTop`: the scroll event at the top gives the table its new
offset, and the blocks are asked from the first rows meanwhile.
-}
scrollToTop : String -> msg -> Cmd msg
scrollToTop tableId done =
    Dom.getViewportOf (scrollDomId tableId)
        |> Task.andThen (\viewport -> Dom.setViewportOf (scrollDomId tableId) viewport.viewport.x 0)
        |> Task.attempt (\_ -> done)
