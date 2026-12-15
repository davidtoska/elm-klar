module Klar.ServerList exposing
    ( State, Msg, Step, init, update, got
    , initScrolling
    , viewTable, viewFilterBar, viewSavedViews
    , Request, Answer, Ticket
    , refresh, clearFilters, setRule, setViews, applyView, startSaveView
    , toQueryString, fromQueryString
    , setParamNames, setParams, params
    , rowsAdded, showNewRows, newRowCount, viewNewRows, Attribute, settings
    , setTotals, totals
    , rows, total, rule, query, savedViews, activeView
    , table, mapTable, mapRows, focus
    , Target(..), target
    )

{-| A list whose rows live on a server: a table, a filter bar and saved views that
edit one query, and the glue that every such list needs, in one place.

Use when: a screen is a table of rows that the server searches, filters, sorts and pages (or scrolls through), with a filter bar and saved views.
Do not use when: you have all the rows (use `Klar.Table` in client mode) or only one of the parts (use `Klar.Table` with `server` or `serverScroll`).
Quick path: `init`, `update`, `got`, `viewTable`, `viewFilterBar`, `viewSavedViews`; for millions of rows that scroll, `initScrolling` in place of init (with the same answer)

The state owns the three components and what ties them together: the current
query, a ticket for every request, the page of rows and its total. It does what the
application would otherwise write by hand: compare the query and the rule before
and after every message, go back to page 1 when the rule changed, drop an "all
matching" selection that would now mean other rows, load a saved view into the
filter bar and the table, ask again, ask for the last page when rows were removed
and the page is past the end, and ignore an answer to a question that is no longer
asked. The text that the user types is already waited for by the table (its search
and its filter fields) and the filter bar changes only on "Add", so there is no
second timer here.

The application keeps the part that is its own: the request to the server, the
columns, the fields and where the saved views are stored. The library never knows how
the request is sent. A full wiring (a Select or Checkbox outside the table feeding the list
through `setRule` and `Rule.setConditionOn`, the address, sign-in
and 401, saved views, and when plain `Table.server` is enough) is
[recipe 11](https://github.com/davidtoska/elm-klar/blob/main/website/RECIPES.md).

    module Main exposing (main)

    import Browser
    import Html exposing (Html)
    import Klar.FilterBar as FilterBar
    import Klar.Ids as Ids
    import Klar.Rule as Rule
    import Klar.SavedViews as SavedViews
    import Klar.ServerList as ServerList
    import Klar.Table as Table
    import Process
    import Task

    type alias Order =
        { id : String, customer : String, status : String }

    type alias Model =
        { orders : ServerList.State String Order }

    type Msg
        = OrdersMsg (ServerList.Msg Order)

    fields : List (Rule.Field Order)
    fields =
        [ Rule.textField "customer" "Customer" .customer
        , Rule.textField "status" "Status" .status
        ]

    columns : List (Table.Column Order Msg)
    columns =
        [ Table.text (Table.columnId "id") "Order" .id []
        , Table.text (Table.columnId "customer") "Customer" .customer []
        , Table.text (Table.columnId "status") "Status" .status []
        ]

    main : Program () Model Msg
    main =
        Browser.element
            { init = \_ -> follow (ServerList.init "orders" [ SavedViews.savedView "Open" (Rule.is "status" "open") ])
            , update = \(OrdersMsg m) model -> follow (ServerList.update m model.orders)
            , view = view
            , subscriptions = \_ -> Sub.none
            }

    -- the one place that turns what the list asks for into commands
    follow : ServerList.Step String Order -> ( Model, Cmd Msg )
    follow step =
        ( { orders = step.state }
        , Cmd.batch
            (Cmd.map OrdersMsg step.cmd
                :: List.map fetchOrders step.requests
             -- and step.save, when it is `Just views`: store them in your backend
            )
        )

    -- the application's backend: here a pause and an answer, there an HTTP request
    fetchOrders : ServerList.Request -> Cmd Msg
    fetchOrders request =
        Process.sleep 300
            |> Task.perform
                (\_ ->
                    OrdersMsg
                        (ServerList.got request
                            (Ok { rows = [ { id = "SO-1", customer = "Fjord Foods", status = "open" } ], total = Just 1 })
                        )
                )

    view : Model -> Html Msg
    view model =
        Html.div []
            [ ServerList.viewSavedViews OrdersMsg [] model.orders
            , ServerList.viewFilterBar OrdersMsg [ FilterBar.fields fields ] model.orders
            , ServerList.viewTable OrdersMsg
                [ Table.columns columns
                , Table.rowId Ids.string .id
                , Table.searchable
                ]
                model.orders
            ]

The request has the table's `Query` (search, sort, page, page size) and the filter bar's
`Rule`, and the page as `offset` and `limit`: send them, and answer with `got request result`. With `elm/http` that is
`Http.expectJson (\result -> OrdersMsg (ServerList.got request (Result.mapError toProblem result))) (answerDecoder orderDecoder)`
(an `Answer Order`: `{ rows, total }`, the total `Nothing` from a server that does not count);
the list notes the time of the answer itself. `Answer` is a record alias, so it is its own
decoder's constructor:

    answerDecoder : Decode.Decoder row -> Decode.Decoder (ServerList.Answer row)
    answerDecoder rowDecoder =
        Decode.map2 ServerList.Answer
            (Decode.field "rows" (Decode.list rowDecoder))
            (Decode.maybe (Decode.field "total" Decode.int))

`Decode.maybe` reads a missing `total` as `Nothing`, and a malformed one too; a server
that always counts is better read with `Decode.map Just (Decode.field "total" Decode.int)`,
so that a wrong total fails as a problem. Without a total, the list counts no more than
it has seen: see `got`. A failed answer keeps the rows that are on
the screen as old data, with a retry; with no rows yet the table shows the failure.

**One filter language.** In a server list the filters are the filter bar's: your backend
reads `request.rule` for them and `request.query` for the search, the sort and the page.
Give the columns no filter of their own (`Table.filterText`, `Table.filterSelect` ...):
`request.query.filters` would carry them in a second language, and a backend that
forgets them shows filter chips that filter nothing. A backend that takes one parameter
per field instead of the rule reads it with `Rule.valuesOf`, given the filter bar's
fields (a choice field, made with `Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]`):

    -- ?status=open,pending
    statusParameter : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
    statusParameter fields request =
        case Rule.valuesOf fields "status" request.rule of
            Just values ->
                [ ( "status", String.join "," values ) ]

            Nothing ->
                []

`update` returns a `Step`: the new state, a command to map into your own message, the
requests to send (when the query changed), and the list of saved views to store (when
the user saved, renamed, deleted or changed the default). Nothing here is a function in a
`Msg` or in the state.

**After an edit.** When the user changed one row (in a drawer, say) and the server
accepted it, `mapRows` puts the change on the screen at once; `refresh` asks the server
again, for a change that can move the row to another page or out of the list.

**Selecting across pages.** A table in server mode only knows the rows on its page.
`Table.exportCsv` offers the selected rows while every one of them is on the page. A
selection that reaches over several pages, or "Select all N matching", is a `target`:
the ids picked, or the query, the rule and the exceptions, for the application to
fulfil in its backend (a bulk action, a CSV file of all the matching rows).

@docs State, Msg, Step, init, update, got


# A list that scrolls

For more rows than pages make sense for (an event log of a million rows), make the list
with `initScrolling` instead of `init`. The table then scrolls without pages
(`Table.serverScroll`) and asks for blocks of 100 rows as the user scrolls to them: a
step can carry several requests, each with an `offset` and a `limit`, and each is
answered with `got`, as a page is. The query of a block request says the block as a page too (`page` is
`offset // limit + 1`, `pageSize` is `limit`), for a backend that pages. Everything else
is the same: the filter bar, the saved views, the address, `target`. A new search, sort
or rule starts over from the first rows; an answer to a block of an older query, or one
asked before `refresh`, is dropped. `refresh` keeps the rows on the screen, dimmed,
while the blocks in view are asked again; a refresh that fails keeps them as old data
with Try again.

    init =
        follow (ServerList.initScrolling "events" [])

    fetchEvents : ServerList.Request -> Cmd Msg
    fetchEvents request =
        -- GET /api/events?offset=..&limit=..&q=..&sort=.. answering { rows, total }
        Http.get
            { url = eventsUrl request
            , expect =
                Http.expectJson
                    (\result -> EventsMsg (ServerList.got request (Result.mapError toProblem result)))
                    answerDecoder

            -- a ServerList.Answer Event: { rows : List Event, total : Maybe Int }
            }

A server that cannot count sends `total = Nothing`; the list learns the end from the
first block that comes back shorter than its `limit`. Until then the filter bar shows
no count (the table says "at least" in its range).

**Starting over when something outside the list changes** (a time range, a host, a
tab): keep it as a parameter of the page (its name declared once with `setParamNames`)
and set it with `setParams` (or put it in the
rule with `setRule`). A new value starts over at the top: the blocks of the old value
are forgotten, the scroll area goes back to the first row, the first blocks are asked
with the new value and the answers to the old one are dropped. There is nothing else
to call. The same parameters ask for nothing, so a range that moves with the clock
("the last 15 minutes", whose parameters stay the same) is asked again with `refresh`.

    -- the time range Select of the page
    RangeChanged range ->
        follow model (ServerList.setParams [ ( "range", rangeKey range ) ] model.events)

New rows that arrive at the top while the list is open (a live tail of a log) are
`rowsAdded`: see "Rows added at the top".

@docs initScrolling


# View

Put the three parts where you want them: the saved views and the filter bar above the
table. Each takes the attributes of its component (`Table.columns`, `FilterBar.fields`,
a `locale`...) and adds the ones that this module owns: the rows, the total, the retry,
the match count, the saved views' current rule and query.

@docs viewTable, viewFilterBar, viewSavedViews


# The request

@docs Request, Answer, Ticket


# Other changes

Each returns a `Step` like `update`. Until the list has run a message with `update`
(normally its first answer), `setRule`, `setParams`, `applyView` and `fromQueryString`
always ask (again), and `mapTable` asks when it changes the query: so the application
can make the list with `init`, change it at once (a stored view, the address, a page
size) and follow only the last step. One exception keeps the address from looping:
`fromQueryString` given the address that its own last step asked for (the one the
application wrote after it) asks for nothing; see "The list in the address".

@docs refresh, clearFilters, setRule, setViews, applyView, startSaveView


# The list in the address

A link to the list as the user sees it (`#/orders?view=Open&search=fjord&page=3`), and
Back and Forward that bring the list back: write the address after every step that asks,
and read it when the address changes.

    -- in `follow`, when the step has a request
    Nav.replaceUrl key ("#/orders?" ++ ServerList.toQueryString step.state)

    -- every address that comes (a link, Back, your own replaceUrl): the part after the `?`
    UrlChanged url ->
        follow model (ServerList.fromQueryString (queryOf url) model.orders)

There is no guard to write: give `fromQueryString` every address that comes, the ones
you wrote too (`Browser.application` and `AppShell` report your own `replaceUrl`), and
write the address only after a step that asks. What an address asks for:

  - once the list has run a message with `update` (normally its first answer): nothing
    when it says what the list shows;
  - before that: nothing when it says what the last step of `fromQueryString` asked
    for, which is the address you wrote after following that step. After a step of any
    other function (`init`, `setRule`, `applyView`, `mapTable` ...) the address you
    wrote asks once more, since that step may be one you did not follow; the address
    written after it asks for nothing.

The comparison is of what the address means, not of its text: the order of the
parameters, their percent-encoding, a missing parameter against its default (`page=1`,
the page size the list has), and the node ids of the rule do not count. Before the saved
views came, a view named to wait for them is written into the address too (`view=Open`),
and an address that says what the list shows leaves that view, or the default view, to
be applied when they come; an address that changes the list (a search, a sort, a rule)
keeps its own filters then, with the view it names marked active.

A state whose requests you dropped (a list that may not ask yet, see `init`) is
followed with `refresh` when it may ask: an address that says the same as that state
may ask for nothing once.

@docs toQueryString, fromQueryString


# The page's own filters

Two kinds of filter outside the table, told apart by the saved views. A filter that a
saved view keeps, or that the user sees and removes as a chip (a status `Select` beside
the chips), is a condition of the rule: `setRule` with `Rule.setConditionOn`. The scope
of the page, which stays the same whatever view is applied (a tab, a period, an
"Overdue only" switch), is a record of your own kept as plain parameters
(`?tab=open&overdue=true`): declare their names once with `setParamNames` and set them
with `setParams`. The list carries them through the request, the address and Back, goes
back to page 1 when they change and drops answers to the old ones, so the page writes no
address parser, ticket or refresh of its own. Every other parameter of the address is
ignored.

    -- the one place that turns your record into the list's parameters
    FiltersChanged filters ->
        follow model (ServerList.setParams (toParams filters) model.invoices)

    -- in view: the controls show what the list has
    filtersOf (ServerList.params model.invoices)

@docs setParamNames, setParams, params


# Rows added at the top

A live tail: the server tells the page that new rows came at the top of the list (a
log line, an event), by a poll or a socket of the application. Give the list their
number with `rowsAdded`: the new rows that match the current query and come first in
its sort (see `rowsAdded` for the contract). The list never moves the rows under the
user:

  - at the top of a list that scrolls (the scroll area at its first row), or on page 1
    of a list with pages, it asks again for the rows on the screen, which stay there
    until the answer comes, and the new rows appear at the top. A fast tail asks once
    per answer, not once per arrival: rows that come while the answer is on its way are
    asked for once more after it;
  - scrolled down, or on a later page, it only counts them. `viewNewRows` then shows
    "Show 3 new rows", which goes to the top (to page 1) and asks again, and moves focus
    to the table; `showNewRows` does the same from a shortcut. Meanwhile both kinds of
    list skip the added rows in their requests (`offset` is moved by their number), so
    the next page, or the blocks the user scrolls to next, are the rows that followed
    the ones they were reading, not the same rows again. An answer to a request made
    before more rows came is asked again with the new number.

`viewNewRows` is also the live region that announces waiting rows politely ("3 new
rows", in English and Norwegian), at most once every three seconds with the count so
far; rows shown in place at the top are not announced (they are where the user looks).
Put it on the page even where the button is not wanted: above the table, or in the
table's `toolbarActions`.

    -- your socket or poll: { added : Int }
    LogsAdded added ->
        follow model (ServerList.rowsAdded added model.logs)

    -- in view
    ServerList.viewNewRows LogsMsg [ ServerList.settings model.settings ] model.logs

The cap is the list's own memory: the table keeps a bounded number of blocks (and a
list with pages one page), and added rows are never kept beside them, so a tail that
runs for hours holds no more rows than a list that was just opened. The count grows
without a cap until the user shows the rows. A new query (a search, a sort, a rule,
`setParams`) starts over from the top and forgets the count. The `query` of a request
says its page or block without the skipped rows: a backend that tails reads `offset`.
A total in the answer counts the added rows too; the list takes them off, so the count
and the last page stay those of the rows the user pages through.

@docs rowsAdded, showNewRows, newRowCount, viewNewRows, Attribute, settings


# Totals of all matching rows

A server that sums the whole filtered set (not only the page) sends the sums beside
the rows: give them to the list with `setTotals request`, in the branch that gives
the answer to `got`, and read them with `totals`. They are text, keyed by a name of
your choosing (a column name is a good one), so the server or your decoder formats
them. `Answer` stays `{ rows, total }`: decode the answer and the totals side by side,
and call `setTotals` with every answer that came, an empty `Dict` when the server sent
none, so totals of an earlier filter never stay under new rows:

    -- the body of GET /api/invoices: { rows, total, totals? }
    invoicesDecoder : Decode.Decoder { answer : ServerList.Answer Invoice, totals : Dict String String }
    invoicesDecoder =
        Decode.map2 (\answer sums -> { answer = answer, totals = sums })
            (Decode.map2 ServerList.Answer
                (Decode.field "rows" (Decode.list invoiceDecoder))
                (Decode.maybe (Decode.field "total" Decode.int))
            )
            (Decode.oneOf [ Decode.field "totals" (Decode.dict Decode.string), Decode.succeed Dict.empty ])

    GotInvoices request (Ok body) ->
        follow model
            (ServerList.update (ServerList.got request (Ok body.answer))
                (ServerList.setTotals request body.totals model.invoices)
            )

    -- in the columns, built in view: the footer ignores the rows of the page
    Table.money (Table.columnId "amount") "Amount" .amount
        [ Table.footer (\_ -> Dict.get "amount" (ServerList.totals model.invoices) |> Maybe.withDefault "") ]

The totals stay until an answer to a later query brings its own, as the rows on the
screen do, so a footer does not blink empty while the list asks. Elsewhere on the page
(a summary line above the table), draw them with the state of `rows` (refreshing, old).
While rows added at the top wait (`rowsAdded`), the server's totals include them,
though the rows on the screen do not.

@docs setTotals, totals


# Reading the state

@docs rows, total, rule, query, savedViews, activeView


# The table and the rows

@docs table, mapTable, mapRows, focus


# Selected rows

@docs Target, target

-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Button as Button
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder.Support as Support
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Table.Blocks as Blocks
import Klar.Table.DomIds exposing (scrollDomId)
import Klar.Table.Scrolling as Scrolling
import Process
import Task
import Time
import Url



-- STATE


{-| The table, the filter bar and the saved views, the current page of rows with its
total, and the ticket of the latest request. The type parameters are the type of a row's
id (see `Table.rowId`) and of a row. Make it with `init`.
-}
type State id row
    = State (Inner id row)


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


askedOf : Inner id row -> Asked
askedOf inner =
    { query = Table.query inner.table, rule = FilterBar.rule inner.filterBar, params = inner.params }


{-| Whether the list still shows what the last step of `fromQueryString` asked for.
-}
addressAlreadyAsked : Inner id row -> Bool
addressAlreadyAsked inner =
    case inner.addressAsked of
        Just asked ->
            let
                now =
                    askedOf inner
            in
            (asked.query == now.query)
                && sameRule asked.rule now.rule
                && (asked.params == now.params)

        Nothing ->
            False


{-| Two rules that filter the same way as an address says them: without node ids, and
every empty rule as one (`toQueryString` writes none of them).
-}
sameRule : Rule -> Rule -> Bool
sameRule a b =
    (Rule.isEmpty a && Rule.isEmpty b) || Support.same a b


{-| The rows in a block of a list that scrolls.
-}
blockSize : Int
blockSize =
    100


{-| A view that was named (by `applyView` or an address) before the views came: when
they come it goes ahead of the default view. `Apply` loads the view's rule and query;
`Mark` only makes it active, because the address gave the filters (`Mark Nothing`: the
address said what the list shows, so the default view is not applied either).
-}
type Pending
    = NoPending
    | Apply String
    | Mark (Maybe String)


pendingName : Pending -> Maybe String
pendingName pending =
    case pending of
        NoPending ->
            Nothing

        Apply name ->
            Just name

        Mark name ->
            name


{-| The messages of the three parts and of the answer. Wrap it in a constructor of your
own message type and give it to `update`; make the answer with `got`.
-}
type Msg row
    = TableMsg Table.Msg
    | FilterBarMsg FilterBar.Msg
    | ViewsMsg SavedViews.Msg
    | Answered Request (Result Remote.Problem (Answer row))
    | Stamped Ticket Time.Posix
    | Refresh
    | RetryBlocks
    | ClearFilters
    | ScrolledToTop
    | CheckedTop Int Bool
    | ShowNewRows
    | Announce


{-| What happened: the new `state`, a command (to map into your message with `Cmd.map`),
the `requests` to send now (empty when nothing changed that the server must answer; at
most one in a list with pages, a block each in a list that scrolls), and the saved
`views` to store (`Nothing` while the list is as it was).

An application has one place that turns a `Step` into a command. Send the requests even
when the step came from `init`: they are the first page. A backend that keeps the list as
one setting stores `save` as it is; one that keeps each view by its key sends
`SavedViews.changes (ServerList.savedViews model.orders) views` (the views before, and
the ones to save).

-}
type alias Step id row =
    { state : State id row
    , cmd : Cmd (Msg row)
    , requests : List Request
    , save : Maybe (List SavedView)
    }


{-| What the server is asked: the table's query (the search, the sort, the page and the
page size, and the column filters if the columns have any), the filter bar's rule, and
the rows wanted: `offset` (the first, counting from 0) and `limit` (how many). With
pages, `offset` and `limit` say the page of the query (`(page - 1) * pageSize` and
`pageSize`); in a list that scrolls they say a block, and the query's `page` and
`pageSize` say the same block as a page (`offset // limit + 1` and `limit`), so a
backend that pages serves it too. While rows added at the top wait (`rowsAdded`),
`offset` is moved past them and the query's `page` is not: a backend that tails reads
`offset`. `params` are the page's own filters, as `setParams`
gave them (sorted by name, no empty value). Answer with `got request`; the ticket inside it lets the list drop an answer that
is no longer wanted.
-}
type alias Request =
    { query : Table.Query
    , rule : Rule
    , params : List ( String, String )
    , offset : Int
    , limit : Int
    , ticket : Ticket
    }


{-| What the server answers to a `Request`, in a list with pages and in one that
scrolls: the rows asked for (from `offset`, at most `limit`, in the order of the
query), and how many rows match in all: `Just n` from a server that counts, `Nothing`
from one that does not. Give it to `got`.
-}
type alias Answer row =
    { rows : List row
    , total : Maybe Int
    }


{-| Tells a request from the ones before it. You never make one: it is in the
`Request` and goes back with `got`.
-}
type Ticket
    = -- the ticket, and the rows added at the top that the request skipped
      PageTicket Int Int
    | BlockTicket Int Int


{-| A list with nothing loaded yet, called `id` (the ids of the three parts are made
from it: `"orders"`, `"orders-filters"`, `"orders-views"`), and the first request. The
saved views are the ones you have stored; the one marked as default is applied (its
rule goes into the filter bar and its query into the table).

To start somewhere else (the view the user had, the address of a link), give the state
of this step to `applyView`, `fromQueryString` or `setRule` and follow that step instead:
it carries the first request. A view named before the views came from the backend waits
for them: `setViews` applies it then, ahead of the default view.

**A list that may not ask yet** (made before sign-in, or for a page that is not open):
keep only the state of `init` (or of a later step, such as `fromQueryString` with the
first address) and drop its requests; it stays loading and asks for nothing. Follow
`refresh` when the list may ask: that is its first request. (`applyView` and `setRule`
given this state ask too, and `fromQueryString` does unless the address is the one it
was given last; `refresh` always does.) There is no flag to keep: follow `refresh` each
time the page opens. The first time it asks for
page 1; after that it asks again for the page on the screen, whose rows stay there
while it asks.
To forget the old rows (signing out), put `(ServerList.init "orders" []).state` back.

    -- in your init, and when the user signs out
    { orders = (ServerList.init "orders" []).state }

    -- when the user is signed in and opens the page
    follow model (ServerList.refresh model.orders)

-}
init : String -> List SavedView -> Step id row
init id views =
    start id views Nothing


{-| A list that scrolls instead of paging, called `id`, as `init` makes one: the table
scrolls over all the rows that match (`Table.serverScroll`) and asks for them in blocks
of 100 as the user scrolls. The step carries the requests of the first rows: answer
each with `got`. Use it for more rows than anyone pages through (a log, events,
millions of rows).
-}
initScrolling : String -> List SavedView -> Step id row
initScrolling id views =
    start id views (Just (Table.emptyBlocks { blockSize = blockSize }))


start : String -> List SavedView -> Maybe (Table.Blocks row) -> Step id row
start id views scroll =
    let
        step =
            setViews views
                (State
                    { id = id
                    , table = Table.init id
                    , filterBar = FilterBar.init (id ++ "-filters")
                    , views = SavedViews.init (id ++ "-views")
                    , rows =
                        -- the blocks ask for the first rows themselves (`moreBlocks`)
                        case scroll of
                            Just _ ->
                                Loading

                            Nothing ->
                                NotAsked
                    , total = Nothing
                    , totalOf = Nothing
                    , params = []
                    , paramNames = []
                    , ticket = 0
                    , viewsArrived = False
                    , pending = NoPending
                    , fresh = False
                    , addressAsked = Nothing
                    , scroll = scroll
                    , issued = 0
                    , added = 0
                    , said = 0
                    , announcing = False
                    , arrivals = 0
                    , topAgain = False
                    , totals = Dict.empty
                    }
                )
    in
    -- until `update` runs, the first request may not have been sent
    { step | state = mapInner (\inner -> { inner | fresh = True }) step.state }


mapInner : (Inner id row -> Inner id row) -> State id row -> State id row
mapInner change (State inner) =
    State (change inner)



-- UPDATE


{-| Applies a message of the table, the filter bar, the saved views or the answer.
A change of the query or the rule asks again (with page 1 when the rule changed); an
answer to an old request is dropped.
-}
update : Msg row -> State id row -> Step id row
update msg (State inner) =
    case msg of
        ScrolledToTop ->
            -- the end of a command of the list itself, not a message that it runs
            idle inner

        _ ->
            updateRunning msg inner


updateRunning : Msg row -> Inner id row -> Step id row
updateRunning msg inner =
    let
        -- a message means the list runs: the first request went out
        step =
            updateInner msg { inner | fresh = False }

        changed =
            case step.state of
                State after ->
                    (FilterBar.rule after.filterBar /= FilterBar.rule inner.filterBar)
                        || (Table.query after.table /= Table.query inner.table)

        byUser =
            case msg of
                TableMsg _ ->
                    True

                FilterBarMsg _ ->
                    True

                ViewsMsg _ ->
                    True

                ClearFilters ->
                    True

                _ ->
                    False
    in
    if byUser && changed then
        -- the user changed the list: a view that waits for the views no longer applies
        { step | state = mapInner (\next -> { next | pending = NoPending }) step.state }

    else
        step


updateInner : Msg row -> Inner id row -> Step id row
updateInner msg before =
    case msg of
        TableMsg m ->
            let
                ( next, cmd ) =
                    Table.update m before.table
            in
            settle before { before | table = next } (Cmd.map TableMsg cmd)

        FilterBarMsg m ->
            let
                ( next, cmd ) =
                    FilterBar.update m before.filterBar
            in
            settle before { before | filterBar = next } (Cmd.map FilterBarMsg cmd)

        ViewsMsg m ->
            let
                ( next, cmd ) =
                    SavedViews.update m before.views

                updated =
                    { before | views = next }
            in
            settle before
                (if SavedViews.revision next /= SavedViews.revision before.views then
                    loadActiveView updated

                 else
                    updated
                )
                (Cmd.map ViewsMsg cmd)

        Answered request result ->
            -- one answer for both kinds of list: the ticket says which kind asked
            case ( before.scroll, request.ticket ) of
                ( Nothing, PageTicket number skipped ) ->
                    if number /= before.ticket then
                        idle before

                    else if skipped /= before.added then
                        -- asked before more rows were added: the server's rows moved
                        -- under it, so ask again with the rows that wait skipped
                        ask before Cmd.none

                    else
                        pageAnswered request skipped result before
                            |> askTopAgain

                ( Just blocks, BlockTicket number skipped ) ->
                    blockAnswered request number skipped result blocks before
                        |> askTopAgain

                _ ->
                    -- a ticket of the other kind was never made by this list
                    idle before

        Stamped ticket at ->
            let
                wanted =
                    case ( ticket, before.scroll ) of
                        ( PageTicket number _, Nothing ) ->
                            number == before.ticket

                        ( BlockTicket number _, Just _ ) ->
                            number > before.ticket

                        _ ->
                            False
            in
            case before.rows of
                Loaded data ->
                    if wanted then
                        idle { before | rows = Remote.refreshWith before.rows (Ok data) at }

                    else
                        idle before

                _ ->
                    idle before

        Refresh ->
            refreshInner before

        RetryBlocks ->
            let
                retried =
                    moreBlocks
                        { before
                            | scroll = Maybe.map Table.retryBlocks before.scroll
                            , rows =
                                if Remote.isFailed before.rows || Remote.staleProblem before.rows /= Nothing then
                                    Remote.refresh before.rows

                                else
                                    before.rows
                        }
                        Cmd.none
            in
            if List.isEmpty retried.requests then
                -- no block to ask again (the failure was the list's): ask for the rows in view
                refreshInner before

            else
                retried

        ClearFilters ->
            clearFilters (State before)

        ScrolledToTop ->
            -- handled in `update`; the table's own scroll event at the top gives it
            -- its new offset
            idle before

        CheckedTop arrival atTop ->
            -- the scroll area was at its first row when rows were added: show them where
            -- they are (nothing to announce), keeping the rows on the screen while they
            -- are asked again
            if arrival == before.arrivals && atTop && before.added > 0 then
                showAtTop { before | added = 0, said = 0 }

            else
                idle before

        ShowNewRows ->
            -- the button goes away with the count: focus goes to the table
            showNew before (Cmd.map TableMsg (Table.focus before.table))

        Announce ->
            idle { before | announcing = False, said = before.added }


{-| What an answer to a list with pages says of the count: `known` when the server
counted or the page was short (it is the last one), and `atLeast` for the pages (a
full page without a count has at least one row after it, so the next page can be
reached). Only `known` is shown as a count. The table has the same rule on its page
number (`serverTotal` in `Klar.Table.Processing`): keep the two alike.
-}
counted : Request -> Answer row -> { known : Maybe Int, atLeast : Int }
counted request answer =
    let
        count =
            List.length answer.rows
    in
    case answer.total of
        Just n ->
            { known = Just n, atLeast = n }

        Nothing ->
            if count >= request.limit then
                -- a full page: there may be more, so the count is not known
                { known = Nothing, atLeast = request.offset + count + 1 }

            else
                -- a short page is the last one: the count is known
                { known = Just (request.offset + count), atLeast = request.offset + count }


type alias TotalKey =
    { query : Table.Query, rule : Rule, params : List ( String, String ) }


{-| What a learned end belongs to: the query of the request without its page and
page size (the end is a count of rows, the same at any page size), the rule and the
application's parameters.
-}
totalKey : Request -> TotalKey
totalKey request =
    let
        asked =
            request.query
    in
    { query = { asked | page = 1, pageSize = 0 }, rule = request.rule, params = request.params }


{-| The answer to the latest request of a list with pages, which skipped `skipped`
rows added at the top: the offset and the total are counted without them.
-}
pageAnswered : Request -> Int -> Result Remote.Problem (Answer row) -> Inner id row -> Step id row
pageAnswered sent skipped sentResult before =
    let
        request =
            { sent | offset = sent.offset - skipped }

        result =
            Result.map (\answer -> { answer | total = Maybe.map (\n -> max 0 (n - skipped)) answer.total }) sentResult

        ticket =
            request.ticket
    in
    case result of
        Ok answer ->
            let
                asked =
                    Table.query before.table

                answered =
                    counted request answer

                key =
                    totalKey request

                -- A full page without a count says only "at least one more". If the
                -- end was learned before for the same query (a short or empty page
                -- further on) and this page ends at or before it, the end still holds:
                -- keep it, so the next page is not offered and asked for again. A full
                -- page past it, or another query, drops it.
                known =
                    case ( answered.known, before.total ) of
                        ( Nothing, Just end ) ->
                            if before.totalOf == Just key && request.offset + List.length answer.rows <= end then
                                Just end

                            else
                                Nothing

                        _ ->
                            answered.known

                page =
                    { rows = answer.rows, total = Maybe.withDefault answered.atLeast known }

                lastPage =
                    max 1 (ceiling (toFloat page.total / toFloat (max 1 asked.pageSize)))
            in
            if List.isEmpty page.rows && page.total > 0 && asked.page > lastPage then
                -- rows were removed and the page is past the end: ask for the last one
                ask { before | table = Table.setPage lastPage before.table, total = known, totalOf = Just key } Cmd.none

            else if page.total > 0 && asked.page > lastPage then
                -- a backend that answers past the end with the last page: show it as that
                { state =
                    State
                        { before
                            | rows = Loaded page.rows
                            , total = known
                            , totalOf = Just key
                            , table = Table.setPage lastPage before.table
                        }
                , cmd = Task.perform (Stamped ticket) Time.now
                , requests = []
                , save = Nothing
                }

            else
                { state =
                    State
                        { before
                            | rows = Loaded page.rows
                            , total = known
                            , totalOf = Just key
                            , table =
                                -- nothing matches any more: page 1 is the same empty answer
                                if page.total == 0 && asked.page > 1 then
                                    Table.setPage 1 before.table

                                else
                                    before.table
                        }
                , cmd = Task.perform (Stamped ticket) Time.now
                , requests = []
                , save = Nothing
                }

        Err problem ->
            -- the time is only kept for data that came
            idle { before | rows = Remote.refreshWith before.rows (Err problem) (Time.millisToPosix 0) }


{-| The answer to a block of a list that scrolls. The blocks take it only while they
wait for it (the same query, not asked again by a refresh, not answered yet); only
such an answer changes the state of the list.
-}
blockAnswered : Request -> Int -> Int -> Result Remote.Problem (Answer row) -> Table.Blocks row -> Inner id row -> Step id row
blockAnswered request number skipped result blocks before =
    let
        -- the block the request was made for, before the added rows it skipped
        asked =
            { offset = request.offset - skipped, limit = request.limit, ticket = number }
    in
    if not (Blocks.awaits asked blocks) then
        idle before

    else if skipped /= before.added then
        -- Asked before more rows were added at the top: the server's rows moved under
        -- it. Drop the answer and ask for the block again with the rows that wait
        -- skipped: failed and retried, it is missing again (shown rows of a refresh are
        -- kept, old). A block that had failed on its own is asked again with it.
        moreBlocks
            { before
                | scroll =
                    Just
                        (Blocks.received asked (Err (Remote.problem Remote.server)) blocks
                            |> Blocks.retry
                        )
            }
            Cmd.none

    else
        let
            -- the skipped rows are not in the blocks' count either
            received =
                Blocks.received asked
                    (Result.map (\block -> { block | total = Maybe.map (\n -> max 0 (n - skipped)) block.total }) result)
                    blocks

            answered =
                case result of
                    Ok block ->
                        { before
                            | rows =
                                -- other blocks of a refresh still on their way
                                if Freshness.busy (Blocks.freshness received) then
                                    Remote.refresh (Loaded block.rows)

                                else
                                    Loaded block.rows
                            , total = Table.blocksTotal received
                        }

                    Err problem ->
                        -- a failed block shows in the table; the list fails only
                        -- while it has no answer for this query, or a refresh failed
                        if Remote.isRefreshing before.rows || not (hasData before.rows) then
                            { before | rows = Remote.refreshWith before.rows (Err problem) (Time.millisToPosix 0) }

                        else
                            before

            next =
                moreBlocks { answered | scroll = Just received } Cmd.none
        in
        case result of
            Ok _ ->
                { next | cmd = Task.perform (Stamped request.ticket) Time.now }

            Err _ ->
                next


{-| The message for the answer to a `Request`, in a list with pages and in one that
scrolls alike: the rows asked for and the total (`Just n`, or `Nothing` from a server
that does not count), or the problem. The request already says what it asked for (a
page or a block), so there is one answer for both.

Without a total, neither kind of list makes one up. A list with pages learns the end
from a page shorter than its `limit` (then the count is known); after a full page the
next page can be reached, the table says "1–50 of more than 50" and the filter bar
shows no count. When the rows end exactly at a full page (100 rows in pages of 50),
the next page comes back empty: the list then asks for the page before it again, so
the user sees page 2 once more, after one extra request. The list keeps the end it
learned while the query stays the same (only the page changes) and no full page goes
past it, so the bounce does not repeat. A list that scrolls learns
the end from the first block shorter than its `limit`. In a list that scrolls a failed block
shows as a row with Try again in the table. The list notes when the answer came (for
"Old data from 14:05" after a later refresh fails), so there is no `Time.now` to
chain. An answer to a request that is no longer wanted (an older query, or one asked
before a `refresh`) is dropped by `update`.

**Signed out.** To the list a problem is a failure to show, with Try again; it cannot
send the user to sign in. Give the answer a message of your own and look at the
problem before `got` (your `toProblem` maps the status 401 to `Remote.unauthorized`):

    -- fetchOrders: Http.expectJson (\result -> GotOrders request (Result.mapError toProblem result)) ...
    GotOrders request result ->
        case result of
            Err problem ->
                if Remote.kind problem == Remote.unauthorized then
                    signOut model

                else
                    follow model (ServerList.update (ServerList.got request result) model.orders)

            Ok _ ->
                follow model (ServerList.update (ServerList.got request result) model.orders)

-}
got : Request -> Result Remote.Problem (Answer row) -> Msg row
got request result =
    Answered request result


hasData : Remote a -> Bool
hasData remote =
    case Remote.toMaybe remote of
        Just _ ->
            True

        Nothing ->
            False


{-| Nothing to ask, nothing to store.
-}
idle : Inner id row -> Step id row
idle inner =
    { state = State inner, cmd = Cmd.none, requests = [], save = Nothing }


{-| One message was applied (`before` to `after`): ask again if the query or the rule
changed, and say whether the views are to be stored.
-}
settle : Inner id row -> Inner id row -> Cmd (Msg row) -> Step id row
settle before after cmd =
    let
        ruleChanged =
            (FilterBar.rule after.filterBar /= FilterBar.rule before.filterBar)
                || (after.params /= before.params)

        -- a new rule (or parameters) starts at page 1, and "all matching" would mean other rows
        next =
            if ruleChanged then
                { after | table = after.table |> Table.setPage 1 |> Table.dropAllMatching }

            else
                after

        step =
            if ruleChanged || Table.query next.table /= Table.query before.table then
                ask next cmd

            else
                -- a list that scrolls asks for the rows that scrolled into view
                moreBlocks next cmd
    in
    if SavedViews.views next.views /= SavedViews.views before.views then
        { step | save = Just (SavedViews.views next.views) }

    else
        step


{-| Ask now: a new ticket, and the rows that are on the screen stay (dimmed and busy)
until the answer comes. For a new query a list that scrolls forgets its blocks and asks
for the rows in view again; the answers to the blocks asked before are dropped (a
refresh of the same query is `refreshInner`). A new query starts over from the first
rows, so a list that scrolls also goes back to the top: the blocks asked are the first
ones, not those where scrolling rested for the query before (a sort or search of
the table's own is at the top already; a rule or an `applyView` is not).
-}
ask : Inner id row -> Cmd (Msg row) -> Step id row
ask given cmd =
    let
        -- a step other than `fromQueryString` asked: the address it wrote is new
        -- (`fromQueryString` marks its own request after this)
        inner =
            { given | addressAsked = Nothing }
    in
    case inner.scroll of
        Just blocks ->
            moreBlocks
                { inner
                    | scroll = Just (Blocks.resetToTop blocks)
                    , ticket = inner.issued
                    , rows = Remote.refresh inner.rows

                    -- from the top, the rows added there are in the answers
                    , added = 0
                    , said = 0
                    , topAgain = False
                }
                (Cmd.batch [ cmd, Scrolling.scrollToTop inner.id ScrolledToTop ])

        Nothing ->
            let
                ticket =
                    inner.ticket + 1

                q =
                    Table.query inner.table

                asked =
                    { inner | ticket = ticket, rows = Remote.refresh inner.rows }

                -- page 1 brings the rows added at the top; a later page skips them,
                -- as a list that scrolls does, so its rows are the ones the user expects
                next =
                    if q.page <= 1 then
                        { asked | added = 0, said = 0, topAgain = False }

                    else
                        asked
            in
            { state = State next
            , cmd = cmd
            , requests =
                [ { query = q
                  , rule = FilterBar.rule next.filterBar
                  , params = next.params
                  , offset = (max 1 q.page - 1) * q.pageSize + next.added
                  , limit = q.pageSize
                  , ticket = PageTicket ticket next.added
                  }
                ]
            , save = Nothing
            }


{-| In a list that scrolls: the blocks that the table wants now (the rows where
scrolling came to rest, the first rows at the start), each a request with the rule.
With pages: nothing to ask.
-}
moreBlocks : Inner id row -> Cmd (Msg row) -> Step id row
moreBlocks inner cmd =
    case inner.scroll of
        Just blocks ->
            let
                ( next, made ) =
                    Table.blockRequests inner.table blocks

                currentRule =
                    FilterBar.rule inner.filterBar
            in
            { state =
                State
                    { inner
                        | scroll = Just next
                        , issued = List.foldl (\r highest -> max r.ticket highest) inner.issued made
                    }
            , cmd = cmd
            , requests =
                List.map
                    (\r ->
                        { query = r.query
                        , rule = currentRule
                        , params = inner.params
                        , offset = r.offset + inner.added
                        , limit = r.limit
                        , ticket = BlockTicket r.ticket inner.added
                        }
                    )
                    made
            , save = Nothing
            }

        Nothing ->
            { state = State inner, cmd = cmd, requests = [], save = Nothing }


forceRequest : Step id row -> Step id row
forceRequest step =
    case ( step.requests, step.state ) of
        ( [], State inner ) ->
            let
                asked =
                    ask inner step.cmd
            in
            { asked | save = step.save }

        _ ->
            step


{-| Given the state of `init` (before `update` ran), `applyView`, `setParams` and
`setRule` always ask: their step may be followed instead of the one of `init`
(`fromQueryString` goes through `whileWaitingAt`).
-}
whileWaiting : Inner id row -> Step id row -> Step id row
whileWaiting before step =
    if before.fresh then
        forceRequest step

    else
        step


{-| `whileWaiting` for `fromQueryString`: an address that says what the list shows asks
again until `update` has run a message (the step of `init` may not have been followed),
except when the last step of `fromQueryString` asked for exactly that already. That
address is the one the application wrote after following that step, which an `AppShell`
reports back: asking again would write it again, without end. The exception holds once:
a step that was not followed (its requests dropped) strands the list for one address at
most, and `refresh` asks in any case.
-}
whileWaitingAt : Inner id row -> Step id row -> Step id row
whileWaitingAt before step =
    let
        (State after) =
            step.state
    in
    if List.isEmpty step.requests && addressAlreadyAsked after then
        { step | state = State { after | addressAsked = Nothing } }

    else
        whileWaiting before step


{-| Marks the request of a step of `fromQueryString` as asked for by an address.
-}
rememberAddress : Step id row -> Step id row
rememberAddress step =
    if List.isEmpty step.requests then
        step

    else
        { step | state = mapInner (\inner -> { inner | addressAsked = Just (askedOf inner) }) step.state }


{-| The user applied a view (or "Reset", or a link named one): its rule goes into the
filter bar, and the query and the layout it holds into the table. A view without a
query, and "Reset" to no view, take away the search and the column filters; the sort
and the page size stay. A view without a layout leaves the columns as they are.
-}
loadActiveView : Inner id row -> Inner id row
loadActiveView inner =
    let
        active =
            SavedViews.active inner.views

        newRule =
            active |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup
    in
    { inner
        | filterBar = FilterBar.setRule newRule inner.filterBar
        , table =
            (case active |> Maybe.andThen .query of
                Just q ->
                    Table.setQuery q inner.table

                Nothing ->
                    Table.clearFilters inner.table
            )
                |> (case active |> Maybe.andThen .layout of
                        Just layout ->
                            Table.setLayout layout

                        Nothing ->
                            identity
                   )
    }


{-| Whether the user has filtered or paged the list yet: a default view that arrives
later must not replace what they did. The sort and the page size do not count: the
application may set them from a stored setting before the views come.
-}
untouched : Inner id row -> Bool
untouched inner =
    let
        q =
            Table.query inner.table
    in
    Rule.isEmpty (FilterBar.rule inner.filterBar)
        && (q.search == "")
        && List.isEmpty q.filters
        && (q.page == 1)
        && (SavedViews.active inner.views == Nothing)



-- OTHER CHANGES


{-| Asks again with the same query, for a refresh button or after the application
changed rows on the server (a bulk action). The rows on the screen stay while the
answer comes. A list that scrolls keeps its rows too: it asks for the blocks in view
again (and for the others when they scroll into view), drawn refreshing until their
answers come; a refresh that fails keeps them as old data with Try again.
-}
refresh : State id row -> Step id row
refresh (State inner) =
    -- its request goes out: a later change asks only when it changes the query
    refreshInner { inner | fresh = False }


{-| The same query again: a list with pages asks for its page, a list that scrolls
asks again for the blocks it shows, keeping their rows.
-}
refreshInner : Inner id row -> Step id row
refreshInner inner =
    case inner.scroll of
        Just blocks ->
            moreBlocks
                { inner
                    | scroll = Just (Table.refreshBlocks blocks)
                    , rows = Remote.refresh inner.rows
                }
                Cmd.none

        Nothing ->
            ask inner Cmd.none


{-| Takes away every filter: the chips of the filter bar, the column filters and the
search of the table. The page's own parameters (`setParams`) are the scope of the page,
not filters, and stay (a tab stays the tab); take them away with `setParams []`. The
table's own "Reset filters" button does the same; use this for a command or a shortcut
("Clear filters").
-}
clearFilters : State id row -> Step id row
clearFilters (State before) =
    settle before
        { before
            | filterBar = FilterBar.clear before.filterBar
            , table = Table.clearFilters before.table
        }
        Cmd.none


{-| Puts a rule into the filter bar and asks from page 1, for a link from elsewhere
("the orders of this customer" on a dashboard) or a command. A rule that the filter bar
shows already asks for nothing.

    ServerList.setRule (Rule.allOf [ Rule.is "customer" customer.id ]) model.orders

It replaces the whole rule, the user's filter chips too. A control outside the table
(a status Select) owns one condition beside them: change that one in the rule the list
has, with `Rule.setConditionOn`, and set the result.

    ServerList.setRule
        (Rule.setConditionOn "status" (Maybe.map (Rule.is "status") selected) (ServerList.rule model.orders))
        model.orders

-}
setRule : Rule -> State id row -> Step id row
setRule newRule (State before) =
    whileWaiting before
        (settle before
            (if Support.same newRule (FilterBar.rule before.filterBar) then
                before

             else
                { before | filterBar = FilterBar.setRule newRule before.filterBar }
            )
            Cmd.none
        )


{-| Sets the page's own filters, kept as plain parameters of the address and the request
(`status=open&from=2026-01-01`), for controls outside the table whose values are a record
of yours rather than conditions of the filter bar's rule: a tab, a status `Select`, a date
range, an "Overdue only" switch. When they differ from the ones the list has, the list goes
back to page 1, asks again and drops the answer to any earlier request; the same
parameters ask for nothing.

    ServerList.setParams (toParams { status = "open", overdue = True }) model.orders

    toParams : { status : String, overdue : Bool } -> List ( String, String )
    toParams filters =
        [ ( "status", filters.status )
        , ( "overdue"
          , if filters.overdue then
                "true"

            else
                ""
          )
        ]

Only the names declared with `setParamNames` are kept; a pair with any other name, or
with an empty value (no filter, so a record can say every field), is left out. A name
may come several times with different values (`status=open&status=paid`, for a set of
values); the list keeps the pairs sorted by name and then by value, each pair once, so
the order of several values is not kept. Send them as `request.params`.
`toQueryString` writes them and `fromQueryString` reads the declared names back, so a link
and Back restore them; read your record from `params` after any step rather than keeping
a copy that can drift. `setParams []` takes them away. They are the scope of the page,
not filters: the table does not count them as active filters (an empty tab says "no
rows", not "no matches"), and its "Reset filters" and `clearFilters` leave them.

A saved view keeps the rule and the query, not these parameters, and applying a view
leaves them as they are. So a filter that the user should save in a view, or see as a
chip, is a condition of the rule (`setRule` with `Rule.setConditionOn`); parameters are
for the scope of the page that stays the same across its views (a tab, a period, an
"Overdue only" switch).

-}
setParams : List ( String, String ) -> State id row -> Step id row
setParams given (State before) =
    whileWaiting before (settle before { before | params = ownParams before.paramNames given } Cmd.none)


{-| Declares the names of the page's own parameters (`setParams`), once, on the state of
`init` before anything reads an address. `fromQueryString` reads only these names and
ignores every other parameter of the address (a drawer's `order=42`, `utm_source`), so
other state in the address never filters or resets the list. Without it (the default)
the list has no parameters of the page, and `setParams` keeps nothing. The list's own
names (`view`, `search`, `sort`, `rule`, `filters`, `page`, `size`) cannot be declared.

    -- in init
    (ServerList.init "invoices" []).state
        |> ServerList.setParamNames [ "status", "overdue" ]
        |> ServerList.fromQueryString (Maybe.withDefault "" url.query)

Parameters already set with a name that is no longer declared are taken away (without
asking).

-}
setParamNames : List String -> State id row -> State id row
setParamNames names (State inner) =
    let
        declared =
            List.filter (\name -> name /= "" && not (List.member name reservedParams)) names
    in
    State { inner | paramNames = declared, params = ownParams declared inner.params }


{-| The page's own filters as `setParams` (or an address) gave them, sorted by name, with
no empty value. Read the controls from it:

    statusOf : ServerList.State id row -> String
    statusOf list =
        ServerList.params list
            |> List.filter (\( name, _ ) -> name == "status")
            |> List.map Tuple.second
            |> List.head
            |> Maybe.withDefault ""

-}
params : State id row -> List ( String, String )
params (State inner) =
    inner.params


{-| The parameters a list writes into the address itself.
-}
reservedParams : List String
reservedParams =
    [ "view", "search", "sort", "rule", "filters", "page", "size" ]


{-| The pairs of `given` with a declared name and a value, sorted, each once.
-}
ownParams : List String -> List ( String, String ) -> List ( String, String )
ownParams names given =
    given
        |> List.filter (\( name, value ) -> value /= "" && List.member name names)
        |> List.sort
        |> dropRepeats


dropRepeats : List a -> List a
dropRepeats items =
    case items of
        first :: ((second :: _) as rest) ->
            if first == second then
                dropRepeats rest

            else
                first :: dropRepeats rest

        _ ->
            items


{-| Tells the list that `count` rows were added at the top on the server (a live tail).

**The contract:** `count` is the number of new rows that match the list's current
request (its search, rule and `params`) and come first in its current sort (newest
first). The list skips that many rows in its requests, so a count that is not that
hides real rows: when the rows came elsewhere in the order (the user sorted oldest
first) or you cannot tell whether they match, call `refresh` instead. A count your poll
learned for an earlier query is not for this one: drop it (compare what the poll asked
with `query` and `params`); a new query forgets the count anyway.

At the top of a list that scrolls, or on page 1 of a list with pages, the rows on the
screen are asked again and stay until the answer comes, and the new rows appear at the
top; arrivals while that answer is on its way are asked for once more after it, not
once each. Elsewhere the list only counts them: the user's place and focus stay, the
requests skip the added rows (so the next page or block is the one the user expects),
and `viewNewRows` offers "Show 3 new rows", announced politely at most once every few
seconds. Rows shown in place are not announced. A failed first request and a `count`
below 1 change nothing; rows added before the first answer came (also while a list
that may not ask yet waits) are asked for once more after it.

    LogsAdded added ->
        follow model (ServerList.rowsAdded added model.logs)

The step has a command (a list that scrolls looks where its scroll area is; the
announcement waits on a timer): follow it like any other. When the table is not on the
page, a list that scrolls counts the rows; they show after `showNewRows`, or with the
next arrival once the user is at the top.

-}
rowsAdded : Int -> State id row -> Step id row
rowsAdded count (State before) =
    if count < 1 then
        idle before

    else if not (hasData before.rows) then
        -- the first answer is on its way and may not have them: ask once more after it
        if Remote.isLoading before.rows || Remote.isRefreshing before.rows then
            idle { before | topAgain = True }

        else
            idle before

    else
        let
            arrival =
                before.arrivals + 1

            arrived =
                { before | arrivals = arrival, fresh = False }

            waiting =
                { arrived | added = before.added + count, announcing = True }

            -- arrivals until the timer goes off are said together
            announce =
                if before.announcing then
                    Cmd.none

                else
                    Process.sleep announceDelay |> Task.perform (\_ -> Announce)
        in
        case before.scroll of
            Just _ ->
                -- counted (and skipped) until the scroll area says it is at the top
                { state = State waiting
                , cmd =
                    Cmd.batch
                        [ announce
                        , Dom.getViewportOf (scrollDomId before.id)
                            |> Task.attempt
                                (\result ->
                                    case result of
                                        Ok viewport ->
                                            CheckedTop arrival (viewport.viewport.y <= 0)

                                        Err _ ->
                                            CheckedTop arrival False
                                )
                        ]
                , requests = []
                , save = Nothing
                }

            Nothing ->
                if (Table.query before.table).page <= 1 then
                    showAtTop arrived

                else
                    { state = State waiting, cmd = announce, requests = [], save = Nothing }


{-| How long the live region waits before it says how many rows wait, so a fast tail
is announced every few seconds, not on every arrival.
-}
announceDelay : Float
announceDelay =
    3000


{-| Rows came at the top while the user is there: ask for the rows on the screen again
(they stay until the answer), or, while that answer is on its way, once more after it.
-}
showAtTop : Inner id row -> Step id row
showAtTop inner =
    if Remote.isRefreshing inner.rows || Remote.isLoading inner.rows then
        idle { inner | topAgain = True }

    else
        refreshInner inner


{-| After an answer was taken: rows that came at the top meanwhile are asked for now,
once, when the rows have settled; a failure forgets them (Try again asks anyway).
-}
askTopAgain : Step id row -> Step id row
askTopAgain step =
    case step.state of
        State inner ->
            if not inner.topAgain || Remote.isRefreshing inner.rows || Remote.isLoading inner.rows then
                step

            else if Remote.isFailed inner.rows || Remote.staleProblem inner.rows /= Nothing then
                { step | state = State { inner | topAgain = False } }

            else
                let
                    again =
                        refreshInner { inner | topAgain = False }
                in
                { again | cmd = Cmd.batch [ step.cmd, again.cmd ], requests = step.requests ++ again.requests, save = step.save }


{-| Shows the rows added at the top (`rowsAdded`), as the button of `viewNewRows` does:
a list that scrolls goes back to its first row and a list with pages to page 1, and asks
again. For a shortcut or a command; with no rows waiting it asks again from the top all
the same. Unlike the button it leaves focus where it is.
-}
showNewRows : State id row -> Step id row
showNewRows (State before) =
    showNew { before | fresh = False } Cmd.none


showNew : Inner id row -> Cmd (Msg row) -> Step id row
showNew before cmd =
    let
        cleared =
            { before | added = 0, said = 0 }
    in
    case before.scroll of
        Just _ ->
            ask cleared cmd

        Nothing ->
            ask { cleared | table = Table.setPage 1 before.table } cmd


{-| How many rows were added at the top (`rowsAdded`) and are not shown yet: 0 when
none wait, and after they were shown or the query changed.
-}
newRowCount : State id row -> Int
newRowCount (State inner) =
    inner.added


{-| An attribute of `viewNewRows`.
-}
type Attribute
    = Attribute (NewRowsConfig -> NewRowsConfig)


type alias NewRowsConfig =
    { locale : Locale }


{-| The language of `viewNewRows`, from the application's settings (default English).
-}
settings : Settings -> Attribute
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })


{-| The rows added at the top (`rowsAdded`): a polite live region that announces them
("3 new rows"), always on the page, and, while rows wait, a small button "Show 3 new
rows" (`showNewRows`, then focus on the table). Put it above the table or in the
table's `toolbarActions`; it takes no room while nothing waits.

    ServerList.viewNewRows LogsMsg [ ServerList.settings model.settings ] model.logs

-}
viewNewRows : (Msg row -> msg) -> List Attribute -> State id row -> Html msg
viewNewRows toMsg attributes (State inner) =
    let
        config =
            List.foldl (\(Attribute change) acc -> change acc) { locale = Locale.en } attributes

        rowsText n =
            if n == 1 then
                Locale.pick config.locale { en = "1 new row", nb = "1 ny rad" }

            else
                Locale.pick config.locale
                    { en = String.fromInt n ++ " new rows"
                    , nb = String.fromInt n ++ " nye rader"
                    }

        -- set at most once per `announceDelay`, when the count grew
        announced =
            if inner.said < 1 then
                ""

            else
                rowsText inner.said
    in
    Html.div []
        [ Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status", Attr.attribute "aria-live" "polite" ]
            [ Html.text announced ]
        , Internal.viewIf (inner.added > 0)
            (Button.view
                [ Button.secondary
                , Button.small
                , Button.icon Icon.arrowUp
                , Button.onClick (toMsg ShowNewRows)
                ]
                (Locale.pick config.locale
                    { en = "Show " ++ rowsText inner.added
                    , nb = "Vis " ++ rowsText inner.added
                    }
                )
            )
        ]


{-| Gives the list the server's totals over all the rows that match the request (not
only the page or block it answers): sums, counts, a balance, as text keyed by names of
yours. They are kept when `request` is the latest of the list (an older one is
ignored, as its rows are) and stay until later ones replace them. Call it beside `got`
with the same request, for every answer that came, with an empty `Dict` when the
server sent no totals (they are taken away then); the order of the two does not matter.

    ServerList.setTotals request (Dict.fromList [ ( "amount", "12 450.00" ) ]) model.invoices

-}
setTotals : Request -> Dict String String -> State id row -> State id row
setTotals request given (State inner) =
    let
        current =
            case ( inner.scroll, request.ticket ) of
                ( Nothing, PageTicket number _ ) ->
                    number == inner.ticket

                ( Just _, BlockTicket number _ ) ->
                    number > inner.ticket

                _ ->
                    False
    in
    if current then
        State { inner | totals = given }

    else
        State inner


{-| The totals the server sent last for the list (`setTotals`), empty before any. Show
them in a `Table.footer` or above the table (see "Totals of all matching rows").
-}
totals : State id row -> Dict String String
totals (State inner) =
    inner.totals


{-| Replaces the saved views, for example when they came from the backend after the
list was made. When the views arrive for the first time, a view named before they came
(by `applyView`, or the `view` of an address given to `fromQueryString`) is applied; else
the default view is, if the user has not filtered or paged the list yet. A later list
(the echo of a store, another tab) only replaces the views, so the filters that are on
the screen stay.
-}
setViews : List SavedView -> State id row -> Step id row
setViews views (State before) =
    let
        firstViews =
            not before.viewsArrived && not (List.isEmpty views)

        withViews =
            { before
                | views = SavedViews.setViews views before.views
                , viewsArrived = before.viewsArrived || firstViews
                , pending =
                    if firstViews then
                        NoPending

                    else
                        before.pending
            }

        withDefault =
            case SavedViews.defaultView withViews.views of
                Just defaultView ->
                    if untouched before then
                        loadActiveView { withViews | views = SavedViews.apply defaultView.name withViews.views }

                    else
                        withViews

                Nothing ->
                    withViews

        applied =
            if firstViews then
                case before.pending of
                    Apply name ->
                        let
                            picked =
                                SavedViews.apply name withViews.views
                        in
                        -- `apply` counts up only for a name that is in the list
                        if SavedViews.revision picked /= SavedViews.revision withViews.views then
                            loadActiveView { withViews | views = picked }

                        else
                            withDefault

                    Mark name ->
                        { withViews | views = SavedViews.setActive name withViews.views }

                    NoPending ->
                        withDefault

            else
                withViews

        settled =
            settle before applied Cmd.none

        -- the first page is asked here when `init` calls this; views that arrive while
        -- it is on its way ask only when they changed the query
        step =
            case before.rows of
                NotAsked ->
                    forceRequest settled

                _ ->
                    settled
    in
    -- the views came from the application: nothing to store
    { step | save = Nothing }


{-| Applies the view with this name as if the user had picked it: a link that names a
view (`#/orders?view=Open`) or the view the user had last time calls it. Before the views
came from the backend the name waits for them, and `setViews` applies it when they come
(ahead of the default view). A name that is not in the list changes nothing.
-}
applyView : String -> State id row -> Step id row
applyView name (State before) =
    applyViewFrom (whileWaiting before) before before name


{-| `applyView` on `base`, a change of `before` (the page's parameters of an address),
compared with `before` to decide whether to ask; `waiting` decides whether a step that
asks for nothing asks before the first answer.
-}
applyViewFrom : (Step id row -> Step id row) -> Inner id row -> Inner id row -> String -> Step id row
applyViewFrom waiting before base name =
    let
        picked =
            { base | views = SavedViews.apply name base.views }

        found =
            SavedViews.revision picked.views /= SavedViews.revision base.views
    in
    waiting
        (settle before
            (if found then
                loadActiveView { picked | pending = NoPending }

             else if before.viewsArrived then
                picked

             else
                { picked | pending = Apply name }
            )
            Cmd.none
        )


{-| Opens the saved views with the form for a new view open ("New saved view", from a
button or a shortcut). The form saves the current rule and query.
-}
startSaveView : State id row -> Step id row
startSaveView (State before) =
    let
        ( views, cmd ) =
            SavedViews.startSave before.views
    in
    { state = State { before | views = views }, cmd = Cmd.map ViewsMsg cmd, requests = [], save = Nothing }



-- THE ADDRESS


{-| The list as the query of an address, without the `?`: the active view (`view`; before
the saved views came, the view named to wait for them),
the search, the sort (`sort=-total,customer`, a `-` for descending), the filter bar's
rule and the column filters (as JSON), the page (when it is not 1), the page size, and
last the page's own parameters (`setParams`). Every text is percent-encoded, so any name
or search is safe in a link.

    ServerList.toQueryString model.orders -- "view=Open&search=fjord&page=3&size=25&status=open"

The names, in the order they are written (a part that is empty or the default is left out,
except `size`, which is always there):

  - `view`: the name of the active saved view.
  - `search`: the search text.
  - `sort`: column ids joined by `,`, each with a leading `-` when descending.
  - `rule`: the filter bar's rule as JSON (`Rule.encode`).
  - `filters`: the column filters as a JSON list (the `filters` field of `Table.encodeQuery`).
  - `page`: the page number, only when it is not 1.
  - `size`: the page size.
  - then the page's own parameters (`setParamNames`, `setParams`), sorted by name.

These are the names of the address only. The request to your server is a separate
thing: send `request.query` (`Table.encodeQuery`) and `request.params` in whatever shape
your endpoint takes. Read an address back with `fromQueryString`, never by parsing these
names yourself.

-}
toQueryString : State id row -> String
toQueryString (State inner) =
    let
        q =
            Table.query inner.table

        current =
            FilterBar.rule inner.filterBar

        param key value =
            key ++ "=" ++ Internal.percentEncode value
    in
    String.join "&"
        (List.concat
            [ case SavedViews.active inner.views of
                Just saved ->
                    [ param "view" saved.name ]

                Nothing ->
                    -- a view named before the views came waits in `pending`: the
                    -- address keeps its name, so reading it back does not forget it
                    pendingName inner.pending |> Maybe.map (\name -> [ param "view" name ]) |> Maybe.withDefault []
            , if String.isEmpty q.search then
                []

              else
                [ param "search" q.search ]
            , if List.isEmpty q.sort then
                []

              else
                [ "sort=" ++ String.join "," (List.map sortText q.sort) ]
            , if Rule.isEmpty current then
                []

              else
                [ param "rule" (Encode.encode 0 (Rule.encode current)) ]
            , if List.isEmpty q.filters then
                []

              else
                [ param "filters" (filtersText q) ]
            , if q.page > 1 then
                [ "page=" ++ String.fromInt q.page ]

              else
                []
            , [ "size=" ++ String.fromInt q.pageSize ]
            , List.map (\( name, value ) -> Internal.percentEncode name ++ "=" ++ Internal.percentEncode value) inner.params
            ]
        )


{-| Puts the list where an address says (the part after the `?`, as `toQueryString`
writes it) and asks when that is not what the list shows. A parameter that is missing
takes the value of an empty list (no search, no sort, no filters, page 1), except the page
size, which stays (a size above 500 counts as missing). An address with only `view=Name` applies that view; an address with
none of these parameters is "Reset": the default view, or no filters. A parameter that
cannot be read counts as missing. The names declared with `setParamNames` are the page's
own parameters (`setParams`): a change of them goes back to page 1 and asks, like a new
rule. Every other parameter is ignored.

Give it every address that comes, with no comparison of your own: the address that
`toQueryString` wrote after following a step of `fromQueryString` asks for nothing, also
while that answer is on its way, and once the list has run a message, any address that
says what it shows asks for nothing (see "The list in the address"). A step whose
requests you drop is followed later with `refresh`.

    ServerList.fromQueryString "view=Open&page=2" model.orders

-}
fromQueryString : String -> State id row -> Step id row
fromQueryString text (State before) =
    rememberAddress (fromAddress text before)


fromAddress : String -> Inner id row -> Step id row
fromAddress text before =
    let
        waiting =
            whileWaitingAt before

        pairs =
            parseParams text

        raw key =
            pairs |> List.filter (\( name, _ ) -> name == key) |> List.head |> Maybe.map Tuple.second

        -- the declared names are the page's; every other parameter is not the list's
        newParams =
            pairs
                |> List.filterMap (\( name, value ) -> Maybe.map2 Tuple.pair (decode name) (decode value))
                |> ownParams before.paramNames

        decoded key =
            raw key |> Maybe.andThen decode

        viewName =
            decoded "view"

        listed =
            List.any (\key -> raw key /= Nothing) [ "search", "sort", "rule", "filters", "page", "size" ]
    in
    if listed then
        let
            q =
                Table.query before.table

            wanted =
                { search = decoded "search" |> Maybe.withDefault ""
                , sort = raw "sort" |> Maybe.map parseSort |> Maybe.withDefault []
                , filters = decoded "filters" |> Maybe.map parseFilters |> Maybe.withDefault []
                , page = raw "page" |> Maybe.andThen String.toInt |> Maybe.withDefault 1 |> max 1
                , pageSize =
                    raw "size"
                        |> Maybe.andThen String.toInt
                        |> Maybe.andThen
                            (\size ->
                                if size >= 1 && size <= maxPageSize then
                                    Just size

                                else
                                    Nothing
                            )
                        |> Maybe.withDefault q.pageSize
                }

            newRule =
                decoded "rule"
                    |> Maybe.andThen (Decode.decodeString Rule.decoder >> Result.toMaybe)
                    |> Maybe.withDefault Rule.emptyGroup

            -- node ids do not count: the rule of an address is the rule on the screen
            ruleChanged =
                not (sameRule newRule (FilterBar.rule before.filterBar))
                    || (newParams /= before.params)

            -- the address gives the page, also when the rule changed; "all matching"
            -- would mean other rows under another rule
            after =
                { before
                    | views = SavedViews.setActive viewName before.views

                    -- a view named before the views came is marked active when they come;
                    -- the address of the list as it is (as `toQueryString` writes it, with
                    -- the name of a view that waits) leaves the view, or the default
                    -- view, waiting as it was
                    , pending =
                        if before.viewsArrived then
                            NoPending

                        else if viewName == pendingName before.pending && not ruleChanged && wanted == q then
                            before.pending

                        else
                            Mark viewName
                    , filterBar =
                        if sameRule newRule (FilterBar.rule before.filterBar) then
                            before.filterBar

                        else
                            FilterBar.setRule newRule before.filterBar
                    , params = newParams
                    , table =
                        (if wanted == q then
                            before.table

                         else
                            Table.setQuery wanted before.table
                        )
                            |> (if ruleChanged then
                                    Table.dropAllMatching

                                else
                                    identity
                               )
                }
        in
        waiting
            (if ruleChanged || Table.query after.table /= q then
                ask after Cmd.none

             else
                idle after
            )

    else
        let
            -- the page's parameters come with a view or a "Reset" too
            base =
                { before | params = newParams }
        in
        case ( viewName, SavedViews.defaultView before.views ) of
            ( Just name, _ ) ->
                applyViewFrom waiting before base name

            ( Nothing, Just defaultView ) ->
                applyViewFrom waiting before base defaultView.name

            ( Nothing, Nothing ) ->
                waiting
                    (settle before
                        (loadActiveView { base | views = SavedViews.setActive Nothing base.views, pending = NoPending })
                        Cmd.none
                    )


{-| The largest page size an address can ask for; a larger one counts as missing.
-}
maxPageSize : Int
maxPageSize =
    500


sortText : ( Table.ColumnId, Table.Direction ) -> String
sortText ( column, direction ) =
    let
        name =
            Internal.percentEncode (Table.columnName column)

        -- a name that starts with "-" must not read as descending
        safe =
            if String.startsWith "-" name then
                "%2D" ++ String.dropLeft 1 name

            else
                name
    in
    case direction of
        Table.Descending ->
            "-" ++ safe

        Table.Ascending ->
            safe


parseSort : String -> List ( Table.ColumnId, Table.Direction )
parseSort value =
    String.split "," value
        |> List.filterMap
            (\part ->
                if String.startsWith "-" part then
                    decode (String.dropLeft 1 part) |> Maybe.map (\name -> ( Table.columnId name, Table.Descending ))

                else
                    decode part |> Maybe.map (\name -> ( Table.columnId name, Table.Ascending ))
            )
        |> List.filter (\( column, _ ) -> Table.columnName column /= "")


filtersText : Table.Query -> String
filtersText q =
    Table.encodeQuery q
        |> Decode.decodeValue (Decode.field "filters" Decode.value)
        |> Result.map (Encode.encode 0)
        |> Result.withDefault "[]"


parseFilters : String -> List ( Table.ColumnId, Table.Filter )
parseFilters value =
    case Decode.decodeString (Decode.list Decode.value) value of
        Ok filters ->
            Encode.object [ ( "filters", Encode.list identity filters ) ]
                |> Decode.decodeValue Table.queryDecoder
                |> Result.map .filters
                |> Result.withDefault []

        Err _ ->
            []


parseParams : String -> List ( String, String )
parseParams text =
    (if String.startsWith "?" text then
        String.dropLeft 1 text

     else
        text
    )
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.indexes "=" pair of
                    at :: _ ->
                        Just ( String.left at pair, String.dropLeft (at + 1) pair )

                    [] ->
                        if String.isEmpty pair then
                            Nothing

                        else
                            Just ( pair, "" )
            )


decode : String -> Maybe String
decode value =
    Url.percentDecode (String.replace "+" " " value)



-- READING


{-| The page of rows, as a `Remote`: loading, failed, the rows, or the rows with the
note that they are old or being refreshed. Give it to the parts of the page that
show the rows too. In a list that scrolls the table keeps the rows itself, and this is
only the state of the list (loading, failed, refreshing, old): its rows are the latest
block that came, not the rows on the screen, so read the state, not the rows.
-}
rows : State id row -> Remote (List row)
rows (State inner) =
    inner.rows


{-| How many rows match the query in all, from the last answer: `Nothing` before the
first, and while a server that does not count has not shown where the rows end (a
page or a block shorter than its `limit`). The filter bar shows no count then.
-}
total : State id row -> Maybe Int
total (State inner) =
    inner.total


{-| The rule of the filter bar as plain data.
-}
rule : State id row -> Rule
rule (State inner) =
    FilterBar.rule inner.filterBar


{-| The query of the table as plain data.
-}
query : State id row -> Table.Query
query (State inner) =
    Table.query inner.table


{-| The saved views, in the order of the list.
-}
savedViews : State id row -> List SavedView
savedViews (State inner) =
    SavedViews.views inner.views


{-| The view the user applied last, if it still exists. Keep its name with the views
to bring the user back to it next time (`applyView`).
-}
activeView : State id row -> Maybe SavedView
activeView (State inner) =
    SavedViews.active inner.views


{-| The state of the table, to read what the module does not give (`Table.selection`,
`Table.density`).
-}
table : State id row -> Table.State id
table (State inner) =
    inner.table


{-| Changes the table with a function of `Table` and asks again when that changed the
query: the page size from a stored setting, the sort, the selection after a bulk
action, the density. A change that leaves the query alone (the density, the selection)
asks for nothing, also before the first answer: follow the step of `init` too.

    ServerList.mapTable (Table.setPageSize 50) model.orders

-}
mapTable : (Table.State id -> Table.State id) -> State id row -> Step id row
mapTable change (State before) =
    settle before { before | table = change before.table } Cmd.none


{-| Changes the rows on the screen without asking the server: the row the user just
edited, as the server accepted it, with no round trip and no flicker. The total, the
page and the freshness of the rows stay. A list that scrolls holds its rows in the
table's blocks, which this does not reach: use `refresh` there.

    ServerList.mapRows
        (\order ->
            if order.id == saved.id then
                saved

            else
                order
        )
        model.orders

-}
mapRows : (row -> row) -> State id row -> State id row
mapRows change (State inner) =
    State { inner | rows = Remote.map (List.map change) inner.rows }


{-| Moves keyboard focus to the table. Use it when whatever had focus is gone: a bulk
action that removed the selected rows takes the bulk bar and its buttons with it.

    Cmd.map OrdersMsg (ServerList.focus model.orders)

-}
focus : State id row -> Cmd (Msg row)
focus (State inner) =
    Cmd.map TableMsg (Table.focus inner.table)



-- SELECTED ROWS


{-| What the user selected, for a request the application fulfils: rows picked one by
one (they can be on several pages), or every row that matches the query and the rule
except the ones taken out. The table cannot list the second: your backend does it.
-}
type Target id
    = Picked (List id)
    | Matching { query : Table.Query, rule : Rule, except : List id }


{-| The selection as a `Target`, or `Nothing` when nothing is selected. Needs the
`Klar.Ids` of the row ids that the table was given with `rowId`.

    case ServerList.target Ids.string model.orders of
        Just (ServerList.Picked ids) ->
            packOrders ids

        Just (ServerList.Matching { query, rule, except }) ->
            packAllMatching query rule except

        Nothing ->
            ( model, Cmd.none )

-}
target : Ids id -> State id row -> Maybe (Target id)
target ids (State inner) =
    case Table.selection ids inner.table of
        Table.Selected [] ->
            Nothing

        Table.Selected picked ->
            Just (Picked picked)

        Table.AllMatching { except } ->
            Just (Matching { query = Table.query inner.table, rule = FilterBar.rule inner.filterBar, except = except })



-- VIEW


{-| The table. It gets `Table.server` and the rows (`Table.serverScroll` and the
blocks in a list that scrolls), the retry and refresh buttons, the count of filters
from the filter bar and the button that clears them; give it the rest (`Table.columns`,
`Table.rowId`, `Table.searchable` ...).
-}
viewTable : (Msg row -> msg) -> List (Table.Attribute id row msg) -> State id row -> Html msg
viewTable toMsg attributes (State inner) =
    Table.view (TableMsg >> toMsg)
        ((case inner.scroll of
            Just blocks ->
                [ Table.serverScroll blocks
                , Table.onRetry (toMsg RetryBlocks)
                ]

            Nothing ->
                [ Table.server { total = inner.total }
                , Table.remote inner.rows
                , Table.onRetry (toMsg Refresh)
                ]
         )
            ++ [ Table.onRefresh (toMsg Refresh)
               , -- the page's parameters are its scope, not filters: not counted, not reset
                 Table.activeExternalFilters (Rule.conditionCount (FilterBar.rule inner.filterBar))
               , Table.onResetFilters (toMsg ClearFilters)
               ]
            ++ attributes
        )
        inner.table


{-| The filter bar. It gets the match count, in the state of the rows (counting
while the first answer is on its way, the old count dimmed while a new one is,
a retry when it failed); give it `FilterBar.fields` and the rest. In a list that scrolls
the retry asks again for the blocks that failed, and while a server that does not count
has not shown where the rows end there is no count.
-}
viewFilterBar : (Msg row -> msg) -> List (FilterBar.Attribute r msg) -> State id row -> Html msg
viewFilterBar toMsg attributes (State inner) =
    FilterBar.view (FilterBarMsg >> toMsg)
        ([ FilterBar.matchCount
            (case Remote.staleProblem inner.rows of
                -- after a failed refresh the count would be the one of the rule before
                Just why ->
                    Remote.Failed why

                Nothing ->
                    let
                        -- with pages, the count of the last answer; scrolling, the blocks'
                        known =
                            case inner.scroll of
                                Just blocks ->
                                    Table.blocksTotal blocks

                                Nothing ->
                                    inner.total
                    in
                    case known of
                        Just n ->
                            Remote.map (\_ -> n) inner.rows

                        Nothing ->
                            if hasData inner.rows then
                                -- rows came, but a server that does not count has not
                                -- shown the end (and may never): no count, not "counting"
                                Remote.NotAsked

                            else
                                Remote.map (\_ -> 0) inner.rows
            )
         , FilterBar.onRetry
            (toMsg
                (case inner.scroll of
                    -- the blocks that failed, not every block
                    Just _ ->
                        RetryBlocks

                    Nothing ->
                        Refresh
                )
            )
         ]
            ++ attributes
        )
        inner.filterBar


{-| The saved views button. It gets the current rule, query and table layout, which is
what "Save current view ..." saves; a view is compared with the rule and the query.
-}
viewSavedViews : (Msg row -> msg) -> List (SavedViews.Attribute msg) -> State id row -> Html msg
viewSavedViews toMsg attributes (State inner) =
    SavedViews.view (ViewsMsg >> toMsg)
        ([ SavedViews.currentRule (FilterBar.rule inner.filterBar)
         , SavedViews.currentQuery (Table.query inner.table)
         , SavedViews.currentLayout (Table.layout inner.table)
         ]
            ++ attributes
        )
        inner.views
