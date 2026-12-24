module Page.Book.Picker exposing (Model, Msg, at, init, refresh, start, update, view, zoneName)

{-| The free times of a booking page on the visitor's own clock (E2): a month with the days that have
any, the times of the chosen day, and the zone they are read in. The page of a new booking and the one
that moves a booking both draw it.
-}

import Api exposing (Failure)
import Api.PublicBooking as Public exposing (Zone)
import Copy.Book as Copy
import Html exposing (Html)
import Http
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Slots
import Task
import Time
import Zone


type alias Model =
    { path : List String
    , days : { first : Date, last : Date }
    , wanted : Maybe String
    , zoneName : String
    , zone : Maybe Time.Zone
    , zones : Remote (List Zone)
    , select : Select.State String
    , calendar : Calendar.State
    , slots : Remote (List Int)
    , chosen : Maybe Int
    }


type Msg
    = GotName Time.ZoneName
    | GotZones (Result Failure (List Zone))
    | GotZone String (Result Http.Error Time.Zone)
    | GotSlots { from : Date, to : Date } String (Result Failure (List Int))
    | CalendarMsg Calendar.Msg
    | SelectMsg (Select.Msg String)
    | Pick Int
    | Retry


init : Model
init =
    { path = []
    , days = { first = Date.fromEpochDay 0, last = Date.fromEpochDay 0 }
    , wanted = Nothing
    , zoneName = ""
    , zone = Nothing
    , zones = Remote.NotAsked
    , select = Select.init "book-zone"
    , calendar = Calendar.init "book-days"
    , slots = Remote.NotAsked
    , chosen = Nothing
    }


{-| `zone` is the zone the person chose before, or nothing for that of the browser; `fallback` is the
zone of the page, for a browser whose zone the server does not know.
-}
start : { path : List String, first : Date, last : Date, zone : Maybe String, fallback : String } -> ( Model, Cmd Msg )
start config =
    ( { init
        | path = config.path
        , days = { first = config.first, last = config.last }
        , wanted = config.zone
        , zoneName = config.fallback
        , zones = Remote.Loading
        , slots = Remote.Loading
        , calendar = Calendar.init "book-days" |> Calendar.setToday config.first
      }
    , Public.zones GotZones
    )


{-| The free times again, with nothing chosen: somebody else took the one that was.
-}
refresh : Model -> ( Model, Cmd Msg )
refresh model =
    ask { model | chosen = Nothing }


ask : Model -> ( Model, Cmd Msg )
ask model =
    case Slots.window model.days (Calendar.visibleRange model.calendar) of
        Just days ->
            ( { model | slots = Remote.refresh model.slots }, Public.slots model.path days model.zoneName (GotSlots days model.zoneName) )

        Nothing ->
            ( { model | slots = Remote.Loaded [] }, Cmd.none )


zoneName : Model -> String
zoneName =
    .zoneName


{-| A moment as the visitor reads it: "Wednesday 10 March 2027 09:00".
-}
at : Settings -> Model -> Int -> String
at settings model ms =
    let
        posix =
            Time.millisToPosix ms

        zone =
            zoneOf model
    in
    dayText (Settings.locale settings) (Date.fromPosix zone posix) ++ " " ++ Format.time zone posix


{-| "Wednesday 10 March 2027".
-}
dayText : Locale -> Date -> String
dayText l day =
    Locale.weekdayLong l (Date.weekday day) ++ " " ++ Format.dateLong l day


zoneOf : Model -> Time.Zone
zoneOf model =
    Maybe.withDefault Time.utc model.zone


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        GotZones result ->
            let
                next =
                    { model | zones = Remote.settle model.zones (Result.mapError Api.toProblem result) }
            in
            case model.wanted of
                Just name ->
                    useZone name next

                Nothing ->
                    ( next, Task.perform GotName Time.getZoneName )

        GotName (Time.Name name) ->
            useZone name model

        GotName (Time.Offset offset) ->
            useZone (Slots.zoneFor offset (Remote.withDefault [] model.zones) |> Maybe.withDefault model.zoneName) model

        GotZone name (Ok zone) ->
            if name == Maybe.withDefault name model.wanted then
                ask { model | zone = Just zone, zoneName = name, wanted = Just name, slots = Remote.Loading, chosen = Nothing, select = Select.setValue (Just name) model.select }

            else
                ( model, Cmd.none )

        GotZone name (Err _) ->
            -- A zone the server does not know: the page's own, which it does.
            if name == model.zoneName then
                ( { model | slots = Remote.Failed (Remote.problem Remote.network) }, Cmd.none )

            else
                useZone model.zoneName { model | wanted = Just model.zoneName }

        GotSlots days name result ->
            if Just days == Slots.window model.days (Calendar.visibleRange model.calendar) && name == model.zoneName then
                ( first { model | slots = Remote.settle model.slots (Result.mapError Api.toProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                next =
                    { model | calendar = calendar }

                ( asked, more ) =
                    if Calendar.visibleRange calendar == Calendar.visibleRange model.calendar then
                        ( if Calendar.value calendar == Calendar.value model.calendar then
                            next

                          else
                            { next | chosen = Nothing }
                        , Cmd.none
                        )

                    else
                        ask { next | slots = Remote.Loading }
            in
            ( asked, Cmd.batch [ Cmd.map CalendarMsg cmd, more ] )

        SelectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select

                next =
                    { model | select = select }
            in
            case Select.value select of
                Just name ->
                    if name /= model.zoneName && Select.value select /= Select.value model.select then
                        useZone name { next | wanted = Just name } |> Tuple.mapSecond (\more -> Cmd.batch [ Cmd.map SelectMsg cmd, more ])

                    else
                        ( next, Cmd.map SelectMsg cmd )

                Nothing ->
                    ( next, Cmd.map SelectMsg cmd )

        Pick ms ->
            ( { model | chosen = Just ms }, Cmd.none )

        Retry ->
            if model.zone == Nothing then
                ( { model | slots = Remote.Loading, zones = Remote.refresh model.zones }, Public.zones GotZones )

            else
                ask model


useZone : String -> Model -> ( Model, Cmd Msg )
useZone name model =
    ( model, Zone.fetch name (GotZone name) )


{-| The first day that has a time is shown at once, when no day with times is chosen.
-}
first : Model -> Model
first model =
    let
        days =
            Slots.byDay (zoneOf model) (Remote.withDefault [] model.slots)

        stands =
            Calendar.value model.calendar |> Maybe.map (\day -> not (List.isEmpty (Slots.on day days))) |> Maybe.withDefault False

        month =
            Calendar.visibleMonth model.calendar

        inMonth ( day, _ ) =
            Date.month day == month.month && Date.year day == month.year
    in
    if stands then
        model

    else
        case List.filter inMonth days of
            ( day, _ ) :: _ ->
                { model | calendar = Calendar.setValue (Just day) model.calendar, chosen = Nothing }

            [] ->
                { model | calendar = Calendar.setValue Nothing model.calendar, chosen = Nothing }



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        l =
            Settings.locale settings

        zone =
            zoneOf model

        days =
            Slots.byDay zone (Remote.withDefault [] model.slots)

        shift n =
            Date.addDays n
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.stack [ Layout.maxWidth 360 ]
            [ Select.view SelectMsg
                [ Select.label (Copy.yourZone l)
                , Select.hint (Copy.zoneHelp l)
                , Select.remote (Remote.map (options model.zoneName) model.zones)
                , Select.onRetry Retry
                , Select.settings settings
                ]
                model.select
            ]
        , Layout.grid [ Layout.minColumn 280, Layout.gap 4 ]
            [ Calendar.view CalendarMsg
                [ Calendar.min (shift -1 model.days.first)
                , Calendar.max (shift 1 model.days.last)
                , Calendar.disabledWhen (\day -> Remote.isLoaded model.slots && List.isEmpty (Slots.on day days))
                , Calendar.remote (Remote.map (\_ -> List.map (\( day, free ) -> Calendar.dot day Theme.Success (Copy.free l (List.length free))) days) model.slots)
                , Calendar.onRetry Retry
                , Calendar.ariaLabel (Copy.pickDay l)
                , Calendar.settings settings
                ]
                model.calendar
            , Layout.stack [ Layout.gap 2, Layout.id "book-times" ]
                (RemoteView.view [ RemoteView.id "book-times-read", RemoteView.onRetry Retry, RemoteView.settings settings ]
                    model.slots
                    (\_ -> times settings model days)
                )
            ]
        ]


times : Settings -> Model -> List ( Date, List Int ) -> List (Html Msg)
times settings model days =
    let
        l =
            Settings.locale settings
    in
    case Calendar.value model.calendar of
        Just day ->
            [ Text.headingAt 2 (Copy.timesOn l (dayText l day))
            , Layout.grid [ Layout.minColumn 90, Layout.gap 2, Layout.ariaLabel (Copy.timesOn l (dayText l day)) ]
                (List.map (time settings model) (Slots.on day days))
            ]

        Nothing ->
            [ Text.secondary
                (if List.isEmpty days then
                    Copy.noTimesInMonth l

                 else
                    Copy.dayFull l
                )
            ]


time : Settings -> Model -> Int -> Html Msg
time settings model ms =
    Button.view
        [ Button.id ("book-at-" ++ String.fromInt ms)
        , Button.block
        , Button.pressed (model.chosen == Just ms)
        , if model.chosen == Just ms then
            Button.primary

          else
            Button.secondary
        , Button.onClick (Pick ms)
        , Button.settings settings
        ]
        (Format.time (zoneOf model) (Time.millisToPosix ms))


{-| The browser's own zone can be one that is not in the server's list.
-}
options : String -> List Zone -> List (Select.Option String)
options own zones =
    let
        names =
            List.map .name zones
    in
    (if own == "" || List.member own names then
        names

     else
        own :: names
    )
        |> List.map (\name -> Select.option name name)
