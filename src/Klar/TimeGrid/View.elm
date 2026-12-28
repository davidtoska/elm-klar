module Klar.TimeGrid.View exposing
    ( Prepared
    , Texts
    , carriedCopy
    , flag
    , focusLeft
    , menuHelp
    , menuOpeners
    , onVisualKeys
    , openDayButton
    , openDayKeys
    , openMsg
    , prepare
    , remoteFor
    , texts
    , uniqueEvents
    , view
    , viewMenu
    , watchGrab
    )

{-| The markup of `Klar.TimeGrid`. Not exposed. A month span is drawn by
`Klar.TimeGrid.MonthView`, which shares the parts on the second line of the exposing
list.

The root is `Freshness.region` with the grid's id, the same element in every state of
the data, so `Klar.focus id` after Try again lands on it. Inside it: the help line
(every surface is described by it), developer warnings, and `Freshness.wrap` around
the status line and the body, in every state (the same elements loading, failed and
with data, so a focused slot or event keeps the focus when the data comes or goes).

The body is one scrolling box with two layers in the same grid area, in DOM order:

1.  the events layer (`klar-time-grid__events`): the all-day bars, then one
    `role=group` per column with the timed events placed by `Layout`, and the now
    line. One roving Tab stop for all events.
2.  the slot grid (`role=grid`): a header row of `columnheader`s, the all-day row, and
    one `row` per slot with a `rowheader` (the time) and a `gridcell` per column. One
    roving Tab stop; focus is followed with one delegated `focusin` handler that reads
    the cell's `data-column` and `data-minute`, not a handler per cell.

The events layer is positioned over the slot grid; both use the same column template
(the gutter, then equal columns) and the same row heights from tokens, so an event's
place is `top` and `size` in slots and `x` and `w` as fractions of its column.

The pointer (`Klar.TimeGrid.Drag`) has one delegated `pointerdown` handler on the
body, which walks up from the target to a slot cell or an event button and reads
their data attributes and offsets (`pressDecoder`); while a press or a drag goes on,
the body also follows the moves, the release, its own scroll and Escape
(`pointerHooks`). A mouse drag adds a transparent window layer as the body's last
child (`viewLayer`), so the canvas is never rebuilt; a move or resize draws its
preview in the column it would land in (`viewPreview`) and dims the event, and a
create draws its selection on the cells, as the keyboard's.

The events' state is drawn the same way in every state of the `Remote`: loading
(said, the events layer busy), failed (said, the status line with Try again from
`onRetry`), empty (said quietly), and the data fresh, refreshing or old inside
`Freshness.wrap`. Data for another range than the one shown is loading
(`remoteFor`). The root's live region says the state with the period when it just
moved, or a gesture's step (`Core.liveText`).

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid.Core as Core exposing (Config, Event(..), Msg(..), Placement(..), State(..))
import Klar.TimeGrid.Layout as Layout
import Klar.TimeGrid.Span as Span
import Klar.TimeGrid.View.Data as Data exposing (Frame, Off(..), columnsOf, looksLikeHours, moreSpots, mostColumns, orderSpots, placeBackdrops, placeBars, placeTimed, resourceHoursMistakes, spotsOf, unplacedCount, validWorking)
import Klar.TimeGrid.View.Events as Events exposing (allDayLanes, viewEvents, viewLayer)
import Klar.TimeGrid.View.Grid exposing (viewGrid)
import Klar.TimeGrid.View.Pointer as Pointer exposing (Hit(..), dragging, pointerHooks)
import Klar.TimeGrid.Wall as Wall
import Set
import Time


type alias Prepared id =
    Data.Prepared id


type alias Texts =
    Data.Texts


openMsg : Config id msg -> Prepared id -> Maybe msg
openMsg =
    Data.openMsg


prepare : Config id msg -> List (Event id) -> List (Prepared id)
prepare =
    Data.prepare


remoteFor : Config id msg -> { from : Date, to : Date } -> Remote (List (Event id))
remoteFor =
    Data.remoteFor


texts : Locale -> Texts
texts =
    Data.texts


uniqueEvents : List (Prepared id) -> ( Dict String (Prepared id), List (Prepared id) )
uniqueEvents =
    Data.uniqueEvents


flag : Bool -> String -> String
flag =
    Events.flag


focusLeft : String -> msg -> Html.Attribute msg
focusLeft =
    Events.focusLeft


watchGrab : (Msg -> msg) -> Core.Model -> Html msg
watchGrab =
    Events.watchGrab


onVisualKeys : List ( String, msg ) -> Html.Attribute msg
onVisualKeys =
    Pointer.onVisualKeys


carriedCopy : Time.Zone -> Core.Model -> Maybe (Prepared id)
carriedCopy =
    Data.carriedCopy


menuOpeners : (Msg -> msg) -> Config id msg -> Core.Model -> Prepared id -> { keys : List ( String, msg ), attrs : List (Html.Attribute msg) }
menuOpeners =
    Events.menuOpeners


viewMenu : (Msg -> msg) -> Config id msg -> Core.Model -> Texts -> Dict String (Prepared id) -> Html msg
viewMenu =
    Events.viewMenu


{-| The whole grid.
-}
view : (Msg -> msg) -> Config id msg -> State -> Html msg
view toMsg config (State model) =
    let
        settings =
            config.settings

        locale =
            Settings.locale settings

        zone =
            Settings.zone settings

        slot =
            Wall.slotSize config.slotMinutes |> Maybe.withDefault 30

        hours =
            Layout.hours config.hours |> Maybe.withDefault Layout.fullDay

        range =
            Span.range model.span model.shown

        days =
            Span.dates model.span model.shown

        columns =
            columnsOf config.resources days

        -- with resources: a header row of days over one of resources
        split =
            config.resources /= []

        rows =
            List.range 0 ((hours.to - hours.from) // slot - 1)
                |> List.map (\r -> hours.from + r * slot)

        ( settled, freshness ) =
            Freshness.settle (remoteFor config range)

        -- what the status line and the live region say: a period with only background
        -- ranges has no events
        stated =
            Remote.map (List.filter (\(Event e) -> not e.extra.background)) settled

        loaded =
            case settled of
                Remote.Loaded list ->
                    prepare config list

                _ ->
                    []

        -- a grab carried into another period is drawn from the grab, in place of
        -- any event of its key, whatever the data of that period holds
        prepared =
            case carriedCopy zone model of
                Just copy ->
                    List.filter (\p -> p.key /= copy.key) loaded ++ [ copy ]

                Nothing ->
                    loaded

        -- The first event of a key wins; a second one is reported, not drawn. Background
        -- ranges share the keys of the events (a key used by both is a duplicate too).
        ( byKey, allUnique ) =
            uniqueEvents prepared

        -- background ranges are then set apart: drawn behind, never events
        ( backgrounds, unique ) =
            List.partition (\p -> p.extra.background) allUnique

        events =
            Dict.filter (\_ p -> not p.extra.background) byKey

        heldKey =
            Maybe.map .key model.grab

        -- the event of the last finished move or resize (keyboard or pointer, whose
        -- focus comes back to it once it is drawn) is never put behind "+n": it takes
        -- the last drawn column of its cluster and an event there goes behind "+n".
        -- Not the event with the focus: a focus change (a press that starts a drag)
        -- would then lay the cluster out again under the pointer.
        placeAndLimit list =
            placeTimed zone hours slot columns (config.resources /= []) list
                |> Layout.limitKeeping
                    { last = Maybe.andThen .event model.finished
                    , first = List.filter (\p -> p.extra.keepInSight) list |> List.map .key |> Set.fromList
                    }
                    (mostColumns (List.length columns))

        -- the held event is always drawn (it has the focus, and its keys are the only
        -- way to drop or cancel it): when its cluster would hide it behind "+n", it is
        -- laid out on its own, over the others (it is drawn where it would go anyway)
        limited =
            let
                all =
                    placeAndLimit unique
            in
            case heldKey of
                Just key ->
                    if List.any (\m -> List.member key m.keys) all.more then
                        let
                            ( held, others ) =
                                List.partition (\p -> p.key == key) unique

                            rest =
                                placeAndLimit others
                        in
                        { rest | shown = rest.shown ++ placeTimed zone hours slot columns (config.resources /= []) held }

                    else
                        all

                Nothing ->
                    all

        placed =
            limited.shown

        allSegments =
            placeBars zone range columns config.resources unique

        allLanes =
            List.foldl (\s m -> max m (s.lane + 1)) 0 allSegments

        -- more than `allDayLanes` lanes: the rest is behind "+n more", which takes a
        -- lane of its own (and stays to close the row again)
        allDayToggle =
            allLanes > allDayLanes

        -- a held bar in a lane the closed row would hide opens the row while it is held
        heldBarHidden =
            List.any (\s -> Just s.key == heldKey && s.lane >= allDayLanes) allSegments

        segments =
            if allDayToggle && not model.allDayOpen && not heldBarHidden then
                List.filter (\s -> s.lane < allDayLanes) allSegments

            else
                allSegments

        hiddenBars =
            allSegments
                |> List.filter (\s -> s.lane >= allDayLanes && s.head)
                |> List.length

        lanes =
            List.foldl (\s m -> max m (s.lane + 1)) 0 segments
                + (if allDayToggle then
                    1

                   else
                    0
                  )

        skippedByColumn =
            List.indexedMap (\c col -> ( c, Wall.skipped zone col.date )) columns
                |> Dict.fromList

        skippedAt c minute =
            Dict.get c skippedByColumn
                |> Maybe.withDefault []
                |> List.any (\r -> r.from <= minute && minute < r.to)

        spots =
            spotsOf zone config events placed segments
                ++ moreSpots columns events limited.more
                |> orderSpots

        context =
            { columns = List.map (\col -> { date = col.date, resource = col.resource }) columns
            , slot = slot
            , hours = hours
            , zone = zone
            , today = Settings.today settings
            , readOnly = config.readOnly
            , creatable = config.creatable
            , spots = spots
            , skipped = skippedAt
            }

        frame =
            { toMsg = toMsg
            , config = config
            , model = model
            , settings = settings
            , locale = locale
            , zone = zone
            , t = texts locale
            , slot = slot
            , hours = hours
            , columns = columns
            , rows = rows
            , events = events
            , placed = placed
            , more = limited.more
            , segments = segments
            , lanes = lanes
            , allDayToggle =
                if allDayToggle then
                    Just hiddenBars

                else
                    Nothing
            , context = context
            , slotStop = Core.slotTabStop context model
            , eventStop = Core.eventTabStop context model
            , today = Settings.today settings
            , spotOf = Dict.fromList (List.map (\s -> ( s.key, s )) spots)
            , skippedRanges = skippedByColumn
            , split = split
            , days = days
            , backdrops = placeBackdrops zone hours slot columns (config.resources /= []) backgrounds
            }
    in
    Freshness.region (Core.rootId model.id)
        [ Internal.cls
            [ "klar-time-grid"
            , flag (dragging model) "klar-time-grid--dragging"
            , flag split "klar-time-grid--split-head"
            , flag (not model.allDayOpen) "klar-time-grid--all-day-stays"
            ]
        , Internal.styleVars
            ([ ( "--klar-time-grid-columns", String.fromInt (max 1 (List.length columns)) )
             , ( "--klar-time-grid-rows", String.fromInt (List.length rows) )
             , ( "--klar-time-grid-lanes", String.fromInt (max 1 lanes) )
             ]
                ++ (case config.maxHeight of
                        Just h ->
                            [ ( "--klar-time-grid-max-h", Internal.px h ) ]

                        Nothing ->
                            []
                   )
            )
        ]
        (spokenText frame stated)
        (Html.p [ Attr.attribute "id" (Core.helpId model.id), Internal.cls [ "klar-time-grid__help" ] ]
            [ Html.text
                (frame.t.help
                    { opens = config.onOpen /= Nothing
                    , moves = not config.readOnly
                    , creates = not config.readOnly && config.creatable
                    }
                    ++ openDayHelp config frame.t.openDayHelp
                    ++ menuHelp config frame.t
                )
            ]
            :: List.map (\w -> Html.p [ Internal.cls [ "klar-time-grid__warning" ] ] [ Html.text w ])
                (warnings frame (List.length prepared /= Dict.size byKey) (unplacedCount config.resources (unique ++ backgrounds)))
            ++ [ Freshness.wrap
                    { locale = locale, settings = settings, onRetry = config.onRetry, inline = False }
                    [ Internal.cls [ "klar-time-grid__frame" ] ]
                    freshness
                    [ viewStatus frame stated
                    , Html.div
                        (Attr.attribute "id" (Core.bodyId model.id)
                            :: Internal.cls [ "klar-time-grid__body" ]
                            -- not a Tab stop: it keeps the focus, and so Escape, while a
                            -- mouse drag held past the edge shows another period
                            :: Attr.tabindex -1
                            :: pointerHooks frame
                        )
                        [ Html.div [ Internal.cls [ "klar-time-grid__canvas" ] ]
                            [ viewEvents frame settled freshness
                            , viewGrid frame
                            ]
                        , viewLayer frame
                        ]
                    ]

               -- outside the body, so a press in the menu is never a press on the grid
               , Events.viewMenu toMsg config model frame.t events
               , watchGrab toMsg model
               ]
        )


{-| The help line's sentence on the actions menu, when there is a `TimeGrid.menu`.
-}
menuHelp : Config id msg -> Texts -> String
menuHelp config t =
    case config.menu of
        Just _ ->
            " " ++ t.menuHelp

        Nothing ->
            ""


{-| The help line's sentence on Shift+Enter, when there is a `TimeGrid.onOpenDay`.
-}
openDayHelp : Config id msg -> String -> String
openDayHelp config sentence =
    case config.onOpenDay of
        Just _ ->
            " " ++ sentence

        Nothing ->
            ""


openDayButton :
    Config id msg
    -> Texts
    -> { date : Date, visible : String, classes : List String, attributes : List (Html.Attribute msg), content : List (Html msg) }
    -> Maybe (Html msg)
openDayButton =
    Events.openDayButton


openDayKeys : Config id msg -> Date -> List ( String, msg )
openDayKeys =
    Events.openDayKeys


{-| Configuration that is wrong is shown, never guessed silently.
-}
warnings : Frame id msg -> Bool -> Int -> List String
warnings frame duplicates unplaced =
    let
        config =
            frame.config

        t =
            frame.t

        cells =
            List.length frame.rows * List.length frame.columns
    in
    List.filterMap identity
        [ if Wall.slotSize config.slotMinutes == Nothing then
            Just (t.badSlot (String.fromInt config.slotMinutes))

          else
            Nothing
        , if Layout.hours config.hours == Nothing then
            Just t.badHours

          else
            Nothing
        , if unplaced > 0 then
            Just (t.noResource (Format.int frame.locale unplaced))

          else
            Nothing
        , if duplicates then
            Just t.duplicates

          else
            Nothing
        , if List.any (\w -> not (validWorking w)) config.workingHours then
            Just t.badWorkingHours

          else
            Nothing
        , if List.any (\w -> not (validWorking w)) (List.concatMap .workingHours config.resourceWorkingHours) then
            Just t.badResourceWorkingHours

          else
            Nothing
        , if List.any looksLikeHours config.workingHours then
            Just (t.workingHoursInHours "TimeGrid.workingHours")

          else
            Nothing
        , if List.any looksLikeHours (List.concatMap .workingHours config.resourceWorkingHours) then
            Just (t.workingHoursInHours "TimeGrid.resourceWorkingHours")

          else
            Nothing
        , if (resourceHoursMistakes config).unknown then
            Just t.unknownWorkingResource

          else
            Nothing
        , if (resourceHoursMistakes config).twice then
            Just t.twiceWorkingResource

          else
            Nothing
        , if cells > 3000 then
            Just (t.tooManyCells (Format.int frame.locale cells))

          else
            Nothing
        ]


{-| What the root's live region says: the last step of a gesture, else the state of
the events (S6).
-}
spokenText : Frame id msg -> Remote (List (Event id)) -> String
spokenText frame settled =
    Core.liveText frame.locale frame.settings frame.model (remoteText frame settled)


{-| The state of the events in words (S6).
-}
remoteText : Frame id msg -> Remote (List (Event id)) -> String
remoteText frame settled =
    case settled of
        Remote.Failed problem ->
            Data.failedText frame problem

        Remote.Loaded [] ->
            case frame.config.events of
                Just _ ->
                    frame.t.empty

                Nothing ->
                    ""

        Remote.Loaded _ ->
            ""

        _ ->
            frame.t.loading


{-| The line above the body, always drawn: loading, the failure with Try again, or no
events in this period (S6).
-}
viewStatus : Frame id msg -> Remote (List (Event id)) -> Html msg
viewStatus frame settled =
    let
        t =
            frame.t
    in
    Html.div [ Internal.cls [ "klar-time-grid__status" ] ]
        (case settled of
            Remote.Failed problem ->
                [ Html.span [ Internal.cls [ "klar-time-grid__failed" ] ]
                    [ Html.text (Data.failedText frame problem) ]
                , case frame.config.onRetry of
                    Just retry ->
                        if Remote.isRetryable problem then
                            Button.view
                                [ Button.small
                                , Button.loading (Remote.isRefreshing (remoteFor frame.config (Span.range frame.model.span frame.model.shown)))
                                , Button.onClick retry
                                ]
                                t.tryAgain

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                ]

            Remote.Loaded [] ->
                case frame.config.events of
                    Just _ ->
                        [ Html.span [ Internal.cls [ "klar-time-grid__empty" ] ] [ Html.text t.empty ] ]

                    Nothing ->
                        []

            Remote.Loaded _ ->
                []

            _ ->
                [ Html.span [ Internal.cls [ "klar-time-grid__loading" ] ] [ Html.text t.loading ] ]
        )
