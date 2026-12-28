module Klar.ServerList.Types exposing (..)

{-| The internal records and types of a `Klar.ServerList`. Not exposed.
-}

import Dict exposing (Dict)
import Klar.FilterBar as FilterBar
import Klar.Remote exposing (Remote)
import Klar.Rule exposing (Rule)
import Klar.SavedViews as SavedViews
import Klar.Table as Table


type alias Inner id row =
    { id : String
    , table : Table.State id
    , filterBar : FilterBar.State
    , views : SavedViews.State
    , rows : Remote (List row)

    -- `Nothing` until the server said the total, or a short page or block showed
    -- where the rows end; never a made-up count
    , total : Maybe Int

    -- the query (with no page) and rule that `total` was learned for: a full page
    -- of the same query that ends at or before it keeps it (see `pageAnswered`)
    , totalOf : Maybe TotalKey

    -- the application's own filters (`setParams`): only names of `paramNames`, no empty
    -- value, sorted and without repeats, so two lists that say the same compare equal
    , params : List ( String, String )

    -- the parameter names the page declared (`setParamNames`); every other is not the list's
    , paramNames : List String

    -- the declared names that a saved view keeps and sets (`setViewParamNames`)
    , viewParamNames : List String

    -- the sort the list starts with and an address without `sort` means (`setDefaultSort`);
    -- `toQueryString` leaves it out, and writes an empty `sort=` for no sort when it is set
    , defaultSort : List ( Table.ColumnId, Table.Direction )
    , ticket : Int
    , viewsArrived : Bool
    , pending : Pending
    , fresh : Bool

    -- what the last step of `fromQueryString` asked for, while no other step has asked
    -- since: the same address again (the application wrote it after that step) asks for
    -- nothing, also before the first answer (see `whileWaitingAt`)
    , addressAsked : Maybe Asked

    -- A list that scrolls (`initScrolling`) keeps its rows in `scroll`, the table's
    -- blocks. There `ticket` is the highest block ticket made for an older query (the
    -- blocks' tickets keep counting across a reset, so an answer with a higher ticket
    -- is for the query on the screen) and `issued` the highest made so far; `rows` is
    -- the latest answer for the query on the screen, which gives the filter bar its state.
    , scroll : Maybe (Table.Blocks row)
    , issued : Int

    -- Rows added at the top on the server and not shown yet (`rowsAdded`). Both kinds of
    -- list skip them in their requests (the server's offset is the page's or block's
    -- plus `added`, kept in the ticket), so the rows the user reads and pages or scrolls
    -- to next stay the same. An answer to a request that skipped another number is
    -- asked again.
    , added : Int

    -- what the live region says: the rows that wait, as of the last announcement
    -- (0: nothing). Set by `Announce`, at most once per `announceDelay`.
    , said : Int

    -- an `Announce` timer is on its way: arrivals until then are said together
    , announcing : Bool

    -- counts `rowsAdded`: a `CheckedTop` of an older arrival is dropped
    , arrivals : Int

    -- rows came at the top while the rows at the top were being asked (or the first
    -- answer was on its way): ask once more when that answer is taken, instead of once
    -- per arrival, whose answers a fast tail would make stale before they land
    , topAgain : Bool

    -- the server's sums of all the matching rows (`setTotals`), kept until new ones come
    , totals : Dict String String
    }


{-| What a request asks the server, without the rows wanted (the rule is compared
without its node ids, in `addressAlreadyAsked`).
-}
type alias Asked =
    { query : Table.Query
    , rule : Rule
    , params : List ( String, String )
    }


{-| A view that was named (by `applyView` or an address) before the views came: when
they come it goes ahead of the default view. `Apply` loads the view's rule and query;
`Mark` only makes it active, because the address gave the filters (`Mark Nothing`: the
address said what the list shows, so the default view is not applied either).
-}
type Pending
    = NoPending
    | Apply String
    | Mark (Maybe String)


type alias TotalKey =
    { query : Table.Query, rule : Rule, params : List ( String, String ) }
