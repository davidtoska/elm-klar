module Page.Gallery.ServerLists exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: a list that lives on a server.

`Klar.ServerList` owns the table, the filter bar and the saved views of the orders below, the
page, the total and the ticket of each request. This page keeps the request (a function over
240 orders behind `Process.sleep`), the columns and the fields. The server can be slow, can
answer out of order (the first request is the slow one: type quickly and watch the last answer
win) and can fail. The request log under the table says which request left and which answer
came. A second card shows a list that scrolls (`ServerList.initScrolling`) over a million
events that a formula makes up, asked for in blocks of 100 as the user scrolls. A third card
shows a `RemoteView` whose "Try again" keeps keyboard focus, and a toast that is taken away
from `update` when the retry works.

-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as Api
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.Entity as Entity
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote(..))
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))
import Klar.Toast as Toast
import Process
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options
import Task
import Time



-- DATA


type alias Order =
    { id : String
    , customer : String
    , status : String
    , total : Float
    }


allOrders : List Order
allOrders =
    List.range 1 240
        |> List.map
            (\n ->
                { id = "SO-" ++ String.fromInt (1000 + n)
                , customer = pick [ "Aurora Logistics", "Fjord Foods", "Birch Hardware", "Cedar Supplies", "Delta Freight", "Evergreen Market" ] (n * 7)
                , status = pick [ "open", "packed", "shipped" ] (n * 5)
                , total = toFloat (modBy 37 (n * 13) * 45 + 20)
                }
            )


pick : List String -> Int -> String
pick items n =
    items |> List.drop (modBy (List.length items) n) |> List.head |> Maybe.withDefault ""


fields : List (Rule.Field Order)
fields =
    [ Rule.textField "customer" "Customer" .customer
    , Rule.choiceField "status" "Status" [ { value = "open", label = "Open" }, { value = "packed", label = "Packed" }, { value = "shipped", label = "Shipped" } ] .status
    , Rule.numberField "total" "Total" (.total >> Just)
    ]


initialViews : List SavedViews.SavedView
initialViews =
    [ SavedViews.savedView "Open orders" (Rule.allOf [ Rule.is "status" "open" ]) |> SavedViews.asDefault
    , SavedViews.savedView "Large orders" (Rule.allOf [ Rule.when "total" Rule.GreaterOrEqual [ "1000" ] ])
    , SavedViews.savedView "Shipped (team)" (Rule.allOf [ Rule.is "status" "shipped" ]) |> SavedViews.asShared
    ]


{-| The server: filter by the rule and the search text, sort, cut out one page.
-}
search : Date -> ServerList.Request -> ServerList.Answer Order
search today request =
    let
        needle =
            String.toLower request.query.search

        matching =
            allOrders
                |> List.filter (Rule.matches today fields request.rule)
                |> List.filter (\order -> String.contains needle (String.toLower (order.id ++ " " ++ order.customer)))
                |> sortBy request.query.sort
    in
    { rows = matching |> List.drop request.offset |> List.take request.limit
    , total = Just (List.length matching)
    }


sortBy : List ( Table.ColumnId, Table.Direction ) -> List Order -> List Order
sortBy levels orders =
    List.foldr (\( column, direction ) rows -> List.sortWith (compareOn column direction) rows) orders levels


compareOn : Table.ColumnId -> Table.Direction -> Order -> Order -> Basics.Order
compareOn column direction a b =
    let
        order =
            case Table.columnName column of
                "customer" ->
                    compare a.customer b.customer

                "status" ->
                    compare a.status b.status

                "total" ->
                    compare a.total b.total

                _ ->
                    compare a.id b.id
    in
    case ( direction, order ) of
        ( Table.Descending, LT ) ->
            GT

        ( Table.Descending, GT ) ->
            LT

        _ ->
            order


{-| A million events, made up by a formula instead of kept: the kind repeats every 5 events
and the level every 3, so whether an event matches a rule depends only on its place in a
cycle of 15, and the server can count and cut out a block without looking at every event.
-}
type alias Event =
    { id : String
    , seq : Int
    , kind : String
    , level : String
    }


eventCount : Int
eventCount =
    1000000


eventCycle : Int
eventCycle =
    15


eventAt : Int -> Event
eventAt n =
    { id = "EV-" ++ String.padLeft 7 '0' (String.fromInt (n + 1))
    , seq = n + 1
    , kind = pick [ "created", "paid", "packed", "shipped", "returned" ] n
    , level = pick [ "info", "warning", "error" ] n
    }


eventFields : List (Rule.Field Event)
eventFields =
    [ Rule.choiceField "kind" "Kind" (List.map (\kind -> { value = kind, label = kind }) [ "created", "paid", "packed", "shipped", "returned" ]) .kind
    , Rule.choiceField "level" "Level" (List.map (\level -> { value = level, label = level }) [ "info", "warning", "error" ]) .level
    ]


{-| The server of the events: the places in the cycle that the rule lets through, how many
events that is, and the events of one block, newest first when the sequence is sorted
descending.
-}
searchEvents : Date -> ServerList.Request -> ServerList.Answer Event
searchEvents today request =
    let
        keeps =
            Rule.matches today eventFields request.rule

        residues =
            List.range 0 (eventCycle - 1)
                |> List.filter (\r -> keeps (eventAt r))
                |> Array.fromList

        perCycle =
            Array.length residues

        total =
            Array.foldl (\r sum -> sum + max 0 ((eventCount - 1 - r) // eventCycle + 1)) 0 residues

        nth k =
            Array.get (modBy (max 1 perCycle) k) residues
                |> Maybe.map (\r -> eventAt ((k // max 1 perCycle) * eventCycle + r))

        descending =
            List.head request.query.sort == Just ( Table.columnId "seq", Table.Descending )
    in
    { rows =
        List.range request.offset (min total (request.offset + request.limit) - 1)
            |> List.filterMap
                (\k ->
                    nth
                        (if descending then
                            total - 1 - k

                         else
                            k
                        )
                )
    , total = Just total
    }



-- MODEL


type Speed
    = Fast
    | Slow
    | OutOfOrder


speeds : List ( String, Speed, String )
speeds =
    [ ( "fast", Fast, "Fast" ), ( "slow", Slow, "Slow (1.5 s)" ), ( "jumbled", OutOfOrder, "Out of order" ) ]


type alias Model =
    { orders : ServerList.State String Order
    , speed : Speed
    , failing : Bool
    , sent : Int
    , log : List String
    , exportNote : String
    , today : Date
    , zone : Time.Zone
    , supplier : Remote String
    , supplierFailing : Bool
    , toasts : Toast.State Msg
    , events : ServerList.State String Event
    , eventsFailing : Bool
    , blocksAsked : Int
    , eventsNote : String
    }


type Msg
    = OrdersMsg (ServerList.Msg Order)
    | SaveView
    | SpeedChosen String
    | FailingToggled Bool
    | GotAnswer Int ServerList.Request (Result Remote.Problem (ServerList.Answer Order))
    | ExportAll
    | ShipFirst
    | OpenAddress
    | GotZone Time.Zone
    | SupplierRetry
    | SupplierFailingToggled Bool
    | GotSupplier (Result Remote.Problem String) Time.Posix
    | ToastMsg Toast.Msg
    | EventsMsg (ServerList.Msg Event)
    | EventsFailingToggled Bool
    | GotEvents ServerList.Request (Result Remote.Problem (ServerList.Answer Event))
    | ExportEvents
    | NoOp


init : ( Model, Cmd Msg )
init =
    let
        step =
            ServerList.init "server-orders" initialViews

        eventsStep =
            ServerList.initScrolling "server-events" []

        model =
            { orders = step.state
            , speed = Fast
            , failing = False
            , sent = 0
            , log = []
            , exportNote = ""
            , today = Date.fromPosix Time.utc (Time.millisToPosix 0)
            , zone = Time.utc
            , supplier = Loading
            , supplierFailing = True
            , toasts = Toast.init "server-list-toasts"
            , events = eventsStep.state
            , eventsFailing = False
            , blocksAsked = 0
            , eventsNote = ""
            }
    in
    follow step model
        |> andThen (followEvents eventsStep)
        |> andThen (\m -> ( m, Cmd.batch [ Time.here |> Task.perform GotZone, loadSupplier m ] ))


andThen : (Model -> ( Model, Cmd Msg )) -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
andThen next ( model, cmd ) =
    let
        ( after, more ) =
            next model
    in
    ( after, Cmd.batch [ cmd, more ] )



-- UPDATE


update : Config.Config -> Msg -> Model -> ( Model, Cmd Msg )
update playground msg model =
    case msg of
        OrdersMsg m ->
            follow (ServerList.update m model.orders) model

        SaveView ->
            follow (ServerList.startSaveView model.orders) model

        SpeedChosen value ->
            ( { model | speed = speeds |> List.filter (\( name, _, _ ) -> name == value) |> List.head |> Maybe.map (\( _, speed, _ ) -> speed) |> Maybe.withDefault model.speed }, Cmd.none )

        FailingToggled on ->
            ( { model | failing = on }, Cmd.none )

        GotAnswer number request result ->
            follow (ServerList.update (ServerList.got request result) model.orders)
                { model | log = ("answer " ++ String.fromInt number ++ " arrived") :: model.log |> List.take 8 }

        ShipFirst ->
            -- the server accepted the change: show it at once, with no round trip
            ( { model | orders = ServerList.mapRows (shipFirst model.orders) model.orders }, Cmd.none )

        OpenAddress ->
            -- a link from elsewhere, or Back: the list goes where the address says
            follow (ServerList.fromQueryString "search=fjord&sort=-total&size=10" model.orders) model

        ExportAll ->
            ( { model | exportNote = describeTarget (ServerList.target Ids.string model.orders) }, Cmd.none )

        GotZone zone ->
            ( { model | zone = zone }, Cmd.none )

        SupplierRetry ->
            ( { model | supplier = Remote.refresh model.supplier }
            , Cmd.batch [ loadSupplier model, Klar.focus "supplier-body" NoOp ]
            )

        SupplierFailingToggled on ->
            ( { model | supplierFailing = on }, Cmd.none )

        GotSupplier result at ->
            let
                next =
                    { model | supplier = Remote.refreshWith model.supplier result at }
            in
            case result of
                Ok _ ->
                    -- the failure toast of an earlier try is stale now
                    ( { next | toasts = Toast.dismiss "supplier" model.toasts }, Cmd.none )

                Err problem ->
                    let
                        ( toasts, cmd ) =
                            Toast.push
                                (Options.klarToast playground
                                    (List.concat
                                        [ Config.keep playground "Toast" "tone" (Toast.tone Danger)
                                        , Config.keep playground "Toast" "key" (Toast.key "supplier")
                                        , Config.keep playground "Toast" "title" (Toast.title "Could not load the supplier")
                                        , Config.keep playground "Toast" "message" (Toast.message (Remote.title Klar.Locale.default problem))
                                        ]
                                    )
                                )
                                model.toasts
                    in
                    ( { next | toasts = toasts }, Cmd.map ToastMsg cmd )

        ToastMsg m ->
            let
                ( toasts, cmd ) =
                    Toast.update m model.toasts
            in
            ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )

        EventsMsg m ->
            followEvents (ServerList.update m model.events) model

        EventsFailingToggled on ->
            ( { model | eventsFailing = on }, Cmd.none )

        GotEvents request result ->
            followEvents (ServerList.update (ServerList.got request result) model.events) model

        ExportEvents ->
            ( { model | eventsNote = describeTarget (ServerList.target Ids.string model.events) }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| What the list says, as commands: its own, the request for the server, and the saved views
to store (nothing is stored on this page).
-}
follow : ServerList.Step String Order -> Model -> ( Model, Cmd Msg )
follow step model =
    case step.requests of
        request :: _ ->
            -- a list with pages asks one page at a time
            let
                number =
                    model.sent + 1
            in
            ( { model
                | orders = step.state
                , sent = number
                , log = ("request " ++ String.fromInt number ++ ": page " ++ String.fromInt request.query.page ++ ", search \"" ++ request.query.search ++ "\", " ++ String.fromInt (Rule.conditionCount request.rule) ++ " filters") :: model.log |> List.take 8
              }
            , Cmd.batch [ Cmd.map OrdersMsg step.cmd, answer model number request ]
            )

        [] ->
            ( { model | orders = step.state }, Cmd.map OrdersMsg step.cmd )


{-| The same for the events, which scroll: every block asked is a request of its own.
-}
followEvents : ServerList.Step String Event -> Model -> ( Model, Cmd Msg )
followEvents step model =
    ( { model | events = step.state, blocksAsked = model.blocksAsked + List.length step.requests }
    , Cmd.batch (Cmd.map EventsMsg step.cmd :: List.map (answerBlock model) step.requests)
    )


{-| The backend call for a block of events: wait, then answer or fail.
-}
answerBlock : Model -> ServerList.Request -> Cmd Msg
answerBlock model request =
    Process.sleep 300
        |> Task.perform
            (\_ ->
                GotEvents request
                    (if model.eventsFailing then
                        Err (Remote.problem Remote.server)

                     else
                        Ok (searchEvents model.today request)
                    )
            )


{-| The backend call: wait, then answer or fail. In an application this is an HTTP request.
-}
answer : Model -> Int -> ServerList.Request -> Cmd Msg
answer model number request =
    let
        delay =
            case model.speed of
                Fast ->
                    250

                Slow ->
                    1500

                OutOfOrder ->
                    -- every second request is the slow one, so answers cross
                    if modBy 2 number == 1 then
                        1800

                    else
                        200

        result =
            if model.failing then
                Err (Remote.problem Remote.server)

            else
                Ok (search model.today request)
    in
    Process.sleep (toFloat delay)
        |> Task.perform (\_ -> GotAnswer number request result)


loadSupplier : Model -> Cmd Msg
loadSupplier model =
    Process.sleep 700
        |> Task.andThen (\_ -> Time.now)
        |> Task.perform
            (\at ->
                GotSupplier
                    (if model.supplierFailing then
                        Err (Remote.problem Remote.network)

                     else
                        Ok "Fjord Foods"
                    )
                    at
            )


describeTarget : Maybe (ServerList.Target String) -> String
describeTarget target =
    case target of
        Nothing ->
            "Nothing is selected."

        Just (ServerList.Picked ids) ->
            "Export request: these " ++ String.fromInt (List.length ids) ++ " orders: " ++ String.join ", " ids

        Just (ServerList.Matching { query, rule, except }) ->
            "Export request: all matching (search \"" ++ query.search ++ "\", " ++ String.fromInt (Rule.conditionCount rule) ++ " filters), except " ++ String.fromInt (List.length except) ++ " orders"


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- VIEW


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.overlayHost
        { attributes = []
        , page =
            [ Doc.configuredPage playground
                { title = "Server lists"
                , description = "A table, a filter bar and saved views over rows that live on a server, with no glue in the application: Klar.ServerList compares the query, goes back to page 1, tickets the requests and drops late answers. Make the server slow, jumble the answers or let it fail."
                }
                [ Doc.configuredSection playground [] "An inbox" "" [ inbox playground locale model ]
                , Doc.configuredSection playground
                    []
                    "States of a list with pages"
                    "The list shows what the server answered: the error with Try again when the request failed, a message when nothing matches, and the rows that were loaded, with the time and Try again, when a refresh failed. Each list below is given those answers once, with no backend."
                    [ Doc.configuredExample playground
                        []
                        { title = "Loading"
                        , description = Just "The first request is on its way: the table draws skeleton rows until the page comes."
                        , code = Just "ServerList.init \"orders\" []"
                        }
                        (stateList locale "state-loading" Nothing [])
                    , Doc.configuredExample playground
                        []
                        { title = "Refreshing"
                        , description = Just "ServerList.refresh keeps the rows on the screen, dimmed and busy, while a new copy is on its way."
                        , code = Just "ServerList.refresh model.orders"
                        }
                        (stateList locale "state-refreshing" Nothing (List.take 5 allOrders))
                    , Doc.configuredExample playground
                        []
                        { title = "Failed"
                        , description = Just "The first request failed: ServerList.got with an Err draws the error and Try again, which sends a refresh."
                        , code = Just "ServerList.update (ServerList.got request (Err (Remote.problem Remote.server))) model.orders"
                        }
                        (stateList locale "state-failed" (Just (Err (Remote.problem Remote.server))) [])
                    , Doc.configuredExample playground
                        []
                        { title = "Empty"
                        , description = Just "The server found no rows: a page with no rows and a total of 0 says that nothing matches."
                        , code = Just "ServerList.got request (Ok { rows = [], total = Just 0 })"
                        }
                        (stateList locale "state-empty" (Just (Ok { rows = [], total = Just 0 })) [])
                    , Doc.configuredExample playground
                        []
                        { title = "Old data"
                        , description = Just "A refresh failed after the rows had come: they stay on screen as old data, with Try again."
                        , code = Just "-- rows came, then ServerList.refresh, then:\nServerList.got request (Err (Remote.problem Remote.network))"
                        }
                        (stateList locale "state-old" (Just (Err (Remote.problem Remote.network))) (List.take 5 allOrders))
                    ]
                , Doc.configuredSection playground
                    []
                    "A million events that scroll"
                    "ServerList.initScrolling: no pages; the table asks for blocks of 100 rows where scrolling comes to rest, shows skeleton rows until they come, and starts over when the rule or the sort changes."
                    [ eventLog playground locale model ]
                , Doc.configuredSection playground [] "A page that is one RemoteView" "" [ supplier playground locale model ]
                , Doc.configuredSection playground
                    [ "Api" ]
                    "Fullstack API contract (Klar.Api)"
                    "Decodes klar-go Problem responses into Klar.Remote, maps 422 field maps into Klar.Form.Submission, extracts 409 current records for ConflictResolver, manages monotone Idempotency-Key values and builds list URLs from Table.Query and ServerList.Request."
                    [ Doc.configuredExample playground
                        [ "Api" ]
                        { title = "Problem decoding and list URLs"
                        , description = Just "Pure contract helpers turn HTTP status codes, JSON error payloads and Table.Query values into Klar types."
                        , code = Just """let
    problem =
        Api.problemFromStatus 422 \"\"\"{"code":"validation","message":"Some fields need attention.","fields":{"email":"Invalid email."}}\"\"\"

    errors =
        Api.fieldErrors problem
in
Api.listUrl "/orders" query"""
                        }
                        (apiContractPreview locale)
                    ]
                , Doc.configuredSection playground
                    [ "Entity" ]
                    "Composable entities (Klar.Entity)"
                    "Single-source-of-truth field descriptors for klar.Entity[T] envelopes ({ meta, fields }): derive JSON decoders, read-only-aware write encoders, localized Table columns and Go-to-Elm contract metadata without a code generator."
                    [ Doc.configuredExample playground
                        [ "Entity" ]
                        { title = "Entity envelope and contract metadata"
                        , description = Just "Define each field once and project it into decoders, encoders, table columns and contract JSON."
                        , code = Just """nameField =
    Entity.text "name" .name
        |> Entity.label { en = "Name", nb = "Navn" }
        |> Entity.required
        |> Entity.maxLength 120
        |> Entity.sortable"""
                        }
                        (entityContractPreview locale)
                    ]
                ]
            ]
        , overlays = [ Toast.view ToastMsg (Options.klarToast playground (List.concat [ Config.keep playground "Toast" "settings" (Toast.settings (Settings.withLocale locale Settings.default)) ])) model.toasts ]
        }


inbox : Config.Config -> Locale -> Model -> Html Msg
inbox playground locale model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
        [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
            [ SegmentedControl.view
                (Options.klarSegmentedControl playground
                    (List.concat
                        [ Config.keep playground "SegmentedControl" "label" (SegmentedControl.label "Speed of the server")
                        , Config.keep playground "SegmentedControl" "labelHidden" SegmentedControl.labelHidden
                        , Config.keep playground "SegmentedControl" "options" (SegmentedControl.options (List.map (\( name, _, text ) -> SegmentedControl.option name text) speeds))
                        , Config.keep playground "SegmentedControl" "selected" (SegmentedControl.selected (speeds |> List.filter (\( _, speed, _ ) -> speed == model.speed) |> List.head |> Maybe.map (\( name, _, _ ) -> name) |> Maybe.withDefault "fast"))
                        , Config.keep playground "SegmentedControl" "onChange" (SegmentedControl.onChange SpeedChosen)
                        ]
                    )
                )
            , Switch.view (Options.klarSwitch playground (List.concat [ Config.keep playground "Switch" "label" (Switch.label "The server fails"), Config.keep playground "Switch" "checked" (Switch.checked model.failing), Config.keep playground "Switch" "onCheck" (Switch.onCheck FailingToggled) ]))
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "onClick" (Button.onClick SaveView) ])) "Save view ..."
            ]
        , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "alignStart" Layout.alignStart ]))
            [ ServerList.viewSavedViews OrdersMsg (Options.klarSavedViews playground (List.concat [ Config.keep playground "SavedViews" "settings" (SavedViews.settings (Settings.withLocale locale Settings.default)) ])) model.orders
            , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "grow" Layout.grow ]))
                [ ServerList.viewFilterBar OrdersMsg
                    (Options.klarFilterBar playground
                        (List.concat
                            [ Config.keep playground "FilterBar" "fields" (FilterBar.fields fields)
                            , Config.keep playground "FilterBar" "totalCount" (FilterBar.totalCount (List.length allOrders))
                            , Config.keep playground "FilterBar" "settings" (FilterBar.settings (Settings.default |> Settings.withLocale locale |> Settings.withZone Time.utc |> Settings.withNow (Date.toPosix Time.utc model.today)))
                            ]
                        )
                    )
                    model.orders
                ]
            ]
        , ServerList.viewNewRows OrdersMsg (Options.klarServerList playground (List.concat [ Config.keep playground "ServerList" "settings" (ServerList.settings (Settings.withLocale locale Settings.default)) ])) model.orders
        , ServerList.viewTable OrdersMsg
            (Options.klarTable playground
                (List.concat
                    [ Config.keep playground
                        "Table"
                        "columns"
                        (Table.columns
                            [ Table.text (Table.columnId "id") "Order" .id [ Table.pinned ]
                            , Table.text (Table.columnId "customer") "Customer" .customer []
                            , Table.status (Table.columnId "status") "Status" (\order -> ( statusTone order.status, order.status )) []
                            , Table.float (Table.columnId "total") "Total" 2 .total []
                            ]
                        )
                    , Config.keep playground "Table" "rowId" (Table.rowId Ids.string .id)
                    , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Orders")
                    , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale (Settings.withZone model.zone Settings.default)))
                    , Config.keep playground "Table" "searchable" Table.searchable
                    , Config.keep playground "Table" "selectable" Table.selectable
                    , Config.keep playground "Table" "bulkActions" (Table.bulkActions [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "icon" (Button.icon Icon.download), Config.keep playground "Button" "onClick" (Button.onClick ExportAll) ])) "Export all selected ..." ])
                    , Config.keep playground "Table" "exportCsv" (Table.exportCsv "orders.csv")
                    , Config.keep playground "Table" "pageSizes" (Table.pageSizes [ 10, 25, 50 ])
                    ]
                )
            )
            model.orders
        , if model.exportNote == "" then
            Html.text ""

          else
            Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Info), Config.keep playground "Alert" "title" (Alert.title "A request for your backend") ])) model.exportNote
        , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
            [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick ShipFirst) ])) "Ship the first order (mapRows)"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "secondary" Button.secondary, Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick OpenAddress) ])) "Open an address (fromQueryString)"
            ]
        , Text.secondary ("The address of the list (toQueryString): #/orders?" ++ ServerList.toQueryString model.orders)
        , Html.pre [ Attr.id "server-log", Attr.style "font-size" "12px", Attr.style "margin" "0" ] [ Html.text (String.join "\n" (List.reverse model.log)) ]
        ]


{-| A list that was given its answers at once. With no rows it is the first answer; with
rows, they came first and the answer is that of a refresh.
-}
stateList : Locale -> String -> Maybe (Result Remote.Problem (ServerList.Answer Order)) -> List Order -> Html Msg
stateList locale id maybeResult loaded =
    let
        reply answered step =
            case step.requests of
                request :: _ ->
                    ServerList.update (ServerList.got request answered) step.state

                [] ->
                    step

        first =
            ServerList.init id []

        -- with no answer, the last request is still on its way
        settled =
            case maybeResult of
                Nothing ->
                    if List.isEmpty loaded then
                        first

                    else
                        ServerList.refresh (reply (Ok { rows = loaded, total = Just (List.length loaded) }) first).state

                Just result ->
                    if List.isEmpty loaded then
                        reply result first

                    else
                        reply result
                            (ServerList.refresh (reply (Ok { rows = loaded, total = Just (List.length loaded) }) first).state)
    in
    ServerList.viewTable (\_ -> NoOp)
        [ Table.columns
            [ Table.text (Table.columnId "id") "Order" .id []
            , Table.text (Table.columnId "customer") "Customer" .customer []
            , Table.float (Table.columnId "total") "Total" 2 .total []
            ]
        , Table.rowId Ids.string .id
        , Table.ariaLabel ("Orders, " ++ id)
        , Table.settings (Settings.withLocale locale Settings.default)
        ]
        settled.state


eventLog : Config.Config -> Locale -> Model -> Html Msg
eventLog playground locale model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
        [ Switch.view (Options.klarSwitch playground (List.concat [ Config.keep playground "Switch" "label" (Switch.label "The event server fails"), Config.keep playground "Switch" "checked" (Switch.checked model.eventsFailing), Config.keep playground "Switch" "onCheck" (Switch.onCheck EventsFailingToggled) ]))
        , ServerList.viewFilterBar EventsMsg
            (Options.klarFilterBar playground
                (List.concat
                    [ Config.keep playground "FilterBar" "fields" (FilterBar.fields eventFields)
                    , Config.keep playground "FilterBar" "totalCount" (FilterBar.totalCount eventCount)
                    , Config.keep playground "FilterBar" "settings" (FilterBar.settings (Settings.default |> Settings.withLocale locale |> Settings.withZone Time.utc |> Settings.withNow (Date.toPosix Time.utc model.today)))
                    ]
                )
            )
            model.events
        , ServerList.viewTable EventsMsg
            (Options.klarTable playground
                (List.concat
                    [ Config.keep playground
                        "Table"
                        "columns"
                        (Table.columns
                            [ Table.text (Table.columnId "id") "Event" .id [ Table.unsortable ]
                            , Table.int (Table.columnId "seq") "Sequence" .seq []
                            , Table.text (Table.columnId "kind") "Kind" .kind [ Table.unsortable ]
                            , Table.text (Table.columnId "level") "Level" .level [ Table.unsortable ]
                            ]
                        )
                    , Config.keep playground "Table" "rowId" (Table.rowId Ids.string .id)
                    , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Events")
                    , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale (Settings.withZone model.zone Settings.default)))
                    , Config.keep playground "Table" "selectable" Table.selectable
                    , Config.keep playground "Table" "bulkActions" (Table.bulkActions [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "icon" (Button.icon Icon.download), Config.keep playground "Button" "onClick" (Button.onClick ExportEvents) ])) "Export all selected ..." ])
                    ]
                )
            )
            model.events
        , if model.eventsNote == "" then
            Html.text ""

          else
            Options.alertView playground (Options.klarAlert playground (List.concat [ Config.keep playground "Alert" "tone" (Alert.tone Info), Config.keep playground "Alert" "title" (Alert.title "A request for your backend") ])) model.eventsNote
        , Text.secondary ("Blocks asked so far: " ++ String.fromInt model.blocksAsked)
        ]


{-| The first order on the page, shipped.
-}
shipFirst : ServerList.State String Order -> Order -> Order
shipFirst orders order =
    if Just order.id == (ServerList.rows orders |> Remote.toMaybe |> Maybe.andThen List.head |> Maybe.map .id) then
        { order | status = "shipped" }

    else
        order


statusTone : String -> Tone
statusTone status =
    case status of
        "open" ->
            Warning

        "shipped" ->
            Success

        _ ->
            Info


supplier : Config.Config -> Locale -> Model -> Html Msg
supplier playground locale model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
        [ Switch.view (Options.klarSwitch playground (List.concat [ Config.keep playground "Switch" "label" (Switch.label "The supplier request fails"), Config.keep playground "Switch" "checked" (Switch.checked model.supplierFailing), Config.keep playground "Switch" "onCheck" (Switch.onCheck SupplierFailingToggled) ]))
        , Card.view (Options.klarCard playground (List.concat [ Config.keep playground "Card" "title" (Card.title "Supplier"), Config.keep playground "Card" "headingLevel" (Card.headingLevel 3) ]))
            (RemoteView.view
                (Options.klarRemoteView playground
                    (List.concat
                        [ Config.keep playground "RemoteView" "id" (RemoteView.id "supplier-body")
                        , Config.keep playground "RemoteView" "onRetry" (RemoteView.onRetry SupplierRetry)
                        , Config.keep playground "RemoteView" "loadingLabel" (RemoteView.loadingLabel "Loading supplier")
                        , Config.keep playground "RemoteView" "settings" (RemoteView.settings (Settings.withLocale locale (Settings.withZone model.zone Settings.default)))
                        ]
                    )
                )
                model.supplier
                (\name -> [ Text.paragraph name ])
            )
        ]


apiContractPreview : Locale -> Html Msg
apiContractPreview _ =
    let
        problem =
            Api.problemFromStatus 422 """{"code":"validation","message":"Some fields need attention.","fields":{"email":"Invalid email address."}}"""

        fieldProblems =
            Api.fieldErrors problem

        url =
            Api.listUrl "/orders"
                { search = "fjord"
                , filters = []
                , sort = [ ( Table.columnId "customer", Table.Ascending ) ]
                , page = 1
                , pageSize = 25
                }
    in
    Layout.stack [ Layout.gap 2 ]
        [ Text.mono ("GET " ++ url)
        , Text.secondary ("Decoded 422 field errors: " ++ String.join ", " (List.map (\p -> p.field ++ ": " ++ p.message) fieldProblems))
        ]


entityContractPreview : Locale -> Html Msg
entityContractPreview _ =
    let
        nameField =
            Entity.text "name" .name
                |> Entity.label { en = "Name", nb = "Navn" }
                |> Entity.required
                |> Entity.maxLength 120
                |> Entity.sortable

        contractJson =
            Entity.encodeContract "customers" [ Entity.contract nameField ]
                |> Encode.encode 2
    in
    Layout.stack [ Layout.gap 2 ]
        [ Text.mono contractJson
        ]
