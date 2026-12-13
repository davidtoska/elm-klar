module TimeGridSlotsTest exposing (suite)

{-| The slot grid's keyboard and the new-event selection of the time grid: the key
table (arrows, Home/End, Ctrl+Home/End, PageUp/PageDown, `t`), a create in the zone
of the settings, the skipped hour of a spring morning, and the announcements in
English and Norwegian. Keys are pressed on the cell that holds the Tab stop, as in a
browser, and the message is run through `update`.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid slots"
        [ moveTests
        , periodTests
        , createTests
        , clockTests
        , textTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| Central European time in 2026 (see TimeGridCoreTest).
-}
oslo : Time.Zone
oslo =
    let
        minutesAt day hourUtc =
            Date.toEpochDay day * 1440 + hourUtc * 60 - 1
    in
    Time.customZone 60
        [ { start = minutesAt (date 2026 10 25) 1, offset = 60 }
        , { start = minutesAt (date 2026 3 29) 1, offset = 120 }
        ]


monday : Date
monday =
    date 2026 12 14


tuesday : Date
tuesday =
    date 2026 12 15


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default
        |> Settings.withZone Time.utc
        |> Settings.withNow (utc tuesday 10 30)


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


morning : List (TimeGrid.Attribute String Msg)
morning =
    [ TimeGrid.settings settings
    , TimeGrid.eventIds ids
    , TimeGrid.ariaLabel "Room bookings"
    , TimeGrid.hours { from = 8, to = 12 }
    , TimeGrid.slotMinutes 30
    ]


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg attributes current |> Query.fromHtml


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


stopCell : Selector
stopCell =
    S.all [ attr "role" "gridcell", S.attribute (Attr.tabindex 0) ]


type alias Key =
    { key : String, shift : Bool, ctrl : Bool, meta : Bool }


key : String -> Key
key name =
    { key = name, shift = False, ctrl = False, meta = False }


shift : String -> Key
shift name =
    { key = name, shift = True, ctrl = False, meta = False }


ctrl : String -> Key
ctrl name =
    { key = name, shift = False, ctrl = True, meta = False }


meta : String -> Key
meta name =
    { key = name, shift = False, ctrl = False, meta = True }


keydown : Key -> ( String, Encode.Value )
keydown k =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string k.key )
            , ( "ctrlKey", Encode.bool k.ctrl )
            , ( "metaKey", Encode.bool k.meta )
            , ( "shiftKey", Encode.bool k.shift )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| Presses a key on the cell that holds the Tab stop and runs the message; `Err`
when the cell does not take the key.
-}
press : List (TimeGrid.Attribute String Msg) -> Key -> TimeGrid.State -> Result String ( TimeGrid.State, Cmd TimeGrid.Msg )
press attributes k current =
    render attributes current
        |> Query.find [ stopCell ]
        |> Event.simulate (keydown k)
        |> Event.toResult
        |> Result.map (\(GridMsg m) -> TimeGrid.update m current)


{-| Presses keys one after the other.
-}
presses : List (TimeGrid.Attribute String Msg) -> List Key -> TimeGrid.State -> Result String TimeGrid.State
presses attributes keys current =
    List.foldl (\k result -> Result.andThen (press attributes k >> Result.map Tuple.first) result) (Ok current) keys


model : TimeGrid.State -> Core.Model
model (Core.State m) =
    m


cellAt : Date -> Int -> Maybe Core.Cell
cellAt day minute =
    Just { date = day, resource = Nothing, minute = minute }


expectCell : Date -> Int -> Result String TimeGrid.State -> Expect.Expectation
expectCell day minute result =
    case result of
        Ok s ->
            (model s).cell |> Expect.equal (cellAt day minute)

        Err problem ->
            Expect.fail problem


focusedOn : Date -> Int -> TimeGrid.State -> TimeGrid.State
focusedOn day minute current =
    TimeGrid.update (Core.SlotMsg (Core.SlotFocus { date = day, resource = Nothing, minute = minute })) current
        |> Tuple.first


spoken : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
spoken attributes current =
    render attributes current
        |> Query.children [ attr "role" "status" ]
        |> Query.first


{-| The change a run of keys finished, read as an application reads it.
-}
changeAfter : List (TimeGrid.Attribute String Msg) -> List Key -> TimeGrid.State -> Result String (Maybe (TimeGrid.Change String))
changeAfter attributes keys current =
    case List.reverse keys of
        last :: rest ->
            presses attributes (List.reverse rest) current
                |> Result.andThen
                    (\before ->
                        press attributes last before
                            |> Result.map (\( after, _ ) -> TimeGrid.change ids before after)
                    )

        [] ->
            Ok Nothing


expectTimed : Time.Posix -> Time.Posix -> Result String (Maybe (TimeGrid.Change String)) -> Expect.Expectation
expectTimed start end result =
    case result of
        Ok (Just c) ->
            Expect.all
                [ \_ -> TimeGrid.changeEvent c |> Expect.equal Nothing
                , \_ -> TimeGrid.changeWhen c |> Expect.equal (TimeGrid.Timed { start = start, end = end })
                ]
                ()

        Ok Nothing ->
            Expect.fail "no change"

        Err problem ->
            Expect.fail problem



-- MOVES


moveTests : Test
moveTests =
    describe "arrows, Home and End"
        [ test "the first cell of the first column holds the Tab stop" <|
            \_ ->
                render morning state
                    |> Query.find [ stopCell ]
                    |> Query.has [ attr "data-column" "0", attr "data-minute" "480" ]
        , test "Down and Up move by a slot" <|
            \_ ->
                Expect.all
                    [ \_ -> presses morning [ key "ArrowDown" ] state |> expectCell monday 510
                    , \_ -> presses morning [ key "ArrowDown", key "ArrowDown", key "ArrowUp" ] state |> expectCell monday 510
                    ]
                    ()
        , test "Up at the first slot is taken and stays" <|
            \_ ->
                presses morning [ key "ArrowUp" ] state
                    |> Result.map (model >> .cell)
                    |> Expect.equal (Ok Nothing)
        , test "Right and Left move by a column" <|
            \_ ->
                Expect.all
                    [ \_ -> presses morning [ key "ArrowRight" ] state |> expectCell tuesday 480
                    , \_ -> presses morning [ key "ArrowRight", key "ArrowRight", key "ArrowLeft" ] state |> expectCell tuesday 480
                    ]
                    ()
        , test "Left from the first column goes to the last day of the week before" <|
            \_ ->
                presses morning [ key "ArrowDown", key "ArrowLeft" ] state
                    |> Result.map (\s -> ( (model s).cell, TimeGrid.visibleRange s ))
                    |> Expect.equal (Ok ( cellAt (date 2026 12 11) 510, { from = date 2026 12 7, to = date 2026 12 11 } ))
        , test "Home and End go to the first and last slot of the column" <|
            \_ ->
                Expect.all
                    [ \_ -> presses morning [ key "ArrowRight", key "End" ] state |> expectCell tuesday 690
                    , \_ -> presses morning [ key "ArrowRight", key "End", key "Home" ] state |> expectCell tuesday 480
                    ]
                    ()
        , test "Ctrl+End and Ctrl+Home go to the last and first cell of the grid" <|
            \_ ->
                Expect.all
                    [ \_ -> presses morning [ ctrl "End" ] state |> expectCell (date 2026 12 18) 690
                    , \_ -> presses morning [ ctrl "End", ctrl "Home" ] state |> expectCell monday 480
                    , \_ -> presses morning [ meta "End" ] state |> expectCell (date 2026 12 18) 690
                    ]
                    ()
        , test "a move returns the command that focuses the cell" <|
            \_ ->
                press morning (key "ArrowDown") state
                    |> Result.map (\( _, cmd ) -> cmd /= Cmd.none)
                    |> Expect.equal (Ok True)
        , test "after a move the new cell holds the Tab stop" <|
            \_ ->
                case presses morning [ key "ArrowRight", key "ArrowDown" ] state of
                    Ok next ->
                        render morning next
                            |> Query.find [ stopCell ]
                            |> Query.has [ attr "data-column" "1", attr "data-minute" "510" ]

                    Err problem ->
                        Expect.fail problem
        , test "with resources Right goes to the next resource of the same day" <|
            \_ ->
                let
                    rooms =
                        TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]
                in
                presses (rooms :: morning) [ key "ArrowRight" ] state
                    |> Result.map (model >> .cell)
                    |> Expect.equal (Ok (Just { date = monday, resource = Just "r2", minute = 480 }))
        ]



-- PERIODS


periodTests : Test
periodTests =
    describe "PageUp, PageDown and today"
        [ test "PageDown shows the next week and keeps the place of the focus" <|
            \_ ->
                presses morning [ key "ArrowRight", key "ArrowDown", key "PageDown" ] state
                    |> Result.map (\s -> ( TimeGrid.visibleRange s, (model s).cell ))
                    |> Expect.equal (Ok ( { from = date 2026 12 21, to = date 2026 12 25 }, cellAt (date 2026 12 22) 510 ))
        , test "PageUp shows the week before" <|
            \_ ->
                presses morning [ key "PageUp" ] state
                    |> Result.map TimeGrid.visibleRange
                    |> Expect.equal (Ok { from = date 2026 12 7, to = date 2026 12 11 })
        , test "PageDown with a span of days moves by its number of days" <|
            \_ ->
                presses morning [ key "PageDown" ] (TimeGrid.setSpan (TimeGrid.days 3) state)
                    |> Result.map TimeGrid.visibleRange
                    |> Expect.equal (Ok { from = date 2026 12 18, to = date 2026 12 20 })
        , test "t shows today and focuses it at the same time" <|
            \_ ->
                presses morning [ key "ArrowDown", key "PageDown", key "PageDown", key "t" ] state
                    |> Result.map (\s -> ( TimeGrid.visibleRange s, (model s).cell ))
                    |> Expect.equal (Ok ( { from = monday, to = date 2026 12 18 }, cellAt tuesday 510 ))
        , test "t is not taken without a time now in the settings" <|
            \_ ->
                presses (morning ++ [ TimeGrid.settings Settings.default ]) [ key "t" ] state
                    |> Result.map (always ())
                    |> Expect.err
        ]



-- CREATE


createTests : Test
createTests =
    describe "a new event"
        [ test "Enter, Shift+Down three times and Enter make a four-slot change" <|
            \_ ->
                changeAfter morning [ key "Enter", shift "ArrowDown", shift "ArrowDown", shift "ArrowDown", key "Enter" ] state
                    |> expectTimed (utc monday 8 0) (utc monday 10 0)
        , test "the selection is drawn on its cells" <|
            \_ ->
                case presses morning [ key "Enter", shift "ArrowDown", shift "ArrowDown" ] state of
                    Ok next ->
                        render morning next
                            |> Query.findAll [ attr "role" "gridcell", attr "aria-selected" "true" ]
                            |> Query.count (Expect.equal 3)

                    Err problem ->
                        Expect.fail problem
        , test "Space starts a selection too, and Shift+Up extends it upward" <|
            \_ ->
                changeAfter morning [ key "End", key " ", shift "ArrowUp", key "Enter" ] state
                    |> expectTimed (utc monday 11 0) (utc monday 12 0)
        , test "Shift+Down without a selection starts one of two slots" <|
            \_ ->
                changeAfter morning [ shift "ArrowDown", key "Enter" ] state
                    |> expectTimed (utc monday 8 0) (utc monday 9 0)
        , test "a selection in a resource column gives that resource" <|
            \_ ->
                let
                    rooms =
                        TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]
                in
                changeAfter (rooms :: morning) [ key "ArrowRight", key "Enter", key "Enter" ] state
                    |> Result.map (Maybe.andThen (TimeGrid.changeResource Ids.string))
                    |> Expect.equal (Ok (Just "r2"))
        , test "Escape cancels: no change and no selection" <|
            \_ ->
                case presses morning [ key "Enter", shift "ArrowDown" ] state of
                    Ok selecting ->
                        case press morning (key "Escape") selecting of
                            Ok ( after, _ ) ->
                                Expect.all
                                    [ \_ -> TimeGrid.change ids selecting after |> Expect.equal Nothing
                                    , \_ -> (model after).selection |> Expect.equal Nothing
                                    ]
                                    ()

                            Err problem ->
                                Expect.fail problem

                    Err problem ->
                        Expect.fail problem
        , test "a change is read once" <|
            \_ ->
                case presses morning [ key "Enter", key "Enter" ] state of
                    Ok created ->
                        TimeGrid.change ids created (Tuple.first (TimeGrid.update (Core.SlotMsg (Core.SlotFocus { date = monday, resource = Nothing, minute = 480 })) created))
                            |> Expect.equal Nothing

                    Err problem ->
                        Expect.fail problem
        , test "a read-only grid does not start a selection" <|
            \_ ->
                presses (TimeGrid.readOnly True :: morning) [ key "Enter" ] state
                    |> Result.map (always ())
                    |> Expect.err
        , test "Left and Right are held during a selection" <|
            \_ ->
                presses morning [ key "Enter", key "ArrowRight" ] state
                    |> expectCell monday 480
        , test "a create is in the zone of the settings" <|
            \_ ->
                changeAfter (morning ++ [ TimeGrid.settings (Settings.withZone oslo settings) ]) [ key "Enter", key "Enter" ] state
                    |> expectTimed (utc monday 7 0) (utc monday 7 30)
        ]



-- THE CLOCK


spring : Date
spring =
    date 2026 3 29


{-| A grid of the night the clock is put forward (02:00 becomes 03:00 in Oslo).
-}
night : List (TimeGrid.Attribute String Msg)
night =
    [ TimeGrid.settings (Settings.default |> Settings.withZone oslo)
    , TimeGrid.eventIds ids
    , TimeGrid.hours { from = 0, to = 6 }
    , TimeGrid.slotMinutes 30
    ]


nightState : TimeGrid.State
nightState =
    TimeGrid.init "bookings" |> TimeGrid.setSpan (TimeGrid.days 2) |> TimeGrid.showDate (date 2026 3 28)


clockTests : Test
clockTests =
    describe "the skipped hour"
        [ test "Down steps over the hour that does not exist" <|
            \_ ->
                presses night [ key "ArrowDown" ] (focusedOn spring 90 nightState)
                    |> expectCell spring 180
        , test "Up steps back over it" <|
            \_ ->
                presses night [ key "ArrowUp" ] (focusedOn spring 180 nightState)
                    |> expectCell spring 90
        , test "Right into the skipped hour lands on the first time that exists" <|
            \_ ->
                presses night [ key "ArrowRight" ] (focusedOn (date 2026 3 28) 150 nightState)
                    |> expectCell spring 180
        , test "a skipped cell is never the Tab stop" <|
            \_ ->
                render night (focusedOn spring 120 nightState)
                    |> Query.find [ stopCell ]
                    |> Query.has [ attr "data-column" "0", attr "data-minute" "0" ]
        , test "a selection across the skipped hour has its true length" <|
            \_ ->
                -- 01:30 UTC+1 to 03:30 UTC+2 is one hour
                changeAfter night [ shift "ArrowDown", key "Enter" ] (focusedOn spring 90 nightState)
                    |> expectTimed (utc spring 0 30) (utc spring 1 30)
        , test "Home goes to the first slot and End to the last, both existing" <|
            \_ ->
                Expect.all
                    [ \_ -> presses night [ key "End" ] (focusedOn spring 90 nightState) |> expectCell spring 330
                    , \_ -> presses night [ key "Home" ] (focusedOn spring 240 nightState) |> expectCell spring 0
                    ]
                    ()
        ]



-- TEXT


textTests : Test
textTests =
    let
        -- the last settings win, so the Norwegian ones go after those of `morning`
        nbMorning =
            morning ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]

        planning =
            TimeGrid.timed "a" { title = "Planning", start = utc tuesday 10 0, end = utc tuesday 11 30 } []

        withPlanning =
            TimeGrid.events (TimeGrid.visibleRange state) (Remote.Loaded [ planning ]) :: morning
    in
    describe "what is said"
        [ test "the focused cell says its day, time and how many events cover it" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render withPlanning state
                            |> Query.find [ stopCell ]
                            |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, no events" ]
                    , \_ ->
                        render withPlanning (focusedOn tuesday 630 state)
                            |> Query.find [ stopCell ]
                            |> Query.has [ attr "aria-label" "Tuesday 15 December, 10:30, 1 event" ]
                    ]
                    ()
        , test "a selection says its time and the keys" <|
            \_ ->
                case presses morning [ key "Enter", shift "ArrowDown" ] state of
                    Ok next ->
                        spoken morning next
                            |> Query.has [ S.text "New event, Monday 14 December, 08:00 to 09:00. Shift+Up and Shift+Down change it, Enter creates it, Escape cancels." ]

                    Err problem ->
                        Expect.fail problem
        , test "a create says the new time" <|
            \_ ->
                case presses morning [ key "Enter", shift "ArrowDown", key "Enter" ] state of
                    Ok next ->
                        spoken morning next
                            |> Query.has [ S.text "Creating a new event, Monday 14 December, 08:00 to 09:00." ]

                    Err problem ->
                        Expect.fail problem
        , test "Escape says the selection was cancelled" <|
            \_ ->
                case presses morning [ key "Enter", key "Escape" ] state of
                    Ok next ->
                        spoken morning next |> Query.has [ S.text "New event cancelled." ]

                    Err problem ->
                        Expect.fail problem
        , test "a new period says what is shown" <|
            \_ ->
                case presses morning [ key "PageDown" ] state of
                    Ok next ->
                        spoken morning next |> Query.has [ S.text "Showing Monday 21 December to Friday 25 December." ]

                    Err problem ->
                        Expect.fail problem
        , test "in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        presses nbMorning [ key "Enter", shift "ArrowDown" ] state
                            |> Result.map (spoken nbMorning >> Query.has [ S.text "Ny hendelse, mandag 14. desember, 08:00 til 09:00. Shift+pil opp og Shift+pil ned endrer den, Enter oppretter den, Escape avbryter." ])
                            |> Result.withDefault (Expect.fail "keys not taken")
                    , \_ ->
                        presses nbMorning [ key "Enter", key "Enter" ] state
                            |> Result.map (spoken nbMorning >> Query.has [ S.text "Oppretter en ny hendelse, mandag 14. desember, 08:00 til 08:30." ])
                            |> Result.withDefault (Expect.fail "keys not taken")
                    , \_ ->
                        presses nbMorning [ key "PageUp" ] state
                            |> Result.map (spoken nbMorning >> Query.has [ S.text "Viser mandag 7. desember til fredag 11. desember." ])
                            |> Result.withDefault (Expect.fail "keys not taken")
                    , \_ ->
                        render (withPlanning ++ [ TimeGrid.settings (Settings.withLocale Locale.nb settings) ]) state
                            |> Query.find [ stopCell ]
                            |> Query.has [ attr "aria-label" "mandag 14. desember, 08:00, ingen hendelser" ]
                    ]
                    ()
        ]
