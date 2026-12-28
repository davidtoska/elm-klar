module Page.Gallery.Tables.ServerScroll exposing (Model, Msg, init, update, view)

{-| Gallery section: a table over a million rows that scrolls and asks a
simulated server for blocks of rows. The server is a function of the row index
behind `Process.sleep`, so the audit events are never kept in memory.
-}

import Array exposing (Array)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Text as Text
import Process
import Set exposing (Set)
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options
import Task



-- THE SERVER


type alias Event =
    { id : String
    , time : String
    , user : String
    , action : String
    , object : String
    , result : String
    }


rowCount : Int
rowCount =
    1000000


blockSize : Int
blockSize =
    100


{-| Event `i` is made from its index alone; the time grows with the index (27
seconds apart, so the log covers most of 2026).
-}
event : Int -> Event
event i =
    { id = "EV-" ++ String.fromInt (100000 + i)
    , time = timeText (i * 27)
    , user = pick users (i * 7 + i // 13)
    , action = pick actions (i * 5 + i // 11)
    , object = pick objects (i * 3 + i // 7) ++ " " ++ String.fromInt (1000 + modBy 9000 (i * 7919))
    , result = pick results (i // 3 + i * 11 // 17)
    }


pick : Array String -> Int -> String
pick choices seed =
    Array.get (modBy (Array.length choices) seed) choices |> Maybe.withDefault ""


users : Array String
users =
    Array.fromList [ "anna.berg", "bo.chen", "carla.diaz", "dev.patel", "eva.lund", "farid.noor", "grete.holm", "hugo.silva" ]


actions : Array String
actions =
    Array.fromList [ "login", "logout", "view", "update", "export", "approve", "delete", "invite" ]


objects : Array String
objects =
    Array.fromList [ "Order", "Customer", "Invoice", "Product", "Warehouse", "Report" ]


results : Array String
results =
    Array.fromList [ "Success", "Success", "Success", "Denied", "Failed" ]


timeText : Int -> String
timeText seconds =
    let
        ( month, day ) =
            monthAndDay (seconds // 86400) 1 [ 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 ]

        clock =
            modBy 86400 seconds
    in
    "2026-" ++ pad month ++ "-" ++ pad day ++ " " ++ pad (clock // 3600) ++ ":" ++ pad (modBy 60 (clock // 60)) ++ ":" ++ pad (modBy 60 clock)


monthAndDay : Int -> Int -> List Int -> ( Int, Int )
monthAndDay days month lengths =
    case lengths of
        length :: rest ->
            if days < length || List.isEmpty rest then
                ( month, days + 1 )

            else
                monthAndDay (days - length) (month + 1) rest

        [] ->
            ( month, days + 1 )


pad : Int -> String
pad n =
    String.padLeft 2 '0' (String.fromInt n)


{-| What a real backend does with a block request: search (each word in one
of the text fields), sort by time, and cut out the block. One pass counts the
matches and collects the rows of the block.
-}
serve : Table.BlockRequest -> { rows : List Event, total : Int }
serve request =
    let
        descending =
            List.any (\( column, direction ) -> Table.columnName column == "time" && direction == Table.Descending) request.query.sort

        words =
            String.toLower request.query.search |> String.words

        matches i =
            List.isEmpty words || matchesAll words (event i)

        rowAt k =
            if descending then
                rowCount - 1 - k

            else
                k
    in
    if List.isEmpty words then
        { rows = List.range request.offset (min rowCount (request.offset + request.limit) - 1) |> List.map (rowAt >> event)
        , total = rowCount
        }

    else
        scan matches rowAt request 0 0 []


scan : (Int -> Bool) -> (Int -> Int) -> Table.BlockRequest -> Int -> Int -> List Event -> { rows : List Event, total : Int }
scan matches rowAt request k count found =
    if k >= rowCount then
        { rows = List.reverse found, total = count }

    else if matches (rowAt k) then
        scan matches
            rowAt
            request
            (k + 1)
            (count + 1)
            (if count >= request.offset && count < request.offset + request.limit then
                event (rowAt k) :: found

             else
                found
            )

    else
        scan matches rowAt request (k + 1) count found


matchesAll : List String -> Event -> Bool
matchesAll words e =
    let
        haystack =
            String.toLower (String.join " " [ e.id, e.user, e.action, e.object, e.result ])
    in
    List.all (\word -> String.contains word haystack) words


{-| The delay of the answer, between 250 and 600 ms, by the offset.
-}
delay : Int -> Float
delay offset =
    toFloat (250 + modBy 351 (offset // blockSize * 97))


{-| Blocks that start at a multiple of 7 blocks (not the first) fail once.
-}
failsFirstTime : Int -> Bool
failsFirstTime offset =
    offset > 0 && modBy 7 (offset // blockSize) == 0



-- MODEL


type alias Model =
    { table : Table.State String
    , blocks : Table.Blocks Event
    , serverCounts : Bool
    , failed : Set Int
    , down : Bool
    }


init : ( Model, Cmd Msg )
init =
    ask
        { table = Table.init "audit-events"
        , blocks = Table.emptyBlocks { blockSize = blockSize }
        , serverCounts = True
        , failed = Set.empty
        , down = False
        }


type Msg
    = TableMsg Table.Msg
    | Answer Table.BlockRequest
    | Retry
    | Reload
    | ServerCountsToggled Bool
    | DownToggled Bool


{-| Ask for the blocks the table wants, at the start and after every change.
-}
ask : Model -> ( Model, Cmd Msg )
ask model =
    let
        ( blocks, requests ) =
            Table.blockRequests model.table model.blocks
    in
    ( { model | blocks = blocks }, Cmd.batch (List.map fetchBlock requests) )


fetchBlock : Table.BlockRequest -> Cmd Msg
fetchBlock request =
    Process.sleep (delay request.offset) |> Task.perform (\_ -> Answer request)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, tableCmd ) =
                    Table.update inner model.table

                ( next, requests ) =
                    ask { model | table = table }
            in
            ( next, Cmd.batch [ Cmd.map TableMsg tableCmd, requests ] )

        Answer request ->
            if model.down then
                ask { model | blocks = Table.gotBlock request (Err (Remote.problem Remote.server |> Remote.withCode "HTTP 503")) model.blocks }

            else if failsFirstTime request.offset && not (Set.member request.offset model.failed) then
                ask
                    { model
                        | failed = Set.insert request.offset model.failed
                        , blocks = Table.gotBlock request (Err (Remote.problem Remote.server |> Remote.withCode "HTTP 503")) model.blocks
                    }

            else
                let
                    served =
                        serve request
                in
                ask
                    { model
                        | blocks =
                            Table.gotBlock request
                                (Ok
                                    { rows = served.rows
                                    , total =
                                        if model.serverCounts then
                                            Just served.total

                                        else
                                            Nothing
                                    }
                                )
                                model.blocks
                    }

        Retry ->
            ask { model | blocks = Table.retryBlocks model.blocks }

        Reload ->
            ask { model | blocks = Table.refreshBlocks model.blocks, failed = Set.empty }

        ServerCountsToggled value ->
            ( { model | serverCounts = value }, Cmd.none )

        DownToggled value ->
            ( { model | down = value }, Cmd.none )



-- VIEW


eventIds : Ids String
eventIds =
    Ids.string


columns : List (Table.Column Event msg)
columns =
    [ Table.text (Table.columnId "id") "Event" .id [ Table.width 120, Table.unsortable ]
    , Table.text (Table.columnId "time") "Time" .time [ Table.width 180 ]
    , Table.text (Table.columnId "user") "User" .user [ Table.width 140, Table.unsortable ]
    , Table.text (Table.columnId "action") "Action" .action [ Table.width 110, Table.unsortable ]
    , Table.text (Table.columnId "object") "Object" .object [ Table.unsortable ]
    , Table.text (Table.columnId "result") "Result" .result [ Table.width 110, Table.unsortable ]
    ]


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.configuredSection playground
        [ "Table" ]
        "Server rows as you scroll"
        "Table.serverScroll shows a million rows without pages: the table scrolls, draws skeleton rows for the rows that have not arrived and asks for a block of 100 rows where scrolling comes to rest. Here the server is a function of the row index that answers after 250 to 600 ms. Search and sort by time start over; every seventh block fails once, so you can try “Try again”. With “Server counts rows” off the server gives no total and the texts say “at least”."
        [ Doc.configuredExample playground
            [ "Table" ]
            { title = "Audit events"
            , description = Just "1,000,000 events. Drag the scroll bar far down, search for “denied export” or sort by time. Reload asks for every block again. The states, per block: loading is the skeleton rows until the block arrives (Reload, or scroll far); failed is a row with Try again (every seventh block once, or all of them with “The server is down”); empty is a search with no match (try “zzzz”); data is the rows. Refreshing is Reload: the rows stay, dimmed, until their answers come; old is a Reload that fails, which keeps the rows with Try again."
            , code = Just serverScrollCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3), Config.keep playground "Layout" "alignCenter" Layout.alignCenter, Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "Server counts rows")
                                , Config.keep playground "Switch" "hint" (Switch.hint "Applies to the next answers: press Reload.")
                                , Config.keep playground "Switch" "checked" (Switch.checked model.serverCounts)
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck ServerCountsToggled)
                                ]
                            )
                        )
                    , Switch.view
                        (Options.klarSwitch playground
                            (List.concat
                                [ Config.keep playground "Switch" "label" (Switch.label "The server is down")
                                , Config.keep playground "Switch" "hint" (Switch.hint "Every block fails, and Try again fails too, until you turn this off.")
                                , Config.keep playground "Switch" "checked" (Switch.checked model.down)
                                , Config.keep playground "Switch" "onCheck" (Switch.onCheck DownToggled)
                                ]
                            )
                        )
                    , Options.buttonView playground
                        (Options.klarButton playground
                            (List.concat
                                [ Config.keep playground "Button" "small" Button.small
                                , Config.keep playground "Button" "icon" (Button.icon Icon.refresh)
                                , Config.keep playground "Button" "onClick" (Button.onClick Reload)
                                ]
                            )
                        )
                        "Reload"
                    ]
                , Text.caption (statusText locale model)
                , Table.view TableMsg
                    (Options.klarTable playground
                        (List.concat
                            [ Config.keep playground "Table" "columns" (Table.columns columns)
                            , Config.keep playground "Table" "serverScroll" (Table.serverScroll model.blocks)
                            , Config.keep playground "Table" "rowId" (Table.rowId eventIds .id)
                            , Config.keep playground "Table" "searchable" Table.searchable
                            , Config.keep playground "Table" "selectable" Table.selectable
                            , Config.keep playground "Table" "onRetry" (Table.onRetry Retry)
                            , Config.keep playground "Table" "ariaLabel" (Table.ariaLabel "Audit events")
                            , Config.keep playground "Table" "settings" (Table.settings (Settings.withLocale locale Settings.default))
                            ]
                        )
                    )
                    model.table
                ]
            )
        ]


statusText : Locale -> Model -> String
statusText locale model =
    let
        total =
            Table.blocksTotal model.blocks
    in
    "Total: "
        ++ (case total of
                Just n ->
                    Format.int locale n

                Nothing ->
                    "not known yet"
           )
        ++ " · Selected: "
        ++ Format.int locale (Table.selectedCount (Maybe.withDefault 0 total) model.table)


serverScrollCode : String
serverScrollCode =
    """-- model: table : Table.State String, rows : Table.Blocks Event
init =
    let
        table =
            Table.init "events"

        ( rows, requests ) =
            Table.blockRequests table (Table.emptyBlocks { blockSize = 100 })
    in
    ( { table = table, rows = rows }, Cmd.batch (List.map fetchBlock requests) )

-- in update, after every table message:
( rows, requests ) =
    Table.blockRequests table model.rows

GotBlock request result ->
    -- result : Result Remote.Problem { rows : List Event, total : Maybe Int }
    Table.blockRequests model.table (Table.gotBlock request result model.rows)

Retry ->
    Table.blockRequests model.table (Table.retryBlocks model.rows)

Reload ->
    Table.blockRequests model.table (Table.refreshBlocks model.rows)

-- in view:
Table.view TableMsg
    [ Table.columns columns
    , Table.serverScroll model.rows
    , Table.rowId Ids.string .id
    , Table.searchable
    , Table.selectable
    , Table.onRetry Retry
    ]
    model.table"""
