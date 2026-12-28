# Klar.ServerList

A list whose rows live on a server: a table, a filter bar and saved views that edit one query, and the glue that every such list needs, in one place.

Import: `import Klar.ServerList as ServerList` | Group: Rules and filters

Types: `Msg`, `State`, `Target`, `Ticket`, `Attribute`, `Step`, `Answer`, `Request`

## Signatures

```elm
type State id row  -- opaque: no constructors are exposed
type Msg row  -- opaque: no constructors are exposed
type alias Step id row =
    { state : State id row
    , cmd : Cmd (Msg row)
    , requests : List Request
    , save : Maybe (List SavedViews.SavedView)
    }
init : String -> List SavedViews.SavedView -> Step id row
update : Msg row -> State id row -> Step id row
got : Request -> Result Remote.Problem (Answer row) -> Msg row

-- A list that scrolls
initScrolling : String -> List SavedViews.SavedView -> Step id row

-- View
viewTable : (Msg row -> msg) -> List (Table.Attribute id row msg) -> State id row -> Html msg
viewFilterBar : (Msg row -> msg) -> List (FilterBar.Attribute r msg) -> State id row -> Html msg
viewSavedViews : (Msg row -> msg) -> List (SavedViews.Attribute msg) -> State id row -> Html msg

-- The request
type alias Request =
    { query : Table.Query
    , rule : Rule.Rule
    , params : List ( String, String )
    , offset : Int
    , limit : Int
    , ticket : Ticket
    }
type alias Answer row = { rows : List row, total : Maybe Int }
type Ticket  -- opaque: no constructors are exposed

-- Other changes
refresh : State id row -> Step id row
clearFilters : State id row -> Step id row
setRule : Rule.Rule -> State id row -> Step id row
setViews : List SavedViews.SavedView -> State id row -> Step id row
applyView : String -> State id row -> Step id row
startSaveView : State id row -> Step id row

-- The list in the address
toQueryString : State id row -> String
fromQueryString : String -> State id row -> Step id row
setDefaultSort : List ( Table.ColumnId, Table.Direction ) -> State id row -> Step id row

-- The page's own filters
setParamNames : List String -> State id row -> State id row
setParams : List ( String, String ) -> State id row -> Step id row
params : State id row -> List ( String, String )
setViewParamNames : List String -> State id row -> State id row

-- Rows added at the top
type Attribute  -- opaque: no constructors are exposed
rowsAdded : Int -> State id row -> Step id row
showNewRows : State id row -> Step id row
newRowCount : State id row -> Int
viewNewRows : (Msg row -> msg) -> List Attribute -> State id row -> Html msg
settings : Settings.Settings -> Attribute

-- Totals of all matching rows
setTotals : Request -> Dict String String -> State id row -> State id row
totals : State id row -> Dict String String

-- Reading the state
rows : State id row -> Remote.Remote (List row)
total : State id row -> Maybe Int
rule : State id row -> Rule.Rule
query : State id row -> Table.Query
savedViews : State id row -> List SavedViews.SavedView
activeView : State id row -> Maybe SavedViews.SavedView

-- The table and the rows
table : State id row -> Table.State id
mapTable : (Table.State id -> Table.State id) -> State id row -> Step id row
mapRows : (row -> row) -> State id row -> State id row
focus : State id row -> Cmd (Msg row)

-- Selected rows
type Target id
    = Picked (List id)
    | Matching { query : Table.Query, rule : Rule.Rule, except : List id }
target : Ids.Ids id -> State id row -> Maybe (Target id)
```

## Documentation

A list whose rows live on a server: a table, a filter bar and saved views that
edit one query, and the glue that every such list needs, in one place.

Use when: a screen is a table of rows that the server searches, filters, sorts and pages (or scrolls through), with a filter bar and saved views.
Do not use when: you have all the rows (use `Klar.Table` in client mode) or only one of the parts (use `Klar.Table` with `server` or `serverScroll`).
Quick path: `init`, `update`, `got`, `viewTable`, `viewFilterBar`, `viewSavedViews`; for millions of rows that scroll, `initScrolling` in place of init (with the same answer)

**What happened, and what to call.** Each gives a `Step` to follow, as `update`
does, except `mapRows`, which gives the new state:

  - The page was opened, or opened again (the route came from another page):
    `fromQueryString` with the address, and `refresh` when that step has no request.
    `fromQueryString` alone asks nothing for an address the list already shows, so the
    page would keep its old rows. See "Opening the page" under `init`.
  - The address changed while the page stays open (Back, a link, your own `replaceUrl`):
    `fromQueryString`, and never `refresh`, which would ask for ever.
  - A timer ticked, a live event came, or a row was added or changed on the server:
    `refresh`. (New rows at the top of a log: `rowsAdded`.)
  - The user saved one row, and the server answered with it: `mapRows` puts it on the screen
    with no request, and gives the new `State` to keep, not a `Step`; `refresh` instead when
    the change may move the row or take it away.
  - A control outside the table changed (a tab, a period, a `Select`): `setParams`, with the
    names declared once with `setParamNames` on the state of `init` (a name that is not
    declared is dropped, so the control does nothing). A filter that is shown as a chip is
    `setRule` with `Rule.setConditionOn`. Do not keep the value beside the list and call
    `mapTable (Table.setPage 1)`: on page 1 the query is the same, and nothing is sent.
  - The search text comes from elsewhere (a link, a command): `mapTable (Table.setSearch text)`.
  - A bulk action is done: clear the selection, then ask again:
    `ServerList.refresh (ServerList.mapTable Table.clearSelection model.orders).state`.

In an address the sort is one parameter with a `-` for descending (`sort=-created`); there
is no `dir`. Write addresses with `toQueryString`.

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
[recipe 11](../../website/RECIPES.md).

    module Main exposing (main)

    import Browser
    import Html exposing (Html)
    import Klar.FilterBar as FilterBar
    import Klar.Ids as Ids
    import Klar.Locale as Locale exposing (Locale)
    import Klar.Rule as Rule
    import Klar.SavedViews as SavedViews
    import Klar.ServerList as ServerList
    import Klar.Settings as Settings exposing (Settings)
    import Klar.Table as Table
    import Process
    import Task

    type alias Order =
        { id : String, customer : String, status : String }

    type alias Model =
        { settings : Settings, orders : ServerList.State String Order }

    type Msg
        = OrdersMsg (ServerList.Msg Order)

    -- the labels follow the language; the ids ("customer") never change
    fields : Locale -> List (Rule.Field Order)
    fields locale =
        [ Rule.textField "customer" (Locale.pick locale { en = "Customer", nb = "Kunde" }) .customer
        , Rule.textField "status" "Status" .status
        ]

    columns : Locale -> List (Table.Column Order Msg)
    columns locale =
        [ Table.text (Table.columnId "id") (Locale.pick locale { en = "Order", nb = "Ordre" }) .id []
        , Table.text (Table.columnId "customer") (Locale.pick locale { en = "Customer", nb = "Kunde" }) .customer []
        , Table.text (Table.columnId "status") "Status" .status []
        ]

    main : Program () Model Msg
    main =
        Browser.element
            { init = \_ -> follow Settings.default (ServerList.init "orders" [ SavedViews.savedView "Open" (Rule.is "status" "open") ])
            , update = \(OrdersMsg m) model -> follow model.settings (ServerList.update m model.orders)
            , view = view
            , subscriptions = \_ -> Sub.none
            }

    -- the one place that turns what the list asks for into commands
    follow : Settings -> ServerList.Step String Order -> ( Model, Cmd Msg )
    follow settings step =
        ( { settings = settings, orders = step.state }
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
        let
            locale =
                Settings.locale model.settings
        in
        Html.div []
            [ ServerList.viewSavedViews OrdersMsg [ SavedViews.settings model.settings ] model.orders
            , ServerList.viewFilterBar OrdersMsg
                [ FilterBar.fields (fields locale)
                , FilterBar.settings model.settings
                ]
                model.orders
            , ServerList.viewTable OrdersMsg
                [ Table.columns (columns locale)
                , Table.rowId Ids.string .id
                , Table.searchable
                , Table.settings model.settings
                ]
                model.orders
            ]

**The language.** Each of the three parts takes the `settings` of the application for its
own text (the filter bar's "Add filter", its count and "Try again"; English without them).
The words of the page, the labels of fields, choices and columns, are yours: make them
functions of the `Locale` and call them in `view`, as above. A rule, a saved view and the
server only know the ids, so where nothing is shown (`Rule.matches`, `Rule.valuesOf`,
`Rule.conditionsOn`) the fields of any language do: `fields Locale.en`.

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

**An in-memory backend** for a prototype (instead of the one hard-coded row of
`fetchOrders`): filter with `Rule.matches`, which takes today's `Date`, search the text
yourself, then cut the page. `Date.fromParts` gives a `Maybe`; get today with
`Date.fromPosix Time.utc now` (or `Settings.today`):

    answer today all request =
        let
            matching =
                all
                    |> List.filter (Rule.matches today (fields Locale.en) request.rule)
                    |> List.filter (\order -> String.contains (String.toLower request.query.search) (String.toLower order.customer))
        in
        { rows = matching |> List.drop request.offset |> List.take request.limit
        , total = Just (List.length matching)
        }

Sorting by `request.query.sort` is up to you as well. Wrap it as `got request (Ok (answer today all request))`.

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

For other operators (`IsNot`, `IsNoneOf`, `IsEmpty`, a number range), `Rule.conditionsOn`
gives the conditions on a field that every matching row satisfies, with their operators
and settled values (not those under "any of" or a negated group).

`update` returns a `Step`: the new state, a command to map into your own message, the
requests to send (when the query changed), and the list of saved views to store (when
the user saved, renamed, deleted or changed the default). Nothing here is a function in a
`Msg` or in the state.

**Selecting across pages.** A table in server mode only knows the rows on its page.
`Table.exportCsv` offers the selected rows while every one of them is on the page. A
selection that reaches over several pages, or "Select all N matching", is a `target`:
the ids picked, or the query, the rule and the exceptions, for the application to
fulfil in its backend (a bulk action, a CSV file of all the matching rows).
A CSV file of all the rows that match the current query, in one click, is a
`Link.serverFile` whose address is built from `query`, `rule` and `params` by the same
function that builds the request (see the example under `Link.serverFile`).

### `State`

```elm
type State id row  -- opaque: no constructors are exposed
```

The table, the filter bar and the saved views, the current page of rows with its
total, and the ticket of the latest request. The type parameters are the type of a row's
id (see `Table.rowId`) and of a row. Make it with `init`.

### `Msg`

```elm
type Msg row  -- opaque: no constructors are exposed
```

The messages of the three parts and of the answer. Wrap it in a constructor of your
own message type and give it to `update`; make the answer with `got`.

### `Step`

```elm
type alias Step id row =
    { state : State id row
    , cmd : Cmd (Msg row)
    , requests : List Request
    , save : Maybe (List SavedViews.SavedView)
    }
```

What happened: the new `state`, a command (to map into your message with `Cmd.map`),
the `requests` to send now (empty when nothing changed that the server must answer; at
most one in a list with pages, a block each in a list that scrolls), and the saved
`views` to store (`Nothing` while the list is as it was).

`save` holds all the views, the locked ones (`SavedViews.asLocked`) too, so it also says
which view is the default when that is a locked one. It is `Just` when the user's own views
changed or the default moved (also from one locked view to another). It is given once: when
storing it fails, send `savedViews` of the list again. Where it goes:

  - **A klar-go server**: `Api.saveViews "orders" save keys` of [Klar.Api](Klar.Api.md), as it is.

  - **A backend that keeps each view by its key**:
    `SavedViews.changes (ServerList.savedViews model.orders) save`, the views before and the
    ones to save. A locked view gives no change.

  - **A backend of your own that keeps the list as one setting**: leave out the locked views,
    which are not the user's to write, and store the name of the default beside them:

        own : List SavedView
        own =
            List.filter (\saved -> not saved.isLocked) save

        defaultName : Maybe String
        defaultName =
            save |> List.filter .isDefault |> List.head |> Maybe.map .name

    When the views come back, mark that view default (`SavedViews.asDefault`, and
    `isDefault = False` on the others) before `setViews`.

An application has one place that turns a `Step` into a command. Send the requests even
when the step came from `init`: they are the first page.

### `init`

```elm
init : String -> List SavedViews.SavedView -> Step id row
```

A list with nothing loaded yet, called `id` (the ids of the three parts are made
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

**Opening the page is not every address change.** "Follow `refresh` each time the page
opens" means when the route comes to the list's page from another page (or the program
starts on it), never on every address change while the page stays open. `refresh`
always asks, a step that asks is followed by your `replaceUrl`, and `Browser.application`
reports that address back as a change: refreshing on every change asks for ever. So a
page has two entry points. `enter` reads the address and asks once (with the request of
`fromQueryString` when the address changed the list, with `refresh` when it did not);
`addressChanged` gives the address to `fromQueryString` only, which asks for nothing
when the address is the one the list wrote itself (see "The list in the address"):

    -- the route came to the orders page from another page, or the program started there
    enterOrders queryText page =
        let
            step =
                ServerList.fromQueryString queryText page.orders
        in
        if List.isEmpty step.requests then
            follow page (ServerList.refresh step.state)

        else
            follow page step

    -- the address changed while the orders page stays open: Back, a link, your own replaceUrl
    ordersAddressChanged queryText page =
        follow page (ServerList.fromQueryString queryText page.orders)

    -- in update: which one depends on the page before (`routeFromUrl` reads the path)
    UrlChanged url ->
        let
            next =
                { model | route = routeFromUrl url }
        in
        if next.route /= Orders then
            -- another page: its address is not for the list
            ( next, Cmd.none )

        else if model.route == Orders then
            ordersAddressChanged (queryOf url) next

        else
            enterOrders (queryOf url) next

### `update`

```elm
update : Msg row -> State id row -> Step id row
```

Applies a message of the table, the filter bar, the saved views or the answer.
A change of the query or the rule asks again (with page 1 when the rule changed); an
answer to an old request is dropped.

### `got`

```elm
got : Request -> Result Remote.Problem (Answer row) -> Msg row
```

The message for the answer to a `Request`, in a list with pages and in one that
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

This is the one way, for a list with pages and one that scrolls alike: the list has no
signed-out message of its own, since the `Problem` the application made is already the
fact. The answer that was kept from the list leaves it waiting; when the user has
signed in again, follow `refresh`, which asks again for the rows on the screen. To
forget the rows instead (another user may sign in), put
`(ServerList.init "orders" []).state` back when signing out (see `init`).

## A list that scrolls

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

A backend that takes `offset` and `limit` reads them from the request, never from the
address: the address (`toQueryString`) says the query, not the rows in view. Facts of an
answer beyond `{ rows, total }` (capped, scanned) go to `setTotals`: see "Totals of all
matching rows". A server that cannot count sends `total = Nothing`; the list learns the end from the
first block that comes back shorter than its `limit`. Until then the filter bar shows
no count (the table says "at least" in its range).

**When blocks are asked.** Scrolling itself asks for nothing: a new block is asked when
scrolling comes to rest (120 ms after the last scroll event), and only the blocks that
hold the rows drawn at that offset (the rows in view and a few around them), at most
three at a time. Blocks still waiting for the previous resting place go out as answers
come in, also while the user scrolls on. Blocks are also asked at the start (the first
rows), after a new search, sort, rule or parameter (from the top), and on `refresh` (the
blocks in view). A jump, such as dragging the thumb to the bottom or a
browser test that sets `scrollTop`, therefore skips the blocks in between: they are never
asked unless the user scrolls back to them. A browser test that jumps waits for the
requests of the blocks at the offset it jumped to (or for their rows), not for the
blocks on the way.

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

### `initScrolling`

```elm
initScrolling : String -> List SavedViews.SavedView -> Step id row
```

A list that scrolls instead of paging, called `id`, as `init` makes one: the table
scrolls over all the rows that match (`Table.serverScroll`) and asks for them in blocks
of 100 as the user scrolls. The step carries the requests of the first rows: answer
each with `got`. Use it for more rows than anyone pages through (a log, events,
millions of rows).

## View

Put the three parts where you want them: the saved views and the filter bar above the
table. Each takes the attributes of its component (`Table.columns`, `FilterBar.fields`,
`settings` ...) and adds the ones that this module owns: the rows, the total, the retry,
the match count, the saved views' current rule and query.

### `viewTable`

```elm
viewTable : (Msg row -> msg) -> List (Table.Attribute id row msg) -> State id row -> Html msg
```

The table. It gets `Table.server` and the rows (`Table.serverScroll` and the
blocks in a list that scrolls), the retry and refresh buttons, the count of filters
from the filter bar and the button that clears them; give it the rest (`Table.columns`,
`Table.rowId`, `Table.searchable` ...).

### `viewFilterBar`

```elm
viewFilterBar : (Msg row -> msg) -> List (FilterBar.Attribute r msg) -> State id row -> Html msg
```

The filter bar. It gets the match count, in the state of the rows (counting
while the first answer is on its way, the old count dimmed while a new one is,
a retry when it failed); give it `FilterBar.fields` and the rest. In a list that scrolls
the retry asks again for the blocks that failed, and while a server that does not count
has not shown where the rows end there is no count.

Give it `FilterBar.settings` too: the bar, its count line and its retry take their language
from there, and are English without it, whatever the settings of the table say.

    ServerList.viewFilterBar OrdersMsg
        [ FilterBar.fields (fields (Settings.locale model.settings))
        , FilterBar.settings model.settings
        ]
        model.orders

### `viewSavedViews`

```elm
viewSavedViews : (Msg row -> msg) -> List (SavedViews.Attribute msg) -> State id row -> Html msg
```

The saved views button. It gets the current rule, query and table layout, and the
page's parameters that views keep (`setViewParamNames`), which is what "Save current
view ..." saves; a view is compared with the rule, the query and those parameters.

## The request

### `Request`

```elm
type alias Request =
    { query : Table.Query
    , rule : Rule.Rule
    , params : List ( String, String )
    , offset : Int
    , limit : Int
    , ticket : Ticket
    }
```

What the server is asked: the table's query (the search, the sort, the page and the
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

### `Answer`

```elm
type alias Answer row = { rows : List row, total : Maybe Int }
```

What the server answers to a `Request`, in a list with pages and in one that
scrolls: the rows asked for (from `offset`, at most `limit`, in the order of the
query), and how many rows match in all: `Just n` from a server that counts, `Nothing`
from one that does not. Give it to `got`.

### `Ticket`

```elm
type Ticket  -- opaque: no constructors are exposed
```

Tells a request from the ones before it. You never make one: it is in the
`Request` and goes back with `got`.

## Other changes

Each returns a `Step` like `update`. Until the list has run a message with `update`
(normally its first answer), `setRule`, `setParams`, `applyView` and `fromQueryString`
always ask (again), and `mapTable` asks when it changes the query: so the application
can make the list with `init`, change it at once (a stored view, the address, a page
size) and follow only the last step. One exception keeps the address from looping:
`fromQueryString` given the address that its own last step asked for (the one the
application wrote after it) asks for nothing; see "The list in the address".

### `refresh`

```elm
refresh : State id row -> Step id row
```

Asks again with the same query: for a refresh button, a timer, a live event, a page
that is opened again, or after the application changed rows on the server (a bulk action).
It always asks. The rows on the screen stay while the
answer comes. A list that scrolls keeps its rows too: it asks for the blocks in view
again (and for the others when they scroll into view), drawn refreshing until their
answers come; a refresh that fails keeps them as old data with Try again.

### `clearFilters`

```elm
clearFilters : State id row -> Step id row
```

Takes away every filter: the chips of the filter bar, the column filters and the
search of the table. The page's own parameters (`setParams`) are the scope of the page,
not filters, and stay (a tab stays the tab); take them away with `setParams []`. The
table's own "Reset filters" button does the same; use this for a command or a shortcut
("Clear filters").

### `setRule`

```elm
setRule : Rule.Rule -> State id row -> Step id row
```

Puts a rule into the filter bar and asks from page 1, for a link from elsewhere
("the orders of this customer" on a dashboard) or a command. A rule that the filter bar
shows already asks for nothing.

    ServerList.setRule (Rule.allOf [ Rule.is "customer" customer.id ]) model.orders

It replaces the whole rule, the user's filter chips too. A control outside the table
(a status Select) owns one condition beside them: change that one in the rule the list
has, with `Rule.setConditionOn`, and set the result.

    ServerList.setRule
        (Rule.setConditionOn "status" (Maybe.map (Rule.is "status") selected) (ServerList.rule model.orders))
        model.orders

### `setViews`

```elm
setViews : List SavedViews.SavedView -> State id row -> Step id row
```

Replaces the saved views, for example when they came from the backend after the
list was made. When the views arrive for the first time, a view named before they came
(by `applyView`, or the `view` of an address given to `fromQueryString`) is applied; else
the default view is, if the user has not filtered or paged the list yet. A later list
(the echo of a store, another tab) only replaces the views, so the filters that are on
the screen stay. It replaces all of them: an answer from before the user's last change takes
that change away, and the next `save` stores the list without it ([Klar.Api](Klar.Api.md) shows
how to leave such an answer out).

### `applyView`

```elm
applyView : String -> State id row -> Step id row
```

Applies the view with this name as if the user had picked it: a link that names a
view (`#/orders?view=Open`) or the view the user had last time calls it. Before the views
came from the backend the name waits for them, and `setViews` applies it when they come
(ahead of the default view). A name that is not in the list changes nothing.

### `startSaveView`

```elm
startSaveView : State id row -> Step id row
```

Opens the saved views with the form for a new view open ("New saved view", from a
button or a shortcut). The form saves the current rule and query.

## The list in the address

A link to the list as the user sees it (`#/orders?view=Open&search=fjord&page=3`), and
Back and Forward that bring the list back: write the address after every step that asks,
and read it when the address changes.

    -- in `follow`, when the step has a request and the list's page is the one that is open
    Nav.replaceUrl key ("#/orders?" ++ ServerList.toQueryString step.state)

    -- every address that comes (a link, Back, your own replaceUrl): the part after the `?`
    UrlChanged url ->
        follow model (ServerList.fromQueryString (queryOf url) model.orders)

There is no guard to write: give `fromQueryString` every address that comes while the
page is open, the ones you wrote too (`Browser.application` and `AppShell` report your own `replaceUrl`), and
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

**A default sort.** A list that the server sorts by something (newest first) says so with
`setDefaultSort` on the state of `init`: the table shows that sort and the request sends
it, an address without `sort` means it, and `toQueryString` leaves it out, so the plain
address (`#/orders`) is the default list.

### `toQueryString`

```elm
toQueryString : State id row -> String
```

The list as the query of an address, without the `?`: the active view (`view`; before
the saved views came, the view named to wait for them),
the search, the sort (`sort=-total,customer`, a `-` for descending), the filter bar's
rule and the column filters (as JSON), the page (when it is not 1), the page size, and
last the page's own parameters (`setParams`). Every text is percent-encoded, so any name
or search is safe in a link.

    ServerList.toQueryString model.orders -- "view=Open&search=fjord&page=3&size=25&status=open"

The names, in the order they are written (a part that is empty or the default is left out,
except `size`, which is always there):

  - `view`: the name of the active saved view.
  - `search`: the search text. It is the only name read for the search: a hand-written
    `q=fjord` is not a search, it is ignored like any undeclared name (or kept as a page
    parameter if you declare `q` with `setParamNames`, which never renames the list's own
    names). Write links with `toQueryString`, or with `search=`.
  - `sort`: column ids joined by `,`, each with a leading `-` when descending; left out
    when the sort is the default sort (`setDefaultSort`), and empty (`sort=`) for no sort
    when there is a default sort.
  - `rule`: the filter bar's rule as JSON (`Rule.encode`).
  - `filters`: the column filters as a JSON list (the `filters` field of `Table.encodeQuery`).
  - `page`: the page number, only when it is not 1.
  - `size`: the page size.
  - then the page's own parameters (`setParamNames`, `setParams`), sorted by name.

These are the names of the address only. The request to your server is a separate
thing: send `request.query` (`Table.encodeQuery`) and `request.params` in whatever shape
your endpoint takes. Read an address back with `fromQueryString`, never by parsing these
names yourself.

### `fromQueryString`

```elm
fromQueryString : String -> State id row -> Step id row
```

Puts the list where an address says (the part after the `?`, as `toQueryString`
writes it) and asks when that is not what the list shows. A parameter that is missing
takes the value of an empty list (no search, the default sort of `setDefaultSort` or no
sort, no filters, page 1), except the page size, which stays (a size above 500 counts as
missing). An address with only `view=Name` applies that view; an address with
none of these parameters is "Reset": the default view, or no filters (both with the
default sort of `setDefaultSort`, when there is one). A parameter that
cannot be read counts as missing. The names declared with `setParamNames` are the page's
own parameters (`setParams`): a change of them goes back to page 1 and asks, like a new
rule. Every other parameter is ignored, without an error: the list reads only the names
`toQueryString` writes (`view`, `search`, `sort`, `rule`, `filters`, `page`, `size`), so a
search written `q=` instead of `search=` is dropped.

Give it every address that comes, with no comparison of your own: the address that
`toQueryString` wrote after following a step of `fromQueryString` asks for nothing, also
while that answer is on its way, and once the list has run a message, any address that
says what it shows asks for nothing (see "The list in the address"). A step whose
requests you drop is followed later with `refresh`.

    ServerList.fromQueryString "view=Open&page=2" model.orders

### `setDefaultSort`

```elm
setDefaultSort : List ( Table.ColumnId, Table.Direction ) -> State id row -> Step id row
```

The sort the list starts with and that an address without `sort` means (the
server's own order, newest first, as a column the user sees sorted). Give it once, to
the state of `init` before anything reads an address, and follow the step, or give
its state to `fromQueryString` and follow that step instead.

    -- in init
    (ServerList.init "orders" []).state
        |> ServerList.setDefaultSort [ ( Table.columnId "updated", Table.Descending ) ]
        |> .state
        |> ServerList.fromQueryString (Maybe.withDefault "" url.query)

The table shows the arrow and `request.query.sort` carries it. `toQueryString` leaves it
out (the plain address is the default list) and writes `sort=` when the user took every
sort away; `fromQueryString` reads a missing `sort` as this one, also in an address with
only `view=Name` or none of the list's parameters ("Reset"): the plain address is the
default list, and a view named there sorts by its own query, or by this sort when it has
no query. (A saved view picked in the list keeps the sort on the screen, as without a
default.) The list starts with no sort without it.

Once it is set, an old address or bookmark without `sort` means this sort, and a saved
view stored with no sort shows none (its address says `sort=`). When the sort on the
screen is the old default (as on the state of `init`), it becomes the new one, and the
step asks; a sort that the user chose stays. Call it before `fromQueryString`: called
after, it also replaces the "no sort" (`sort=`) that an address asked for.

## The page's own filters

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

**A quick filter that views keep**: name it with `setViewParamNames` as well, and a saved
view keeps it and sets it when applied, while the other parameters stay.

### `setParamNames`

```elm
setParamNames : List String -> State id row -> State id row
```

Declares the names of the page's own parameters (`setParams`), once, on the state of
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

### `setParams`

```elm
setParams : List ( String, String ) -> State id row -> Step id row
```

Sets the page's own filters, kept as plain parameters of the address and the request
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
leaves them as they are: parameters are for the scope of the page that stays the same
across its views (a tab, a period, an "Overdue only" switch). A parameter that is a filter
the user should save in a view (a quick filter, a status) is named with
`setViewParamNames` too; a filter the user should see as a chip is a condition of the rule
(`setRule` with `Rule.setConditionOn`).

The list given takes the place of all the parameters the list has. A control that sets one
of several says the others too, or keeps them from `params`:

    setParam : String -> String -> ServerList.State id row -> ServerList.Step id row
    setParam name value state =
        ServerList.setParams
            (( name, value ) :: List.filter (\( other, _ ) -> other /= name) (ServerList.params state))
            state

With no names declared, `setParams` keeps nothing and asks for nothing: when a control of
the page has no effect, look for the missing `setParamNames` first.

### `params`

```elm
params : State id row -> List ( String, String )
```

The page's own filters as `setParams` (or an address) gave them, sorted by name, with
no empty value. Read the controls from it:

    statusOf : ServerList.State id row -> String
    statusOf list =
        ServerList.params list
            |> List.filter (\( name, _ ) -> name == "status")
            |> List.map Tuple.second
            |> List.head
            |> Maybe.withDefault ""

### `setViewParamNames`

```elm
setViewParamNames : List String -> State id row -> State id row
```

Names the page's parameters (of `setParamNames`) that a saved view keeps, once, on the
state of `init`: a quick filter or a status kept as a parameter rather than in the rule.
"Save current view ..." saves their pairs with the rule and the query (in
`SavedView.params`), the active view is "modified" when they differ, and applying the view
sets them, also to none, while the other parameters (the scope of the page: a tab, a
customer) stay. A view saved without parameters (before this, or `SavedViews.savedView`
alone) leaves them all as they are. Without it (the default) views keep no parameters.
A name that is not declared with `setParamNames` is ignored. A pair of a view with a name
the list does not keep (from `SavedViews.withParams` or stored data) is ignored too: applying
does not set it and it never marks the view "modified". A default view that comes later
(`setViews`) does not replace a kept parameter the user already set, as it does not
replace a rule. A default view given to `init` sets its parameters once these names are
known, also on a list that never reads an address (in a drawer, on a dashboard).

    -- in init: the default view sets quick=late; an address may then say otherwise
    (ServerList.init "orders"
        [ SavedViews.savedView "Late" Rule.emptyGroup
            |> SavedViews.withParams [ ( "quick", "late" ) ]
            |> SavedViews.asDefault
        ]
    ).state
        |> ServerList.setParamNames [ "quick", "customer" ]
        |> ServerList.setViewParamNames [ "quick" ]
        |> ServerList.fromQueryString (Maybe.withDefault "" url.query)

An address with `view=Name` and none of the list's own names applies the view with its
parameters; an address that `toQueryString` wrote keeps the parameters it says.

## Rows added at the top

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

### `Attribute`

```elm
type Attribute  -- opaque: no constructors are exposed
```

An attribute of `viewNewRows`.

### `rowsAdded`

```elm
rowsAdded : Int -> State id row -> Step id row
```

Tells the list that `count` rows were added at the top on the server (a live tail).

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

### `showNewRows`

```elm
showNewRows : State id row -> Step id row
```

Shows the rows added at the top (`rowsAdded`), as the button of `viewNewRows` does:
a list that scrolls goes back to its first row and a list with pages to page 1, and asks
again. For a shortcut or a command; with no rows waiting it asks again from the top all
the same. Unlike the button it leaves focus where it is.

### `newRowCount`

```elm
newRowCount : State id row -> Int
```

How many rows were added at the top (`rowsAdded`) and are not shown yet: 0 when
none wait, and after they were shown or the query changed.

### `viewNewRows`

```elm
viewNewRows : (Msg row -> msg) -> List Attribute -> State id row -> Html msg
```

The rows added at the top (`rowsAdded`): a polite live region that announces them
("3 new rows"), always on the page, and, while rows wait, a small button "Show 3 new
rows" (`showNewRows`, then focus on the table). Put it above the table or in the
table's `toolbarActions`; it takes no room while nothing waits.

    ServerList.viewNewRows LogsMsg [ ServerList.settings model.settings ] model.logs

### `settings`

```elm
settings : Settings.Settings -> Attribute
```

The language of `viewNewRows`, from the application's settings (default English).

## Totals of all matching rows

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

**Other facts of an answer** (a search that stopped at a cap, the rows it scanned) ride
the same way, in a list with pages and in one that scrolls: decode them beside the
`Answer` with `Decode.map2`, as above, write them as text and give them to `setTotals`
with every answer. The list keeps those of the latest request only, so a note about an
older query never shows; read them with `totals`.

    -- the body of GET /api/events?offset=..&limit=..: { rows, total, capped, scanned }
    eventsDecoder : Decode.Decoder { answer : ServerList.Answer Event, facts : Dict String String }
    eventsDecoder =
        Decode.map2 (\answer facts -> { answer = answer, facts = facts })
            (Decode.map2 ServerList.Answer
                (Decode.field "rows" (Decode.list eventDecoder))
                (Decode.maybe (Decode.field "total" Decode.int))
            )
            (Decode.map2
                (\isCapped rowsScanned ->
                    Dict.fromList [ ( "capped", boolText isCapped ), ( "scanned", String.fromInt rowsScanned ) ]
                )
                (Decode.oneOf [ Decode.field "capped" Decode.bool, Decode.succeed False ])
                (Decode.oneOf [ Decode.field "scanned" Decode.int, Decode.succeed 0 ])
            )

    boolText : Bool -> String
    boolText yes =
        if yes then
            "true"

        else
            "false"

    GotEvents request (Ok body) ->
        follow model
            (ServerList.update (ServerList.got request (Ok body.answer))
                (ServerList.setTotals request body.facts model.events)
            )

    -- the note above the table
    capped : Bool
    capped =
        Dict.get "capped" (ServerList.totals model.events) == Just "true"

**A summary with a shape of its own** (totals per currency, a breakdown by status) rides
the same way, so it too is dropped with an answer to an older query: keep its JSON as
text under one name and decode it where you draw it. Do not keep it in your model from
every answer beside `got`: an answer that comes late would put the totals of an old
filter above the new rows.

    -- the body: { rows, total, totals: [ { currency, net, total, remaining } ] }
    invoicesDecoder : Decode.Decoder { answer : ServerList.Answer Invoice, totals : Dict String String }
    invoicesDecoder =
        Decode.map2 (\answer raw -> { answer = answer, totals = Dict.singleton "currencies" (Encode.encode 0 raw) })
            (Decode.map2 ServerList.Answer
                (Decode.field "rows" (Decode.list invoiceDecoder))
                (Decode.maybe (Decode.field "total" Decode.int))
            )
            (Decode.oneOf [ Decode.field "totals" Decode.value, Decode.succeed (Encode.list identity []) ])

    -- the line above the table: your own type, decoded from what the list kept
    currencyTotals : ServerList.State String Invoice -> List CurrencyTotal
    currencyTotals list =
        Dict.get "currencies" (ServerList.totals list)
            |> Maybe.andThen (Decode.decodeString (Decode.list currencyTotalDecoder) >> Result.toMaybe)
            |> Maybe.withDefault []

`Answer` stays `{ rows, total }`: everything else of an answer goes through `setTotals`.

### `setTotals`

```elm
setTotals : Request -> Dict String String -> State id row -> State id row
```

Gives the list the server's totals over all the rows that match the request (not
only the page or block it answers): sums, counts, a balance, as text keyed by names of
yours. They are kept when `request` is the latest of the list (an older one is
ignored, as its rows are) and stay until later ones replace them. Call it beside `got`
with the same request, for every answer that came, with an empty `Dict` when the
server sent no totals (they are taken away then); the order of the two does not matter.

    ServerList.setTotals request (Dict.fromList [ ( "amount", "12 450.00" ) ]) model.invoices

### `totals`

```elm
totals : State id row -> Dict String String
```

The totals the server sent last for the list (`setTotals`), empty before any. Show
them in a `Table.footer` or above the table (see "Totals of all matching rows").

## Reading the state

### `rows`

```elm
rows : State id row -> Remote.Remote (List row)
```

The page of rows, as a `Remote`: loading, failed, the rows, or the rows with the
note that they are old or being refreshed. Give it to the parts of the page that
show the rows too. In a list that scrolls the table keeps the rows itself, and this is
only the state of the list (loading, failed, refreshing, old): its rows are the latest
block that came, not the rows on the screen, so read the state, not the rows.

### `total`

```elm
total : State id row -> Maybe Int
```

How many rows match the query in all, from the last answer: `Nothing` before the
first, and while a server that does not count has not shown where the rows end (a
page or a block shorter than its `limit`). The filter bar shows no count then.

### `rule`

```elm
rule : State id row -> Rule.Rule
```

The rule of the filter bar as plain data.

### `query`

```elm
query : State id row -> Table.Query
```

The query of the table as plain data.

### `savedViews`

```elm
savedViews : State id row -> List SavedViews.SavedView
```

The saved views, in the order of the list.

### `activeView`

```elm
activeView : State id row -> Maybe SavedViews.SavedView
```

The view the user applied last, if it still exists. Keep its name with the views
to bring the user back to it next time (`applyView`).

## The table and the rows

### `table`

```elm
table : State id row -> Table.State id
```

The state of the table, to read what the module does not give (`Table.selection`,
`Table.density`).

### `mapTable`

```elm
mapTable : (Table.State id -> Table.State id) -> State id row -> Step id row
```

Changes the table with a function of `Table` and asks again when that changed the
query: the page size from a stored setting, the sort, the selection after a bulk
action, the density. A change that leaves the query alone (the density, the selection)
asks for nothing, also before the first answer: follow the step of `init` too. So it is
not a way to ask again: `Table.setPage 1` on page 1 sends nothing (use `refresh`, or
`setParams` for a filter of the page).

    ServerList.mapTable (Table.setPageSize 50) model.orders

    -- the search box, set from a link or a command
    ServerList.mapTable (Table.setSearch "fjord") model.orders

`init` starts with no sort (`request.query.sort` is `[]`, so the server's own order
applies). To start sorted, use `setDefaultSort`, not `mapTable`: the address keeps a
default sort, and an address without `sort` would take a mapped one away.

### `mapRows`

```elm
mapRows : (row -> row) -> State id row -> State id row
```

Changes the rows on the screen without asking the server: the row the user just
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

### `focus`

```elm
focus : State id row -> Cmd (Msg row)
```

Moves keyboard focus to the table. Use it when whatever had focus is gone: a bulk
action that removed the selected rows takes the bulk bar and its buttons with it.

    Cmd.map OrdersMsg (ServerList.focus model.orders)

## Selected rows

### `Target`

```elm
type Target id
    = Picked (List id)
    | Matching { query : Table.Query, rule : Rule.Rule, except : List id }
```

What the user selected, for a request the application fulfils: rows picked one by
one (they can be on several pages), or every row that matches the query and the rule
except the ones taken out. The table cannot list the second: your backend does it.

### `target`

```elm
target : Ids.Ids id -> State id row -> Maybe (Target id)
```

The selection as a `Target`, or `Nothing` when nothing is selected. Needs the
`Klar.Ids` of the row ids that the table was given with `rowId`.

    case ServerList.target Ids.string model.orders of
        Just (ServerList.Picked ids) ->
            packOrders ids

        Just (ServerList.Matching { query, rule, except }) ->
            packAllMatching query rule except

        Nothing ->
            ( model, Cmd.none )
