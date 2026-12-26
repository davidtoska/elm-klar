module Klar.TimeGrid.View.Events exposing (..)

{-| The events layer of `Klar.TimeGrid.View`: all-day bars, columns, pieces, the now line, the drag layer and preview. Not exposed.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Menu as Menu
import Klar.Overlay.Focus as Focus
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid.Core as Core exposing (Event(..), Msg(..), Placement(..), State(..))
import Klar.TimeGrid.Drag as Drag
import Klar.TimeGrid.Ink as Ink
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.View.Data exposing (..)
import Klar.TimeGrid.View.Pointer exposing (..)
import Klar.TimeGrid.Wall as Wall


{-| The events: the all-day bars, then a group per column (S6 changes what this layer
shows per state; the element is the same in every state).
-}
viewEvents : Frame id msg -> Remote (List (Event id)) -> Freshness -> Html msg
viewEvents frame settled _ =
    Html.div
        [ Internal.cls [ "klar-time-grid__events" ]
        , Internal.attrIf (Freshness.waiting settled) (Attr.attribute "aria-busy" "true")
        ]
        [ Keyed.node "div"
            [ Internal.cls [ "klar-time-grid__all-day" ]
            , Attr.attribute "role" "group"
            , Attr.attribute "aria-label" frame.t.allDayEvents
            ]
            -- the toggle first, so it stays the same element when lanes come and go
            -- and keeps the focus; the bars are keyed by their event (and column, a bar
            -- of a resource being drawn once per day), so the focused one stays itself
            -- when the data changes around it
            (( "\u{0001}toggle", viewAllDayToggle frame )
                -- the row header again, over the bars that pass under it sideways
                :: ( "\u{0001}label", Html.div [ Internal.cls [ "klar-time-grid__all-day-label" ], Attr.attribute "aria-hidden" "true" ] [ Html.text frame.t.allDay ] )
                :: List.filterMap
                    (\s -> viewSegment frame s |> Maybe.map (\html -> ( segmentKey s, html )))
                    frame.segments
            )
        , Html.div [ Internal.cls [ "klar-time-grid__columns" ] ]
            (List.indexedMap (viewColumn frame) frame.columns ++ viewNowLabel frame)
        ]


{-| The key of an all-day bar in its keyed group.
-}
segmentKey : Segment -> String
segmentKey s =
    s.key ++ "\u{0001}" ++ String.fromInt s.first


{-| The lanes the all-day row shows before "+n more".
-}
allDayLanes : Int
allDayLanes =
    3


{-| "+n more" under the first lanes of the all-day row when more lanes are needed, and
"Show fewer" when they are all shown: a plain button (`aria-expanded`) in a lane of
its own over all columns. It is a Tab stop of its own, drawn only when needed.
-}
viewAllDayToggle : Frame id msg -> Html msg
viewAllDayToggle frame =
    case frame.allDayToggle of
        Just hidden ->
            Html.button
                [ Attr.type_ "button"
                , Attr.attribute "id" (Core.allDayToggleId frame.model.id)
                , Internal.cls [ "klar-time-grid__all-day-toggle" ]
                , Internal.styleVars [ ( "grid-row", String.fromInt frame.lanes ) ]
                , Attr.attribute "aria-expanded"
                    (if frame.model.allDayOpen then
                        "true"

                     else
                        "false"
                    )
                , Events.onClick (frame.toMsg (LayoutMsg Core.ToggleAllDay))
                ]
                [ Html.text
                    (if frame.model.allDayOpen then
                        frame.t.fewerAllDay

                     else
                        frame.t.moreAllDay hidden
                    )
                ]

        Nothing ->
            Html.text ""


{-| A column's events, keyed by their event key (H1): when the application's data
changes (an event inserted earlier, a poll, a pending draft), the focused event stays
the same element instead of being patched into its neighbour, so focus and a keyboard
grab stay on the held event. The preview and the now line have fixed keys.
-}
viewColumn : Frame id msg -> Int -> Shown -> Html msg
viewColumn frame c col =
    Keyed.node "div"
        [ Internal.cls [ "klar-time-grid__column" ]
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (columnLabel frame col)
        , Attr.attribute "data-column" (String.fromInt c)
        ]
        (List.filterMap
            (\b ->
                if b.column == c then
                    Just ( "\u{0001}background:" ++ b.key, viewBackdrop frame b )

                else
                    Nothing
            )
            frame.backdrops
            ++ List.filterMap
                (\pl ->
                    if pl.piece.day == c then
                        viewPiece frame pl |> Maybe.map (\html -> ( pl.piece.key, html ))

                    else
                        Nothing
                )
                frame.placed
            ++ List.filterMap
                (\m ->
                    if m.day == c then
                        Just ( Core.moreKey (moreCell col m), viewMore frame col m )

                    else
                        Nothing
                )
                frame.more
            ++ [ ( "\u{0001}preview", viewPreview frame c ), ( "\u{0001}edge", viewEdge frame c ), ( "\u{0001}now", viewNow frame col ) ]
        )


{-| A background range in a column (`TimeGrid.background`): shaded over its minutes
behind the events, its label (`Backdrop`) written small at its top. Not a target of anything (the
events layer takes no pointer, so a press goes to the slot under it) and hidden from
assistive technology: the focused slot it covers says its title (`cellLabel`).
-}
viewBackdrop : Frame id msg -> Backdrop -> Html msg
viewBackdrop frame b =
    Html.div
        [ Internal.cls
            [ "klar-time-grid__background"
            , case b.extra.tone of
                Just tone ->
                    "klar-time-grid__background--" ++ Internal.toneSuffix tone

                Nothing ->
                    ""
            , case b.extra.category of
                Just n ->
                    "klar-time-grid__background--category-" ++ String.fromInt (clamp 1 8 n)

                Nothing ->
                    ""
            , flag (b.extra.color /= Nothing) "klar-time-grid__background--color"
            ]
        , Internal.styleVars
            ([ ( "--klar-time-grid-top", slots frame (b.from - frame.hours.from) )
             , ( "--klar-time-grid-size", slots frame (b.to - b.from) )
             ]
                ++ Ink.backgroundVars b.extra.color
            )
        , Attr.attribute "aria-hidden" "true"
        , Attr.attribute "data-background" b.key
        ]
        (if String.isEmpty b.label then
            []

         else
            [ Html.span [ Internal.cls [ "klar-time-grid__background-title" ] ] [ Html.text b.label ] ]
        )


{-| The note of a pointer's move held past the first or last column shown
(`Core.NoteEdge`), drawn beside where the event would land: a mouse held there shows
the next period, a finger or a pen drops the event on the edge and moves it on in the
next period (`Core.edgeText`). Hidden from assistive technology, which hears the same
text from the live region. (The keyboard goes on into the next period, `GrabCarry`.)
-}
viewEdge : Frame id msg -> Int -> Html msg
viewEdge frame c =
    let
        held =
            case frame.model.drag of
                Core.Dragging d ->
                    case d.target of
                        Just (Drag.Placing place) ->
                            Just place

                        _ ->
                            Nothing

                _ ->
                    Nothing
    in
    case ( Core.edgeOf frame.model.note, held ) of
        ( Just later, Just place ) ->
            if placeColumn frame place == Just c then
                let
                    top =
                        clamp frame.hours.from frame.hours.to (Wall.minuteOfDay place.start)

                    bottom =
                        clamp top frame.hours.to (top + (place.end - place.start))

                    -- under an event in the upper half of the hours shown, so it is
                    -- never lifted under the sticky header; above one in the lower half
                    below =
                        2 * (top - frame.hours.from) < frame.hours.to - frame.hours.from
                in
                Html.div
                    [ Internal.cls
                        [ "klar-time-grid__edge-hint"
                        , flag later "klar-time-grid__edge-hint--end"
                        , flag below "klar-time-grid__edge-hint--below"
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    , Internal.styleVars
                        [ ( "--klar-time-grid-top", slots frame (top - frame.hours.from) )
                        , ( "--klar-time-grid-size", slots frame (max frame.slot (bottom - top)) )
                        ]
                    ]
                    [ Html.text (Core.edgeText frame.locale later (Core.holdsAtEdge frame.model)) ]

            else
                Html.text ""

        _ ->
            Html.text ""


{-| The index of the column a place is in (its day, and its resource with resources).
-}
placeColumn : Frame id msg -> Core.Place -> Maybe Int
placeColumn frame place =
    let
        day =
            Wall.dayOf place.start

        withResources =
            frame.config.resources /= []
    in
    frame.columns
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, col ) -> col.date == day && (not withResources || col.resource == place.resource))
        |> List.head
        |> Maybe.map Tuple.first


{-| A "+n" button in the last overlap column a cluster may draw, over the time of the
events it hides. It is a stop of the events' roving (`moreSpots`); Enter, Space or a
click opens a list of the hidden events (a popup: focused on open, Escape or a click
away closes it and focus goes back to the button, Tab closes it and goes on). Picking
an event in the list opens it (`onOpen`) and closes the list without moving the focus,
so what the application opened keeps it.
-}
viewMore : Frame id msg -> Shown -> Layout.More -> Html msg
viewMore frame col m =
    let
        model =
            frame.model

        cell =
            moreCell col m

        key =
            Core.moreKey cell

        open =
            model.overflow == Just cell

        count =
            List.length m.keys

        hidden =
            List.filterMap (\k -> Dict.get k frame.events) m.keys

        spot =
            Dict.get key frame.spotOf

        navigation =
            case spot of
                Just s ->
                    List.map (Tuple.mapSecond frame.toMsg) (Core.eventKeys frame.context model s)

                Nothing ->
                    []

        listLabel =
            frame.t.moreEvents count ++ ", " ++ Core.dayLabel frame.locale col.date ++ " " ++ clock m.top ++ "–" ++ clock m.bottom
    in
    Html.div
        [ Internal.cls [ "klar-anchor", "klar-time-grid__more" ]
        , Internal.styleVars
            [ ( "--klar-time-grid-top", slots frame (m.top - frame.hours.from) )
            , ( "--klar-time-grid-size", slots frame (max frame.slot (m.bottom - m.top)) )
            , ( "--klar-time-grid-x", fraction m.column m.columns )
            , ( "--klar-time-grid-w", fraction 1 m.columns )
            ]
        ]
        [ Html.button
            [ Attr.type_ "button"
            , Attr.attribute "id" (Core.eventDomId model.id key)
            , Internal.cls [ "klar-time-grid__more-button" ]
            , Attr.tabindex
                (if frame.eventStop == Just key then
                    0

                 else
                    -1
                )
            , Attr.attribute "aria-label" listLabel
            , Attr.attribute "aria-haspopup" "dialog"
            , Attr.attribute "aria-expanded"
                (if open then
                    "true"

                 else
                    "false"
                )
            , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus key)))
            , Events.onClick (frame.toMsg (LayoutMsg (Core.OpenOverflow cell)))
            , onVisualKeys navigation
            ]
            [ Html.text ("+" ++ String.fromInt count) ]
        , if open then
            Html.div
                [ Internal.cls [ "klar-layer" ]
                , Events.onClick (frame.toMsg (LayoutMsg Core.CloseOverflow))
                , Event.preventDefaultOn "keydown" (Focus.escape (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.CloseOverflow)))
                ]
                [ Html.div
                    [ Internal.cls [ "klar-popup", "klar-time-grid__more-list" ]
                    , Attr.attribute "id" (Core.moreListId model.id)
                    , Attr.tabindex -1
                    , Attr.attribute "role" "dialog"
                    , Attr.attribute "aria-label" listLabel
                    , focusLeft (Core.moreListId model.id) (frame.toMsg (LayoutMsg Core.LeaveOverflow))
                    ]
                    [ Html.ul [ Internal.cls [ "klar-time-grid__more-items" ] ]
                        (List.map
                            (\p ->
                                -- a pick opens the event (the button's `onOpen`), then
                                -- closes the list here without taking the focus back, and
                                -- stops the click before the layer, whose close would
                                -- focus "+n" one frame later and take the focus from
                                -- whatever the application opened (with no `onOpen`
                                -- nothing opens, and the focus goes back to "+n")
                                Html.li
                                    [ Event.stopPropagationOn "click"
                                        (Decode.succeed
                                            ( frame.toMsg
                                                (LayoutMsg
                                                    (case frame.config.onOpen of
                                                        Just _ ->
                                                            Core.LeaveOverflow

                                                        Nothing ->
                                                            Core.CloseOverflow
                                                    )
                                                )
                                            , True
                                            )
                                        )
                                    ]
                                    [ Html.button
                                        [ Attr.type_ "button"
                                        , Internal.cls [ "klar-time-grid__more-item", flag (p.extra.cancelled || p.extra.declined) "klar-time-grid__more-item--cancelled" ]
                                        , Attr.attribute "aria-label" (eventLabel frame p False)
                                        , Internal.attrMaybe Events.onClick (openMsg frame.config p)
                                        ]
                                        [ Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
                                        , Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ]
                                            [ Html.text
                                                (case p.when of
                                                    TimedAt w ->
                                                        Core.timeText frame.settings w.start ++ "–" ++ Core.timeText frame.settings w.end

                                                    AllDayOn _ ->
                                                        ""
                                                )
                                            ]
                                        ]
                                    ]
                            )
                            hidden
                        )
                    ]
                ]

          else
            Html.text ""
        ]


{-| Sends `msg` when the focus leaves the element with the id for one outside it (Tab);
a click away has no related target and is the layer's.
-}
focusLeft : String -> msg -> Html.Attribute msg
focusLeft ownerId msg =
    Event.onFocusOut
        (Decode.field "relatedTarget" (Decode.nullable (Focus.isInside ownerId))
            |> Decode.andThen
                (\found ->
                    case found of
                        Just False ->
                            Decode.succeed msg

                        _ ->
                            Decode.fail "focus stays inside"
                )
        )


{-| A held event that lost the focus with no event of the browser (the grid was off the page) goes
back, as when the focus leaves it. While a carry draws it anew (`settling`) the focus is on its way.
-}
watchGrab : (Msg -> msg) -> Core.Model -> Html msg
watchGrab toMsg model =
    case model.grab of
        Just grab ->
            if grab.settling then
                Html.text ""

            else
                Focus.watch ((==) (Core.eventDomId model.id grab.key)) (toMsg (GrabMsg Core.GrabLeave))

        Nothing ->
            Html.text ""


viewPiece : Frame id msg -> Layout.Placed -> Maybe (Html msg)
viewPiece frame pl =
    Dict.get pl.piece.key frame.events
        |> Maybe.map
            (\p ->
                let
                    piece =
                        pl.piece

                    position =
                        Internal.styleVars
                            ((case grabbedAt frame p.key piece.first of
                                Just ( to, column ) ->
                                    -- held by the keyboard: drawn where it would land, the
                                    -- same element in its own column, so it keeps the focus
                                    [ ( "--klar-time-grid-top", slots frame (clamp frame.hours.from frame.hours.to (Wall.minuteOfDay to.start) - frame.hours.from) )
                                    , ( "--klar-time-grid-size", slots frame (max frame.slot (to.end - to.start)) )
                                    , ( "--klar-time-grid-x", String.fromInt (column - piece.day) )
                                    , ( "--klar-time-grid-w", "1" )
                                    ]

                                Nothing ->
                                    [ ( "--klar-time-grid-top", slots frame (piece.top - frame.hours.from) )
                                    , ( "--klar-time-grid-size", slots frame (piece.bottom - piece.top) )
                                    , ( "--klar-time-grid-x", fraction pl.column pl.columns )
                                    , ( "--klar-time-grid-w", fraction pl.span pl.columns )
                                    ]
                             )
                                ++ Ink.eventVars p.extra.color
                            )

                    classes =
                        eventClasses frame p
                            ++ [ if piece.continuesBefore then
                                    "klar-time-grid__event--continues-before"

                                 else
                                    ""
                               , if piece.continuesAfter then
                                    "klar-time-grid__event--continues-after"

                                 else
                                    ""
                               , if piece.cutTop then
                                    "klar-time-grid__event--cut-top"

                                 else
                                    ""
                               , if piece.cutBottom then
                                    "klar-time-grid__event--cut-bottom"

                                 else
                                    ""
                               , case piece.edge of
                                    Layout.Inside ->
                                        ""

                                    Layout.Above ->
                                        "klar-time-grid__event--mark klar-time-grid__event--above"

                                    Layout.Below ->
                                        "klar-time-grid__event--mark klar-time-grid__event--below"
                               ]

                    shownTime =
                        case ( grabbedAt frame p.key piece.first, frame.model.grab ) of
                            ( Just _, Just g ) ->
                                case Core.grabTarget frame.zone g of
                                    TimedAt w ->
                                        Core.timeText frame.settings w.start ++ "–" ++ Core.timeText frame.settings w.end

                                    AllDayOn _ ->
                                        pieceTime frame p piece

                            _ ->
                                pieceTime frame p piece
                in
                if piece.first then
                    eventButton frame
                        p
                        (classes ++ [ "klar-time-grid__event--timed" ])
                        position
                        (piece.continuesAfter || piece.continuesBefore)
                        -- the end is in this piece and can be taken by its handle
                        (not piece.continuesAfter && not piece.cutBottom && piece.edge == Layout.Inside)
                        shownTime

                else
                    Html.div
                        [ Internal.cls (classes ++ [ "klar-time-grid__event--timed", "klar-time-grid__event--piece" ])
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , Attr.attribute "data-key" p.key
                        ]
                        (eventContent frame p shownTime)
            )


viewSegment : Frame id msg -> Segment -> Maybe (Html msg)
viewSegment frame segment =
    Dict.get segment.key frame.events
        |> Maybe.map
            (\p ->
                let
                    -- held by the keyboard: drawn over the days it would land on
                    shift =
                        case ( frame.model.grab, segment.head ) of
                            ( Just g, True ) ->
                                if g.key == p.key then
                                    -- from where it is laid out: where it was, or where a
                                    -- carry brought it into the shown period
                                    (Date.toEpochDay (Wall.dayOf g.to.start) - Date.toEpochDay (Wall.dayOf (anchorOf g).start))
                                        * max 1 (List.length frame.config.resources)

                                else
                                    0

                            _ ->
                                0

                    lastColumn =
                        max 0 (List.length frame.columns - 1)

                    position =
                        Internal.styleVars
                            ([ ( "grid-column"
                               , String.fromInt (clamp 0 lastColumn (segment.first + shift) + 1)
                                    ++ " / "
                                    ++ String.fromInt (clamp 0 lastColumn (segment.last + shift) + 2)
                               )
                             , ( "grid-row", String.fromInt (segment.lane + 1) )
                             ]
                                ++ Ink.eventVars p.extra.color
                            )

                    classes =
                        eventClasses frame p
                            ++ [ "klar-time-grid__event--bar"
                               , if segment.continuesBefore then
                                    "klar-time-grid__event--continues-before"

                                 else
                                    ""
                               , if segment.continuesAfter then
                                    "klar-time-grid__event--continues-after"

                                 else
                                    ""
                               ]
                in
                if segment.head then
                    eventButton frame p classes position (segment.continuesAfter || segment.continuesBefore) False ""

                else
                    Html.div
                        [ Internal.cls (classes ++ [ "klar-time-grid__event--piece" ])
                        , position
                        , Attr.attribute "aria-hidden" "true"
                        , Attr.attribute "data-key" p.key
                        ]
                        (eventContent frame p "")
            )


eventButton : Frame id msg -> Prepared id -> List String -> Html.Attribute msg -> Bool -> Bool -> String -> Html msg
eventButton frame p classes position continues endShown shownTime =
    let
        model =
            frame.model

        spot =
            Dict.get p.key frame.spotOf

        handle =
            -- the pointer's resize handle (a press on it is read by the body's handler)
            if endShown && (Maybe.map .movable spot == Just True) then
                [ Html.span [ Internal.cls [ "klar-time-grid__handle" ], Attr.attribute "aria-hidden" "true" ] [] ]

            else
                []

        barMark =
            if List.member "klar-time-grid__event--bar" classes then
                [ Html.span [ Attr.attribute "id" (Core.barMarkId (Core.eventDomId model.id p.key)), Attr.hidden True ] [] ]

            else
                []

        internalKeys =
            case spot of
                Just s ->
                    List.map (Tuple.mapSecond frame.toMsg) (Core.eventKeys frame.context model s)

                Nothing ->
                    []

        openKeys =
            case ( openMsg frame.config p, model.grab ) of
                ( Just open, Nothing ) ->
                    [ ( "Enter", open ) ]

                _ ->
                    []

        menu =
            menuOpeners frame.toMsg frame.config model p
    in
    Html.button
        ([ Attr.type_ "button"
         , Attr.attribute "id" (Core.eventDomId model.id p.key)
         , Internal.cls classes
         , position
         , Attr.tabindex
            (if frame.eventStop == Just p.key then
                0

             else
                -1
            )
         , Attr.attribute "aria-label" (eventLabel frame p continues)
         , Attr.attribute "aria-describedby" (Core.helpId model.id)
         , Attr.attribute "data-key" p.key
         , Events.onFocus (frame.toMsg (GrabMsg (Core.EventFocus p.key)))
         , -- Tab, or a click elsewhere, puts a held event back
           Internal.attrIf (Maybe.map .key model.grab == Just p.key) (Event.onBlur (Decode.succeed (frame.toMsg (GrabMsg Core.GrabLeave))))
         , Internal.attrMaybe Events.onClick (openMsg frame.config p)
         , onVisualKeys (internalKeys ++ openKeys ++ menu.keys)
         ]
            ++ menu.attrs
        )
        (eventContent frame p shownTime ++ handle ++ barMark)


{-| The items of an event's actions menu (`TimeGrid.menu`): none for an event without
an id of the application (a grab's carried copy) or without a menu.
-}
menuItems : Core.Config id msg -> Prepared id -> List (Menu.Item msg)
menuItems config p =
    case ( config.menu, p.id ) of
        ( Just itemsOf, Just id ) ->
            itemsOf id

        _ ->
            []


{-| What opens the actions menu of an event that has items, unless an event is held
or dragged: the context menu key and Shift+F10 on `keydown` (`keys`, bound with the
event's other keys), and a `contextmenu` event (`attrs`): a right click, and the keys
in a browser that sends one for them.

Browsers send that `contextmenu` at different times: Chrome on Linux and macOS right
after the key's `keydown`, Chrome on Windows after the context menu key's `keyup`,
Safari not at all. The `keydown` binding opens the menu everywhere and takes the key
(its default is prevented), so no `contextmenu` follows it; the `keyup` that Windows
answers with one is taken by `viewMenu`, which has the focus by then. A `contextmenu`
that still reaches the event while its menu is on its way is dropped
(`Core.MenuOpen`), so one press opens one menu.

Not a finger: a long press on an event picks it up (`Klar.TimeGrid.Drag`), and the body
keeps the browser's menu from it; not a right click with Shift held, which keeps the
browser's menu (as `Klar.ContextMenu`).

-}
menuOpeners : (Msg -> msg) -> Core.Config id msg -> Core.Model -> Prepared id -> { keys : List ( String, msg ), attrs : List (Html.Attribute msg) }
menuOpeners toMsg config model p =
    if model.grab == Nothing && model.drag == Core.Idle && not (List.isEmpty (menuItems config p)) then
        let
            open =
                toMsg (Core.MenuOpen p.key)
        in
        { keys = [ ( "Shift+F10", open ), ( "ContextMenu", open ) ]
        , attrs =
            [ Event.custom "contextmenu"
                (Decode.map3
                    (\pointer shift button ->
                        { touch = pointer == "touch", browserMenu = shift && button == 2 }
                    )
                    (Decode.oneOf [ Decode.field "pointerType" Decode.string, Decode.succeed "" ])
                    (Decode.oneOf [ Decode.field "shiftKey" Decode.bool, Decode.succeed False ])
                    (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
                    |> Decode.andThen
                        (\e ->
                            if e.touch || e.browserMenu then
                                Decode.fail "a finger, or the browser's own menu"

                            else
                                Decode.succeed { message = open, stopPropagation = True, preventDefault = True }
                        )
                )
            , Attr.attribute "aria-keyshortcuts" "Shift+F10"
            ]
        }

    else
        { keys = [], attrs = [] }


{-| The actions menu of the events, drawn once (nothing while it is closed), named
after the event it was opened for. Its items are made from the event's id (read back
from its key with the `Ids` of `remote`) when it is drawn, so a refresh that takes the
event away while its menu is open leaves the menu as it is, with the focus in it,
until it is closed (the application's items then act on an id it no longer shows).
The view cannot close a menu, and it never takes the focus from under the person.
-}
viewMenu : (Msg -> msg) -> Core.Config id msg -> Core.Model -> Texts -> Dict String (Prepared id) -> Html msg
viewMenu toMsg config model t events =
    case ( ContextMenu.target model.menu, config.menu, config.events ) of
        ( Just key, Just itemsOf, Just given ) ->
            case Ids.fromKey given.ids key of
                Just id ->
                    menuKeys toMsg <|
                        ContextMenu.view (toMsg << Core.MenuMsg)
                            (ContextMenu.settings config.settings
                                :: (case Dict.get key events of
                                        Just p ->
                                            [ ContextMenu.ariaLabel (t.eventActions p.title) ]

                                        Nothing ->
                                            []
                                   )
                            )
                            (\_ -> itemsOf id)
                            model.menu

                Nothing ->
                    Html.text ""

        _ ->
            Html.text ""


{-| Around the open menu (a box of `display: contents`): the menu keys pressed in it
change nothing. Their `keydown` (Linux, macOS) and the context menu key's `keyup`
(Windows) are taken, so the browser sends no `contextmenu`, which would close the menu
(`ContextMenu.view`): a press of the key that opened the menu, its `keyup` included,
leaves that menu open, the same on every system. Escape closes it.
-}
menuKeys : (Msg -> msg) -> Html msg -> Html msg
menuKeys toMsg menu =
    let
        taken bindings =
            Internal.keyEvent
                |> Decode.andThen
                    (\e ->
                        case Internal.binding e bindings of
                            Just m ->
                                Decode.succeed ( m, True )

                            Nothing ->
                                Decode.fail "another key"
                    )

        nothing =
            toMsg Core.NoOp
    in
    Html.div
        [ Internal.cls [ "klar-time-grid__menu-keys" ]
        , Event.preventDefaultOn "keydown" (taken [ ( "ContextMenu", nothing ), ( "Shift+F10", nothing ) ])
        , Event.preventDefaultOn "keyup" (taken [ ( "ContextMenu", nothing ) ])
        ]
        [ menu ]


{-| Where the keyboard holds an event (its first piece only): its place and the index
of the column it would land in.
-}
grabbedAt : Frame id msg -> String -> Bool -> Maybe ( Core.Place, Int )
grabbedAt frame key firstPiece =
    case frame.model.grab of
        Just g ->
            if g.key == key && firstPiece then
                let
                    day =
                        Wall.dayOf g.to.start

                    withResources =
                        frame.config.resources /= []
                in
                frame.columns
                    |> List.indexedMap Tuple.pair
                    |> List.filter (\( _, col ) -> col.date == day && (not withResources || col.resource == g.to.resource))
                    |> List.head
                    |> Maybe.map (\( c, _ ) -> ( g.to, c ))

            else
                Nothing

        Nothing ->
            Nothing


eventContent : Frame id msg -> Prepared id -> String -> List (Html msg)
eventContent _ p shownTime =
    [ Html.span [ Internal.cls [ "klar-time-grid__event-title" ] ] [ Html.text p.title ]
    , if shownTime == "" then
        Html.text ""

      else
        Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ] [ Html.text shownTime ]
    , case p.extra.detail of
        Just detail ->
            Html.span [ Internal.cls [ "klar-time-grid__event-detail" ] ] [ Html.text detail ]

        Nothing ->
            Html.text ""
    ]


eventClasses : Frame id msg -> Prepared id -> List String
eventClasses frame p =
    [ "klar-time-grid__event"
    , case p.extra.tone of
        Just tone ->
            "klar-time-grid__event--" ++ Internal.toneSuffix tone

        Nothing ->
            ""
    , case p.extra.category of
        Just n ->
            "klar-time-grid__event--category-" ++ String.fromInt (clamp 1 8 n)

        Nothing ->
            ""
    , flag (p.extra.color /= Nothing) "klar-time-grid__event--color"
    , flag p.extra.tentative "klar-time-grid__event--tentative"
    , flag p.extra.declined "klar-time-grid__event--declined"
    , flag p.extra.cancelled "klar-time-grid__event--cancelled"
    , flag p.extra.pending "klar-time-grid__event--pending"
    , flag (p.extra.locked || frame.config.readOnly) "klar-time-grid__event--locked"
    , flag (Maybe.map .key frame.model.grab == Just p.key) "klar-time-grid__event--grabbed"
    , flag (draggedKey frame.model == Just p.key) "klar-time-grid__event--dragged"
    , flag (ContextMenu.target frame.model.menu == Just p.key) "klar-time-grid__event--menu-open"
    ]


flag : Bool -> String -> String
flag on name =
    if on then
        name

    else
        ""


{-| The button of a day header or of a month's day number (`TimeGrid.onOpenDay`),
`Nothing` without it. Not a Tab stop, so the grid keeps its Tab stops: the focused
slot or day opens its day with Shift+Enter (`openDayKeys`). Its name starts with the
text it shows (`visible`, WCAG 2.5.3, so speech input can say it), then "Open" and the
whole day: "Mo 14, Open Monday 14 December". `attributes` are added (the month's focus
and key handling).
-}
openDayButton :
    Core.Config id msg
    -> Texts
    -> { date : Date, visible : String, classes : List String, attributes : List (Html.Attribute msg), content : List (Html msg) }
    -> Maybe (Html msg)
openDayButton config t b =
    config.onOpenDay
        |> Maybe.map
            (\toMsg ->
                Html.button
                    ([ Attr.type_ "button"
                     , Internal.cls b.classes
                     , Attr.tabindex -1
                     , Attr.attribute "aria-label" (b.visible ++ ", " ++ t.openDay (Core.dayLabel (Settings.locale config.settings) b.date))
                     , Events.onClick (toMsg b.date)
                     ]
                        ++ b.attributes
                    )
                    b.content
            )


{-| Shift+Enter, which opens the day of the focused slot or day (`TimeGrid.onOpenDay`).
-}
openDayKeys : Core.Config id msg -> Date -> List ( String, msg )
openDayKeys config date =
    case config.onOpenDay of
        Just toMsg ->
            [ ( "Shift+Enter", toMsg date ) ]

        Nothing ->
            []


{-| The time written in a piece: the range, or where it was cut at the shown hours.
-}
pieceTime : Frame id msg -> Prepared id -> Layout.Piece -> String
pieceTime frame p piece =
    case p.when of
        TimedAt w ->
            let
                start =
                    Core.timeText frame.settings w.start

                end =
                    Core.timeText frame.settings w.end
            in
            if piece.cutTop && not piece.continuesBefore then
                frame.t.starts start

            else if piece.cutBottom && not piece.continuesAfter then
                frame.t.ends end

            else
                start ++ "–" ++ end

        AllDayOn _ ->
            ""


{-| The spoken name of an event: title, day and time (with the offset in a repeated
hour), resource, detail, and the words for its state.
-}
eventLabel : Frame id msg -> Prepared id -> Bool -> String
eventLabel frame p continues =
    let
        t =
            frame.t

        when =
            case p.when of
                TimedAt w ->
                    let
                        startDay =
                            Date.fromPosix frame.zone w.start

                        endDay =
                            Date.fromPosix frame.zone w.end
                    in
                    if startDay == endDay then
                        Core.dayLabel frame.locale startDay ++ ", " ++ Core.timeText frame.settings w.start ++ " " ++ t.to ++ " " ++ Core.timeText frame.settings w.end

                    else
                        Core.dayLabel frame.locale startDay
                            ++ ", "
                            ++ Core.timeText frame.settings w.start
                            ++ " "
                            ++ t.to
                            ++ " "
                            ++ Core.dayLabel frame.locale endDay
                            ++ ", "
                            ++ Core.timeText frame.settings w.end

                AllDayOn d ->
                    if d.from == d.to then
                        Core.dayLabel frame.locale d.from ++ ", " ++ t.allDayWords

                    else
                        Core.dayLabel frame.locale d.from ++ " " ++ t.to ++ " " ++ Core.dayLabel frame.locale d.to ++ ", " ++ t.allDayWords

        resource =
            p.extra.resource
                |> Maybe.andThen (\key -> List.filter (\r -> r.key == key) frame.config.resources |> List.head)
                |> Maybe.map .label
                |> Maybe.withDefault ""
    in
    [ p.title
    , when
    , resource
    , Maybe.withDefault "" p.extra.detail
    , flag p.extra.tentative t.tentative
    , flag p.extra.declined t.declined
    , flag p.extra.cancelled t.cancelled
    , flag p.extra.locked t.readOnly
    , flag p.extra.pending t.saving
    , flag continues t.continues
    ]
        |> List.map String.trim
        |> List.filter (not << String.isEmpty)
        |> String.join ", "


{-| The now line in today's columns when now is inside the shown hours. Its time is
`viewNowLabel`. Hidden from screen readers (today's header says `aria-current`).
-}
viewNow : Frame id msg -> Shown -> Html msg
viewNow frame col =
    case nowMinute frame col of
        Just minute ->
            Html.div
                [ Internal.cls [ "klar-time-grid__now" ]
                , Attr.attribute "aria-hidden" "true"
                , Internal.styleVars [ ( "--klar-time-grid-top", slots frame (minute - frame.hours.from) ) ]
                ]
                []

        Nothing ->
            Html.text ""


{-| The time of the now line, once, over the hours: they stay while the columns scroll
sideways, so it is not in the column of today. The label of an hour that it would lie on is
covered for as long as it does: two times on top of each other read as neither. Only the
stylesheet knows how high a slot is, so it also decides whether they meet.
-}
viewNowLabel : Frame id msg -> List (Html msg)
viewNowLabel frame =
    case ( Settings.now frame.settings, frame.columns |> List.filterMap (nowMinute frame) |> List.head ) of
        ( Just now, Just minute ) ->
            let
                gutter class at vars child =
                    Html.div
                        [ Internal.cls [ class ]
                        , Attr.attribute "aria-hidden" "true"
                        , Internal.styleVars (( "--klar-time-grid-top", slots frame (at - frame.hours.from) ) :: vars)
                        ]
                        [ child ]

                cover hour =
                    gutter "klar-time-grid__now-hour"
                        hour
                        [ ( "--klar-time-grid-after", slots frame (minute - hour) ) ]
                        (Html.span [ Internal.cls [ "klar-time-grid__now-cover" ] ] [])

                before =
                    (minute // 60) * 60
            in
            List.map cover (List.filter (\hour -> hour < frame.hours.to) [ before, before + 60 ])
                ++ [ gutter "klar-time-grid__now-gutter" minute [] (Html.span [ Internal.cls [ "klar-time-grid__now-label" ] ] [ Html.text (Settings.time frame.settings now) ]) ]

        _ ->
            []


{-| The minute of the day it is now, in a column of today, when the shown hours hold it.
-}
nowMinute : Frame id msg -> Shown -> Maybe Int
nowMinute frame col =
    case Settings.now frame.settings of
        Just now ->
            let
                wall =
                    Wall.minute frame.zone now

                minute =
                    Wall.minuteOfDay wall
            in
            if Wall.dayOf wall == col.date && frame.hours.from <= minute && minute < frame.hours.to then
                Just minute

            else
                Nothing

        Nothing ->
            Nothing


{-| The window layer of a mouse drag: one cursor and no text selection over the whole
page, and the moves and the release over it reach the body's handlers. A finger keeps
its events on the element it touched, so it has no layer. Always a child of the body
(an empty text when not dragging), so the canvas before it is never rebuilt.
-}
viewLayer : Frame id msg -> Html msg
viewLayer frame =
    case frame.model.drag of
        Core.Dragging d ->
            if Drag.waitsForLongPress d.press then
                Html.text ""

            else
                Html.div
                    [ Internal.cls
                        [ "klar-time-grid__layer"
                        , case d.press.gesture of
                            Drag.Creating ->
                                "klar-time-grid__layer--create"

                            Drag.Moving _ ->
                                ""

                            Drag.Resizing _ ->
                                "klar-time-grid__layer--resize"
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    []

        _ ->
            Html.text ""


{-| Where a pointer move or resize would land, in the column it would land in, with
its time; the event itself stays dimmed where it is until the application moves it.
Create needs none: its selection is drawn on the cells.
-}
viewPreview : Frame id msg -> Int -> Html msg
viewPreview frame c =
    case frame.model.drag of
        Core.Dragging d ->
            case d.target of
                Just (Drag.Placing place) ->
                    let
                        day =
                            Wall.dayOf place.start

                        withResources =
                            frame.config.resources /= []

                        here =
                            List.drop c frame.columns
                                |> List.head
                                |> Maybe.map (\col -> col.date == day && (not withResources || col.resource == place.resource))
                                |> Maybe.withDefault False

                        top =
                            clamp frame.hours.from frame.hours.to (Wall.minuteOfDay place.start)

                        bottom =
                            clamp top frame.hours.to (top + (place.end - place.start))

                        times =
                            Drag.when d.press (Drag.Placing place)
                    in
                    if here then
                        Html.div
                            [ Internal.cls [ "klar-time-grid__preview" ]
                            , Attr.attribute "aria-hidden" "true"
                            , Internal.styleVars
                                [ ( "--klar-time-grid-top", slots frame (top - frame.hours.from) )
                                , ( "--klar-time-grid-size", slots frame (max frame.slot (bottom - top)) )
                                ]
                            ]
                            [ Html.span [ Internal.cls [ "klar-time-grid__event-time" ] ]
                                [ Html.text (Core.timeText frame.settings times.start ++ "–" ++ Core.timeText frame.settings times.end) ]
                            ]

                    else
                        Html.text ""

                _ ->
                    Html.text ""

        _ ->
            Html.text ""
