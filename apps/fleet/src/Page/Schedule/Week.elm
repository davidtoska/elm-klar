module Page.Schedule.Week exposing (Model, Msg, Out(..), failure, init, load, update, view)

{-| The planner's week (D4): one row per driver of the depot with the shift of each day, the hours
against the contract, and under each day how many of its routes have a driver on duty. A shift opens
its day on the grid. "Copy last week" plans the week before again and lists what a rule stopped.
-}

import Api
import Api.Drivers as Drivers
import Api.Schedule as Schedule exposing (Copied, Cover, Shift)
import Clock
import Context exposing (Context)
import Copy.Drivers as DriverWords
import Copy.Schedule as Words
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Time
import Ui


type alias Data =
    { shifts : List Shift, cover : List Cover }


type alias Model =
    { data : Remote Data
    , absences : List Drivers.Absence
    , table : Table.State Int
    , copying : Bool
    , copied : Maybe (Result Remote.Problem Copied)
    , monday : Date
    , keys : KlarApi.Keys
    }


type Msg
    = GotShifts (Result Remote.Problem ( List Shift, List Cover ))
    | GotAbsences (Result Remote.Problem (List Drivers.Absence))
    | TableMsg Table.Msg
    | Retry
    | OpenDay Int Date
    | Copy
    | GotCopied (KlarApi.Reply Copied)


{-| What the page does with a message of the week: nothing, show a driver's day, or read the shifts
of the depot again.
-}
type Out
    = Quiet
    | ShowDay Int Date
    | Changed


{-| Another depot starts again with the keys as they are: a key is never given out twice.
-}
init : KlarApi.Keys -> Date -> Model
init keys day =
    { data = Remote.Loading
    , absences = []
    , table = Table.init "schedule-week"
    , copying = False
    , copied = Nothing
    , monday = Date.startOfWeek 1 day
    , keys = keys
    }


{-| Ask for the week of a day. The result of a copy stays only while its week is shown.
-}
load : Int -> Date -> Model -> ( Model, Cmd Msg )
load depot day model =
    let
        monday =
            Date.startOfWeek 1 day

        same =
            monday == model.monday

        from =
            Date.toIso monday

        to =
            Date.toIso (Date.addDays 6 monday)
    in
    ( { model
        | monday = monday
        , data =
            if same then
                Remote.refresh model.data

            else
                Remote.Loading
        , copied =
            if same then
                model.copied

            else
                Nothing
      }
    , Cmd.batch
        [ Api.get (Schedule.shiftsUrl depot from to) Schedule.weekDecoder GotShifts
        , Api.get ("/api/absences?depot=" ++ String.fromInt depot ++ "&from=" ++ from ++ "&to=" ++ to) (D.field "items" (D.list Drivers.absenceDecoder)) GotAbsences
        ]
    )


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        GotShifts r ->
            Ui.errorOf r

        GotAbsences r ->
            Ui.errorOf r

        GotCopied reply ->
            Ui.errorOf (KlarApi.result reply)

        _ ->
            Nothing


update : Context -> Int -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx depot msg model =
    case msg of
        GotShifts result ->
            ( { model | data = Remote.settle model.data (Result.map (\( shifts, cover ) -> Data shifts cover) result) }, Cmd.none, Quiet )

        GotAbsences (Ok rows) ->
            ( { model | absences = rows }, Cmd.none, Quiet )

        GotAbsences (Err _) ->
            ( model, Cmd.none, Quiet )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, Quiet ))

        Retry ->
            load depot model.monday model |> (\( next, cmd ) -> ( next, cmd, Quiet ))

        OpenDay driver day ->
            ( model, Cmd.none, ShowDay driver day )

        Copy ->
            if model.copying then
                ( model, Cmd.none, Quiet )

            else
                let
                    body =
                        E.object
                            [ ( "depotId", E.int depot )
                            , ( "fromWeek", E.string (Date.toIso (Date.addDays -7 model.monday)) )
                            , ( "toWeek", E.string (Date.toIso model.monday) )
                            ]

                    -- a shift that is there already is skipped, so a second time does no harm
                    ( keys, cmd ) =
                        Api.writeAnew ctx.locale { method = "POST", url = "/api/shifts/copy-week", body = Just body } Schedule.copiedDecoder GotCopied model.keys
                in
                ( { model | copying = True, copied = Nothing, keys = keys }, cmd, Quiet )

        GotCopied reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            ( { model | copying = False, copied = Just result, keys = keys }, Cmd.none, Changed )



-- VIEW


view : Context -> { canWrite : Bool, drivers : List Drivers.Row } -> Model -> Html Msg
view ctx { canWrite, drivers } model =
    let
        word =
            Words.word ctx.locale

        sunday =
            Date.addDays 6 model.monday

        thisWeek =
            Date.startOfWeek 1 (Date.fromPosix (Settings.zone ctx.settings) ctx.now)

        data =
            Remote.toMaybe model.data |> Maybe.withDefault (Data [] [])
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
            [ Text.strong (Words.weekTitle ctx.locale (Date.isoWeek model.monday) (Format.dateShort ctx.locale model.monday) (Format.dateShort ctx.locale sunday))
            , if canWrite && Date.compare model.monday thisWeek /= LT then
                Button.view [ Button.secondary, Button.small, Button.id "week-copy", Button.loading model.copying, Button.onClick Copy, Button.settings ctx.settings ] (word "copyWeek")

              else
                Html.text ""
            ]
        , copiedView ctx model.copied
        , Table.view TableMsg
            [ Table.remote (Remote.map (\_ -> drivers) model.data)
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.columns
                (Table.custom (Table.columnId "driver") (word "driverHours") (driverCell ctx data) [ Table.minWidth 150, Table.pinned, Table.sortText .name ]
                    :: List.map (dayColumn ctx model.absences data) (List.map (\n -> Date.addDays n model.monday) (List.range 0 6))
                )
            , Table.ariaLabel (word "weekLabel")
            , Table.onRetry Retry
            , Table.unpaged
            , Table.settings ctx.settings
            ]
            model.table
        , Text.muted (word "weekLegend")
        ]


copiedView : Context -> Maybe (Result Remote.Problem Copied) -> Html Msg
copiedView ctx copied =
    case copied of
        Nothing ->
            Html.text ""

        Just (Err f) ->
            Ui.failureAlert ctx.settings f

        Just (Ok done) ->
            let
                shown =
                    List.take 8 done.skipped

                more =
                    List.length done.skipped - List.length shown

                line row =
                    row.driverName ++ ", " ++ Ui.dateText ctx.settings row.day ++ ": " ++ row.reason
            in
            Layout.stack [ Layout.gap 1, Layout.id "week-copied" ]
                (Alert.view
                    [ Alert.tone
                        (if List.isEmpty done.skipped && done.created > 0 then
                            Theme.Success

                         else
                            Theme.Info
                        )
                    , Alert.polite
                    , Alert.settings ctx.settings
                    ]
                    (Words.copied ctx.locale done.created (List.length done.skipped))
                    :: List.map (line >> Text.muted) shown
                    ++ (if more > 0 then
                            [ Text.muted (Words.andMore ctx.locale more) ]

                        else
                            []
                       )
                )


onDay : Context -> Date -> Shift -> Bool
onDay ctx day shift =
    shift.status /= "cancelled" && Date.fromPosix (Settings.zone ctx.settings) (Time.millisToPosix shift.startsAt) == day


absentOn : List Drivers.Absence -> Int -> String -> Maybe Drivers.Absence
absentOn absences driver day =
    List.filter (\a -> a.driverId == driver && a.fromOn <= day && a.toOn >= day) absences |> List.head


dayColumn : Context -> List Drivers.Absence -> Data -> Date -> Table.Column Drivers.Row Msg
dayColumn ctx absences data day =
    let
        zone =
            Settings.zone ctx.settings

        iso =
            Date.toIso day

        minutes ms =
            let
                at =
                    Time.millisToPosix ms
            in
            Time.toHour zone at * 60 + Time.toMinute zone at

        window shift =
            Clock.minutes (minutes shift.startsAt) ++ "–" ++ Clock.minutes (minutes shift.endsAt)

        cell driver =
            case ( absentOn absences driver.id iso, List.filter (\s -> s.driverId == driver.id && onDay ctx day s) data.shifts ) of
                ( Just absence, _ ) ->
                    Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (DriverWords.kindName ctx.locale absence.kind)

                ( Nothing, [] ) ->
                    Text.muted "–"

                ( Nothing, shifts ) ->
                    Layout.stack [ Layout.gap 1, Layout.alignStart ]
                        (List.concatMap
                            (\s ->
                                [ Button.view
                                    [ Button.link
                                    , Button.small
                                    , Button.id ("week-shift-" ++ String.fromInt s.id)
                                    , Button.onClick (OpenDay driver.id day)
                                    , Button.ariaLabel (Words.openDay ctx.locale driver.name (Format.dateShort ctx.locale day) (window s) (s.status == "planned"))
                                    , Button.settings ctx.settings
                                    ]
                                    (window s)
                                , if s.status == "planned" then
                                    Text.muted (Words.word ctx.locale "unconfirmedOne")

                                  else
                                    Html.text ""
                                ]
                            )
                            shifts
                        )
    in
    Table.custom (Table.columnId ("day-" ++ iso))
        (Words.dayName ctx.locale (Date.weekday day) ++ " " ++ Format.dateShort ctx.locale day)
        cell
        [ Table.width 116
        , Table.footer
            (\_ ->
                List.filter (\c -> c.day == iso) data.cover
                    |> List.head
                    |> Maybe.map (Words.cover ctx.locale)
                    |> Maybe.withDefault ""
            )
        ]


{-| The driver, and the planned hours of the week under the name: the week has no room for a column of
their own at 1280 pixels.
-}
driverCell : Context -> Data -> Drivers.Row -> Html Msg
driverCell ctx data driver =
    let
        ( tone, text ) =
            hours ctx data driver
    in
    Layout.stack [ Layout.gap 1, Layout.alignStart ]
        [ Text.strong driver.name
        , Badge.view [ Badge.tone tone, Badge.settings ctx.settings ] text
        ]


{-| The planned hours of the week against the contract: over it warns, under it is neutral.
-}
hours : Context -> Data -> Drivers.Row -> ( Theme.Tone, String )
hours ctx data driver =
    let
        worked =
            List.filter (\s -> s.driverId == driver.id && s.status /= "cancelled") data.shifts
                |> List.map (\s -> (s.endsAt - s.startsAt) // 60000 - s.breakMin)
                |> List.sum
    in
    ( if worked > driver.contractMinWeek then
        Theme.Warning

      else if worked == 0 then
        Theme.Neutral

      else
        Theme.Success
    , Words.hoursOf ctx.locale worked driver.contractMinWeek
    )
