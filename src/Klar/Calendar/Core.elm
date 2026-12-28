module Klar.Calendar.Core exposing (..)

{-| The implementation of the calendar. It is not exposed: `Klar.Calendar` is
its public face and carries the documentation, and its types are aliases of the
types defined here. Klar.DatePicker and Klar.DateRangePicker use
`updateWithEvent`, which also says what the user just picked, so that a popup
can close on a pick (picking the day that is already chosen changes nothing an
application could compare). An application compares `value` or `range` before
and after `update` instead, so the event is not part of the public API.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Calendar.DayView exposing (..)
import Klar.Calendar.Grid exposing (..)
import Klar.Calendar.PanelView exposing (..)
import Klar.Calendar.Texts exposing (..)
import Klar.Calendar.Types as Types exposing (Attribute(..), Bounds, Config, Ctx, Inner, MarkKind(..), Marker(..), Msg(..), Panel(..), RangeState(..), Selection(..), Span, State(..), Step(..), Strings)
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..), Tone)



-- TYPES (defined in Klar.Calendar.Types)


type alias State =
    Types.State


type alias Msg =
    Types.Msg


type alias Marker =
    Types.Marker


type alias Attribute msg =
    Types.Attribute msg



-- STATE


blank : String -> Selection -> State
blank id selection =
    State
        { id = id
        , year = Date.year fallbackDate
        , month = Date.month fallbackDate
        , months = 1
        , focus = fallbackDate
        , positioned = False
        , panel = DaysPanel
        , cursor = 1
        , selection = selection
        , hover = Nothing
        , today = Nothing
        }


init : String -> State
init id =
    blank id (SingleSelection Nothing)


initRange : String -> State
initRange id =
    blank id (RangeSelection RangeNone)


setMonths : Int -> State -> State
setMonths shown (State s) =
    State { s | months = Basics.max 1 (Basics.min 3 shown) }


value : State -> Maybe Date
value (State s) =
    case s.selection of
        SingleSelection day ->
            day

        RangeSelection _ ->
            Nothing


range : State -> Maybe ( Date, Date )
range (State s) =
    case s.selection of
        RangeSelection (RangeDone from to) ->
            Just ( from, to )

        _ ->
            Nothing


isChoosing : State -> Bool
isChoosing state =
    anchor state /= Nothing


anchor : State -> Maybe Date
anchor (State s) =
    case s.selection of
        RangeSelection (RangeChoosing first) ->
            Just first

        _ ->
            Nothing


setToday : Date -> State -> State
setToday day (State s) =
    State { s | today = Just day }


{-| Where an untouched calendar starts, as far as the state knows: the month of
today (`setToday`), or January 2000 without it. The view also moves it inside
`min` and `max` (see `effective`), which the state does not know.
-}
started : Inner -> Inner
started s =
    if s.positioned then
        s

    else
        let
            day =
                Util.clampTo (Just lowest) (Just highest) (Maybe.withDefault fallbackDate s.today)
        in
        { s | year = Date.year day, month = Date.month day, focus = day }


visibleMonth : State -> { year : Int, month : Int }
visibleMonth (State raw) =
    let
        s =
            started raw
    in
    { year = s.year, month = s.month }


visibleRange : State -> { from : Date, to : Date }
visibleRange (State raw) =
    let
        s =
            started raw

        ( lastYear, lastMonth ) =
            Util.addMonthsTo (s.months - 1) ( s.year, s.month )
    in
    { from = Util.dateOf s.year s.month 1
    , to = Util.dateOf lastYear lastMonth (Date.daysInMonth lastYear lastMonth)
    }


focusedDay : State -> Date
focusedDay (State s) =
    (started s).focus


setValue : Maybe Date -> State -> State
setValue maybeDay ((State s) as current) =
    case ( s.selection, maybeDay ) of
        ( SingleSelection _, Just day ) ->
            State
                { s
                    | selection = SingleSelection (Just day)
                    , year = Date.year day
                    , month = Date.month day
                    , focus = day
                    , positioned = True
                    , panel = DaysPanel
                }

        ( SingleSelection _, Nothing ) ->
            State { s | selection = SingleSelection Nothing }

        _ ->
            current


setRange : Maybe ( Date, Date ) -> State -> State
setRange maybeRange ((State s) as current) =
    case ( s.selection, maybeRange ) of
        ( RangeSelection _, Just ( a, b ) ) ->
            let
                ( from, to ) =
                    ordered a b
            in
            State
                { s
                    | selection = RangeSelection (RangeDone from to)
                    , year = Date.year from
                    , month = Date.month from
                    , focus = from
                    , positioned = True
                    , panel = DaysPanel
                    , hover = Nothing
                }

        ( RangeSelection _, Nothing ) ->
            State { s | selection = RangeSelection RangeNone, hover = Nothing }

        _ ->
            current


clear : State -> State
clear (State s) =
    case s.selection of
        SingleSelection _ ->
            State { s | selection = SingleSelection Nothing }

        RangeSelection _ ->
            State { s | selection = RangeSelection RangeNone, hover = Nothing }


showDate : Date -> State -> State
showDate day (State s) =
    State { s | year = Date.year day, month = Date.month day, focus = day, positioned = True, panel = DaysPanel, hover = Nothing }


showMonth : Int -> Int -> State -> State
showMonth year month (State raw) =
    let
        s =
            started raw

        day =
            Basics.min (Date.day s.focus) (Date.daysInMonth year month)
    in
    State
        { s
            | year = year
            , month = month
            , focus = Util.dateOf year month day
            , positioned = True
            , panel = DaysPanel
        }


back : State -> Maybe ( State, Cmd Msg )
back (State s) =
    backInner s


backInner : Inner -> Maybe ( State, Cmd Msg )
backInner s =
    case s.panel of
        DaysPanel ->
            Nothing

        MonthsPanel _ ->
            Just
                ( State { s | panel = DaysPanel }
                , Internal.focus (dayId s.id s.focus) Noop
                )

        YearsPanel _ ->
            Just
                ( State { s | panel = MonthsPanel s.year, cursor = s.month }
                , Internal.focus (monthPickId s.id s.month) Noop
                )


focus : State -> Cmd Msg
focus (State s) =
    Internal.focus (focusTarget (started s)) Noop


{-| The focus of a date field whose calendar is opened from code: `field` first, which
brings a field that is scrolled away into view, then the calendar
(`ChoicePopup.focusRevealing`).
-}
focusRevealing : String -> State -> Cmd Msg
focusRevealing field (State s) =
    ChoicePopup.focusRevealing { field = field, inside = focusTarget (started s) } Noop


focusTarget : Inner -> String
focusTarget s =
    case s.panel of
        DaysPanel ->
            dayId s.id s.focus

        MonthsPanel _ ->
            monthPickId s.id s.cursor

        YearsPanel _ ->
            yearPickId s.id s.cursor



-- UPDATE


{-| What the user just picked, as reported by `updateWithEvent`, for the
components that wrap a calendar (a date picker closes its popup on `DayPicked`).

  - `DayPicked day`: a day was chosen on a calendar made with `init`.
  - `RangeStarted day`: the first click on a calendar made with `initRange`.
  - `RangePicked from to`: the second click. The period is complete, and `from`
    is not after `to`.

-}
type Event
    = DayPicked Date
    | RangeStarted Date
    | RangePicked Date Date


update : Msg -> State -> ( State, Cmd Msg )
update msg state =
    let
        ( next, cmd, _ ) =
            updateWithEvent msg state
    in
    ( next, cmd )


{-| Like `update`, and also reports what the user just picked. The `Maybe Event`
is `Nothing` for every message that is not a pick (navigation, hovering, the
choosers).
-}
updateWithEvent : Msg -> State -> ( State, Cmd Msg, Maybe Event )
updateWithEvent msg ((State s) as current) =
    case msg of
        Noop ->
            ( current, Cmd.none, Nothing )

        Move bounds step moveFocus ->
            let
                moved =
                    applyStep bounds step (settle bounds s)
            in
            ( State { moved | hover = Nothing }
            , if moveFocus then
                Internal.focus (dayId s.id moved.focus) Noop

              else
                Cmd.none
            , Nothing
            )

        Pick bounds day ->
            let
                settled =
                    settle bounds s

                base =
                    { settled | hover = Nothing }
                        |> showing day

                -- A day of a neighbouring month moves the visible month, and the
                -- button that was clicked now shows another date: the browser
                -- focus follows the picked day instead.
                follow =
                    if base.year /= settled.year || base.month /= settled.month then
                        Internal.focus (dayId s.id day) Noop

                    else
                        Cmd.none
            in
            case s.selection of
                SingleSelection _ ->
                    ( State { base | selection = SingleSelection (Just day) }
                    , follow
                    , Just (DayPicked day)
                    )

                RangeSelection (RangeChoosing begin) ->
                    let
                        ( from, to ) =
                            ordered begin day
                    in
                    ( State { base | selection = RangeSelection (RangeDone from to) }
                    , follow
                    , Just (RangePicked from to)
                    )

                RangeSelection _ ->
                    ( State { base | selection = RangeSelection (RangeChoosing day) }
                    , follow
                    , Just (RangeStarted day)
                    )

        Back ->
            case backInner s of
                Just ( next, cmd ) ->
                    ( next, cmd, Nothing )

                Nothing ->
                    ( current, Cmd.none, Nothing )

        Hover day ->
            ( State { s | hover = day }, Cmd.none, Nothing )

        OpenMonths bounds year month ->
            let
                settled =
                    settle bounds s

                next =
                    { settled | panel = MonthsPanel year, cursor = month }
            in
            ( State next, Internal.focus (focusTarget next) Noop, Nothing )

        OpenYears bounds year ->
            let
                settled =
                    settle bounds s

                next =
                    { settled | panel = YearsPanel (yearPage year), cursor = year }
            in
            ( State next, Internal.focus (focusTarget next) Noop, Nothing )

        PanelStep delta ->
            let
                next =
                    case s.panel of
                        MonthsPanel _ ->
                            { s | cursor = Basics.max 1 (Basics.min 12 (s.cursor + delta)) }

                        YearsPanel _ ->
                            let
                                year =
                                    clampYear (s.cursor + delta)
                            in
                            { s | panel = YearsPanel (yearPage year), cursor = year }

                        DaysPanel ->
                            s
            in
            ( State next, Internal.focus (focusTarget next) Noop, Nothing )

        PanelEdge toEnd ->
            let
                next =
                    case s.panel of
                        MonthsPanel _ ->
                            { s
                                | cursor =
                                    if toEnd then
                                        12

                                    else
                                        1
                            }

                        YearsPanel start ->
                            { s
                                | cursor =
                                    if toEnd then
                                        clampYear (start + yearsPerPage - 1)

                                    else
                                        start
                            }

                        DaysPanel ->
                            s
            in
            ( State next, Internal.focus (focusTarget next) Noop, Nothing )

        PanelPage direction ->
            -- The previous and next buttons of a chooser: the browser focus stays on the button.
            case s.panel of
                MonthsPanel year ->
                    ( State { s | panel = MonthsPanel (clampYear (year + direction)) }, Cmd.none, Nothing )

                YearsPanel start ->
                    ( State
                        { s
                            | panel = YearsPanel (yearPage (clampYear (start + direction * yearsPerPage)))
                            , cursor = clampYear (s.cursor + direction * yearsPerPage)
                        }
                    , Cmd.none
                    , Nothing
                    )

                DaysPanel ->
                    ( current, Cmd.none, Nothing )

        PickYear year ->
            let
                next =
                    { s | panel = MonthsPanel year, cursor = s.month }
            in
            ( State next, Internal.focus (focusTarget next) Noop, Nothing )

        ChooseMonth bounds year month ->
            let
                settled =
                    settle bounds s

                delta =
                    Util.monthIndex year month - Util.monthIndex (Date.year settled.focus) (Date.month settled.focus)

                target =
                    clampDay bounds (Date.addMonths delta settled.focus)

                next =
                    { settled | panel = DaysPanel, year = year, month = month, focus = target }
            in
            ( State next, Internal.focus (dayId s.id target) Noop, Nothing )


{-| An untouched calendar starts at `startDay`. The first message settles it.
-}
settle : Bounds -> Inner -> Inner
settle bounds s =
    if s.positioned then
        s

    else
        let
            day =
                startDay bounds.today bounds.min bounds.max
        in
        { s | year = Date.year day, month = Date.month day, focus = day, positioned = True }


applyStep : Bounds -> Step -> Inner -> Inner
applyStep bounds step s =
    let
        clamped day =
            clampDay bounds day
    in
    case step of
        Page by ->
            let
                -- The buttons are disabled at the limits, so the first visible
                -- month stays between the month of `min` and the one that puts
                -- the month of `max` last.
                lowestFirst =
                    Util.monthIndex (Date.year bounds.min) (Date.month bounds.min)

                highestFirst =
                    Basics.max lowestFirst (Util.monthIndex (Date.year bounds.max) (Date.month bounds.max) - (s.months - 1))

                ( year, month ) =
                    Util.monthOfIndex (Basics.max lowestFirst (Basics.min highestFirst (Util.monthIndex s.year s.month + by)))
            in
            { s
                | year = year
                , month = month
                , focus = clamped (Date.addMonths (Util.monthIndex year month - Util.monthIndex s.year s.month) s.focus)
            }

        ByDays n ->
            showing (clamped (Date.addDays n s.focus)) s

        WeekStart ->
            showing (clamped (Util.startOfWeek bounds.firstDay s.focus)) s

        WeekEnd ->
            showing (clamped (Util.endOfWeek bounds.firstDay s.focus)) s

        ByMonths n ->
            showing (clamped (Date.addMonths n s.focus)) s

        GoTo day ->
            showing (clamped day) s


{-| Focus on a day, scrolling the visible months just far enough to show it.
-}
showing : Date -> Inner -> Inner
showing target s =
    let
        span =
            s.months

        first =
            Util.monthIndex s.year s.month

        wanted =
            Util.monthIndex (Date.year target) (Date.month target)

        newFirst =
            if wanted < first then
                wanted

            else if wanted > first + span - 1 then
                wanted - (span - 1)

            else
                first

        ( year, month ) =
            Util.monthOfIndex newFirst
    in
    { s | year = year, month = month, focus = target, positioned = True }



-- ATTRIBUTES


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { today = Nothing
        , min = Nothing
        , max = Nothing
        , disabledWhen = \_ -> False
        , weekNumbers = False
        , todayButton = False
        , marks = Remote.Loaded []
        , fromBackend = False
        , freshness = Freshness.Fresh
        , onRetry = Nothing
        , settings = Settings.default
        , locale = Locale.default
        , size = Medium
        , ariaLabel = Nothing
        , maxRangeDays = Nothing
        , announce = True
        }
        attributes


{-| For a component that announces the selection itself (Klar.DateRangePicker
has a status line of its own): the calendar's own spoken status stays silent.
-}
silent : Attribute msg
silent =
    Attribute (\config -> { config | announce = False })


{-| Today for a component that wraps a calendar and takes today as an attribute
of its own (Klar.DatePicker, Klar.DateRangePicker): it wins over the `setToday`
of the state. An application gives today with `setToday`.
-}
today : Date -> Attribute msg
today day =
    Attribute (\config -> { config | today = Just day })


min : Date -> Attribute msg
min day =
    Attribute (\config -> { config | min = Just day })


max : Date -> Attribute msg
max day =
    Attribute (\config -> { config | max = Just day })


disabledWhen : (Date -> Bool) -> Attribute msg
disabledWhen predicate =
    Attribute (\config -> { config | disabledWhen = predicate })


weekNumbers : Attribute msg
weekNumbers =
    Attribute (\config -> { config | weekNumbers = True })


todayButton : Attribute msg
todayButton =
    Attribute (\config -> { config | todayButton = True })


locale : Locale -> Attribute msg
locale lang =
    Attribute (\config -> { config | locale = lang })


size : Size -> Attribute msg
size option =
    Attribute (\config -> { config | size = option })


ariaLabel : String -> Attribute msg
ariaLabel text =
    Attribute (\config -> { config | ariaLabel = Just text })


maxRangeDays : Int -> Attribute msg
maxRangeDays days =
    Attribute (\config -> { config | maxRangeDays = Just days })


markers : List Marker -> Attribute msg
markers list =
    Attribute (\config -> { config | marks = Remote.Loaded list, fromBackend = False, freshness = Freshness.Fresh })


remote : Remote (List Marker) -> Attribute msg
remote data =
    let
        ( current, freshness ) =
            Freshness.settle data
    in
    Attribute (\config -> { config | marks = current, fromBackend = True, freshness = freshness })


onRetry : msg -> Attribute msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


settings : Settings -> Attribute msg
settings value_ =
    Attribute
        (\config ->
            { config
                | settings = value_
                , locale = Settings.locale value_
                , today =
                    case Settings.today value_ of
                        Just day ->
                            Just day

                        Nothing ->
                            config.today
            }
        )


dot : Date -> Tone -> String -> Marker
dot day tone tooltip =
    Marker day (Dot tone) tooltip


count : Date -> Int -> String -> Marker
count day n tooltip =
    Marker day (Count n) tooltip


view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State raw) =
    let
        given =
            configure attributes

        edges =
            limits given.min given.max

        -- Every check below sees the limits with 0001-01-01 and 9999-12-31 in
        -- them, and today from the state unless a wrapping component gives it.
        config =
            { given
                | min = Just edges.min
                , max = Just edges.max
                , today =
                    case given.today of
                        Just _ ->
                            given.today

                        Nothing ->
                            raw.today
            }

        s =
            effective config raw

        ctx =
            { toMsg = toMsg
            , config = config
            , bounds =
                { today = config.today
                , min = edges.min
                , max = edges.max
                , firstDay = Locale.firstDayOfWeek config.locale
                }
            , s = s
            , text = strings config.locale
            , marks = markerIndex (visibleMarkers (Remote.withDefault [] config.marks) s)
            , span = selectionSpan s
            }
    in
    Html.div
        [ Internal.cls
            [ "klar-calendar"
            , "klar-calendar--" ++ Internal.sizeSuffix config.size
            , if s.months > 1 then
                "klar-calendar--multi"

              else
                ""
            , if config.weekNumbers then
                "klar-calendar--weeks"

              else
                ""
            , if Freshness.busy config.freshness then
                "klar-calendar--refreshing"

              else
                ""
            ]
        , Attr.id s.id
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (Maybe.withDefault ctx.text.calendar config.ariaLabel)
        ]
        [ case s.panel of
            DaysPanel ->
                Html.div [ Internal.cls [ "klar-calendar__body" ] ]
                    [ viewDays ctx
                    , viewTodayButton ctx
                    , if config.fromBackend then
                        -- (live region in DayView.viewMarksStatus) config.fromBackend is set by the application and does not change while the calendar is on screen
                        viewMarksStatus ctx

                      else
                        Html.text ""
                    ]

            MonthsPanel year ->
                viewMonths ctx year

            YearsPanel start ->
                viewYears ctx start

        -- klar-live: verified config.announce is set by the application and does not change while the calendar is on screen
        , if config.announce then
            Html.div
                [ Internal.cls [ "klar-sr-only" ]
                , Attr.id (s.id ++ "-announce")
                , Attr.attribute "aria-live" "polite"
                , Attr.attribute "aria-atomic" "true"
                ]
                [ Html.text (announcement config.locale ctx.text s) ]

          else
            Html.text ""
        ]
