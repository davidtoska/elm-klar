module TimeGridMenuTest exposing (suite)

{-| `TimeGrid.menu`: the actions menu of an event. It opens with the context menu
key, Shift+F10 or a right click (a `contextmenu` event) on an event that has items,
never while an event is held, never from a finger or a right click with Shift, and
the help line says so in the language of the settings. The same in a month.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Delete String


suite : Test
suite =
    describe "Klar.TimeGrid.menu"
        [ test "the context menu key on an event opens its menu (its contextmenu event)" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "" False 0)
                    |> Event.expect (GridMsg (Core.MenuOpen "e1"))
        , test "the context menu key's keydown opens its menu (Safari sends no contextmenu, Chrome on Windows only on keyup)" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (keydown False "ContextMenu")
                    |> Event.expect (GridMsg (Core.MenuOpen "e1"))
        , test "the context menu key's keyup in the open menu is taken, so Windows sends no contextmenu that would close it" <|
            \_ ->
                menuKeys (render [ withMenu ] opened)
                    |> Event.simulate (keyup "ContextMenu")
                    |> Event.expect (GridMsg Core.NoOp)
        , test "the menu keys pressed in the open menu are taken: no contextmenu closes it" <|
            \_ ->
                Expect.all
                    [ \q -> q |> Event.simulate (keydown False "ContextMenu") |> Event.expect (GridMsg Core.NoOp)
                    , \q -> q |> Event.simulate (keydown True "F10") |> Event.expect (GridMsg Core.NoOp)
                    ]
                    (menuKeys (render [ withMenu ] opened))
        , test "other keys in the open menu are the menu's" <|
            \_ ->
                Expect.all
                    [ \q -> q |> Event.simulate (keydown False "Escape") |> Event.toResult |> Expect.err
                    , \q -> q |> Event.simulate (keyup "Enter") |> Event.toResult |> Expect.err
                    ]
                    (menuKeys (render [ withMenu ] opened))
        , test "the open menu is drawn inside the box that takes its keys" <|
            \_ ->
                menuKeys (render [ withMenu ] opened)
                    |> Query.has [ S.containing [ S.class "klar-context" ] ]
        , test "Shift+F10 on an event opens its menu" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (keydown True "F10")
                    |> Event.expect (GridMsg (Core.MenuOpen "e1"))
        , test "a right click on an event opens its menu" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "mouse" False 2)
                    |> Event.expect (GridMsg (Core.MenuOpen "e1"))
        , test "an all-day bar has the menu too" <|
            \_ ->
                eventButton "a1" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "mouse" False 2)
                    |> Event.expect (GridMsg (Core.MenuOpen "a1"))
        , test "a right click with Shift keeps the browser's menu" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "mouse" True 2)
                    |> Event.toResult
                    |> Expect.err
        , test "a finger's long press is not the menu (it picks the event up)" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "touch" False 0)
                    |> Event.toResult
                    |> Expect.err
        , test "an event whose list is empty has no menu" <|
            \_ ->
                eventButton "e2" (render [ withMenu ] week)
                    |> Event.simulate (contextmenu "mouse" False 2)
                    |> Event.toResult
                    |> Expect.err
        , test "without TimeGrid.menu no event has one" <|
            \_ ->
                eventButton "e1" (render [] week)
                    |> Event.simulate (contextmenu "" False 0)
                    |> Event.toResult
                    |> Expect.err
        , test "an event with a menu says its key shortcut" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] week)
                    |> Query.has [ S.attribute (Attr.attribute "aria-keyshortcuts" "Shift+F10") ]
        , test "an event without items does not" <|
            \_ ->
                eventButton "e2" (render [ withMenu ] week)
                    |> Query.hasNot [ S.attribute (Attr.attribute "aria-keyshortcuts" "Shift+F10") ]
        , test "no menu while an event is held: the keys are the grab's" <|
            \_ ->
                let
                    held =
                        step (eventButton "e1" (render [ withMenu ] week)) (keydown False " ") week
                in
                eventButton "e1" (render [ withMenu ] held)
                    |> Event.simulate (contextmenu "mouse" False 2)
                    |> Event.toResult
                    |> Expect.err
        , test "MenuOpen during a grab changes nothing" <|
            \_ ->
                let
                    held =
                        step (eventButton "e1" (render [ withMenu ] week)) (keydown False " ") week
                in
                TimeGrid.update (Core.MenuOpen "e1") held
                    |> Tuple.first
                    |> Expect.equal held
        , test "a second open of the same menu on its way is dropped (the key and its contextmenu event)" <|
            \_ ->
                let
                    once =
                        TimeGrid.update (Core.MenuOpen "e1") week |> Tuple.first
                in
                TimeGrid.update (Core.MenuOpen "e1") once
                    |> Tuple.first
                    |> Expect.equal once
        , test "the help line names the keys, in English" <|
            \_ ->
                render [ withMenu ] week
                    |> Query.find [ S.class "klar-time-grid__help" ]
                    |> Query.has [ S.containing [ S.text "Shift+F10 or the context menu key opens the actions of an event." ] ]
        , test "and in Norwegian" <|
            \_ ->
                renderIn (settings |> Settings.withLocale Locale.nb) [ withMenu ] week
                    |> Query.find [ S.class "klar-time-grid__help" ]
                    |> Query.has [ S.containing [ S.text "Shift+F10 eller menytasten åpner handlingene for en hendelse." ] ]
        , test "without a menu the help line does not" <|
            \_ ->
                render [] week
                    |> Query.find [ S.class "klar-time-grid__help" ]
                    |> Query.hasNot [ S.containing [ S.text "Shift+F10" ] ]
        , test "a closed menu draws nothing" <|
            \_ ->
                render [ withMenu ] week
                    |> Query.findAll [ S.class "klar-context" ]
                    |> Query.count (Expect.equal 0)
        , test "in a month, an event opens its menu the same way" <|
            \_ ->
                eventButton "e1" (render [ withMenu ] month)
                    |> Event.simulate (keydown True "F10")
                    |> Event.expect (GridMsg (Core.MenuOpen "e1"))
        , test "and the month's help line names the keys" <|
            \_ ->
                render [ withMenu ] month
                    |> Query.find [ S.class "klar-time-grid__help" ]
                    |> Query.has [ S.containing [ S.text "Shift+F10" ] ]
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


tuesday : Date
tuesday =
    date 2026 12 15


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


week : TimeGrid.State
week =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


{-| The menu of e1 open: `MenuOpen`, then the answer of its `openFor` (an `OpenAt`,
which the test makes the one way it can: a `contextmenu` on a `ContextMenu.area`).
-}
opened : TimeGrid.State
opened =
    let
        asked =
            TimeGrid.update (Core.MenuOpen "e1") week |> Tuple.first

        answer =
            ContextMenu.area identity (ContextMenu.init "x") { id = "bookings-event-e1", target = "e1" } []
                |> Query.fromHtml
                |> Event.simulate
                    (Event.custom "contextmenu"
                        (Encode.object
                            [ ( "pointerType", Encode.string "" )
                            , ( "button", Encode.int 0 )
                            , ( "clientX", Encode.float 40 )
                            , ( "clientY", Encode.float 20 )
                            , ( "view", Encode.object [ ( "innerWidth", Encode.int 800 ), ( "innerHeight", Encode.int 600 ) ] )
                            , ( "currentTarget", Encode.object [ ( "id", Encode.string "bookings-event-e1" ) ] )
                            ]
                        )
                    )
                |> Event.toResult
    in
    case answer of
        Ok m ->
            TimeGrid.update (Core.MenuMsg m) asked |> Tuple.first

        Err _ ->
            asked


month : TimeGrid.State
month =
    week |> TimeGrid.setSpan (TimeGrid.month Time.Mon)


events : List (TimeGrid.Event String)
events =
    [ TimeGrid.event "e1" { title = "Review", when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 0 } } []
    , TimeGrid.event "e2" { title = "Lunch", when = TimeGrid.Timed { start = utc tuesday 12 0, end = utc tuesday 13 0 } } []
    , TimeGrid.event "a1" { title = "Stocktaking", when = TimeGrid.AllDay { from = tuesday, to = tuesday } } []
    ]


withMenu : TimeGrid.Attribute String Msg
withMenu =
    TimeGrid.menu
        (\id ->
            if id == "e2" then
                []

            else
                [ Menu.item "Delete" (Delete id) ]
        )


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render =
    renderIn settings


renderIn : Settings -> List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
renderIn given extra current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings given
         , TimeGrid.hours { from = 8, to = 14 }
         , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded events)
         ]
            ++ extra
        )
        current
        |> Query.fromHtml


eventButton : String -> Query.Single Msg -> Query.Single Msg
eventButton key =
    Query.find [ S.id ("bookings-event-" ++ key) ]


menuKeys : Query.Single Msg -> Query.Single Msg
menuKeys =
    Query.find [ S.class "klar-time-grid__menu-keys" ]


keyup : String -> ( String, Encode.Value )
keyup key =
    Event.custom "keyup"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


step : Query.Single Msg -> ( String, Encode.Value ) -> TimeGrid.State -> TimeGrid.State
step target event current =
    case Event.simulate event target |> Event.toResult of
        Ok (GridMsg m) ->
            TimeGrid.update m current |> Tuple.first

        _ ->
            current


keydown : Bool -> String -> ( String, Encode.Value )
keydown shift key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "altKey", Encode.bool False )
            ]
        )


contextmenu : String -> Bool -> Int -> ( String, Encode.Value )
contextmenu pointer shift button =
    Event.custom "contextmenu"
        (Encode.object
            [ ( "pointerType", Encode.string pointer )
            , ( "shiftKey", Encode.bool shift )
            , ( "button", Encode.int button )
            ]
        )
