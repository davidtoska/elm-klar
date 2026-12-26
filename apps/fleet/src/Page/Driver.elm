module Page.Driver exposing (Model, Msg, dirty, failure, open, overlays, reload, update, view)

{-| One driver (plan screen 18): licence and expiry (a warning inside 30 days), the hours of the
week and the four-week average against the contract as `Chart.meter`, the driving minutes against
the weekly limit for a licence of C1 or higher (else the text that the driver is not subject to
the driving-time rules), shifts, routes, the absences marked on a `Calendar`, the on-time rate,
the history and "Register absence" (a `Modal` with its consequences in a `ConfirmDialog`).
-}

import Api exposing (Failure)
import Api.Drivers as Drivers exposing (Absence, Detail)
import Context exposing (Context)
import Copy.Drivers as Words
import Copy.Routes as RouteWords
import Hours
import Html exposing (Html)
import Html.Attributes
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Customer.History as History
import Page.Driver.Absence as Absence
import Time
import Ui
import Ui.Detail as Detail


type alias Model =
    { id : Int
    , detail : Remote Detail
    , shifts : Table.State Int
    , routes : Table.State Int
    , calendar : Calendar.State
    , absence : Absence.Model
    , dialog : ConfirmDialog.State
    , removing : Maybe Absence
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    , flash : Maybe String
    , problem : Maybe Failure
    }


type Msg
    = GotDetail (Result Failure Detail)
    | RetryDetail
    | Reload
    | ShiftsMsg Table.Msg
    | RoutesMsg Table.Msg
    | CalendarMsg Calendar.Msg
    | AbsenceMsg Absence.Msg
    | OpenAbsence
    | AskRemove Absence
    | RemoveAbsence Int
    | Removed (Result Failure ())
    | Focused
    | Ask
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Deactivated (Result Failure Detail)


open : String -> Maybe String -> Int -> ( Model, Cmd Msg )
open seed flash id =
    ( { id = id
      , detail = Remote.Loading
      , shifts = Table.init "driver-shifts"
      , routes = Table.init "driver-routes"
      , calendar = Calendar.init "driver-absences"
      , absence = Absence.init seed
      , dialog = ConfirmDialog.init "driver-dialog"
      , removing = Nothing
      , attempt = Nothing
      , seed = seed
      , counter = 0
      , flash = flash
      , problem = Nothing
      }
    , load id
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/drivers/" ++ String.fromInt id) Drivers.detailDecoder GotDetail


{-| The live feed named this driver, or the page itself asks again.
-}
reload : Msg
reload =
    Reload


{-| A drawer or a dialog of the page holds unsaved changes.
-}
dirty : Model -> Bool
dirty model =
    Absence.dirty model.absence


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        Removed (Err f) ->
            Just f

        Deactivated (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        AbsenceMsg inner ->
            Absence.failure inner

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDetail ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        Reload ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        ShiftsMsg inner ->
            Table.update inner model.shifts |> Tuple.mapBoth (\t -> { model | shifts = t }) (Cmd.map ShiftsMsg)

        RoutesMsg inner ->
            Table.update inner model.routes |> Tuple.mapBoth (\t -> { model | routes = t }) (Cmd.map RoutesMsg)

        CalendarMsg inner ->
            Calendar.update inner model.calendar |> Tuple.mapBoth (\c -> { model | calendar = c }) (Cmd.map CalendarMsg)

        OpenAbsence ->
            let
                name =
                    Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.name) |> Maybe.withDefault ""
            in
            Absence.open ctx model.id name model.absence |> Tuple.mapBoth (\a -> { model | absence = a, flash = Nothing }) (Cmd.map AbsenceMsg)

        AbsenceMsg inner ->
            let
                ( absence, cmd, saved ) =
                    Absence.update ctx inner model.absence

                next =
                    { model | absence = absence }
            in
            case saved of
                Just done ->
                    ( { next
                        | flash = Just (Words.absenceSaved ctx.locale done)
                        , detail = Remote.refresh model.detail
                      }
                    , Cmd.batch [ Cmd.map AbsenceMsg cmd, load model.id ]
                    )

                Nothing ->
                    ( next, Cmd.map AbsenceMsg cmd )

        AskRemove absence ->
            ConfirmDialog.open ("absence-remove-" ++ String.fromInt absence.id) model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d, removing = Just absence, flash = Nothing }) (Cmd.map DialogMsg)

        RemoveAbsence id ->
            let
                ( key, attempt ) =
                    Ui.attemptKey (model.seed ++ "-unabsent-" ++ String.fromInt model.counter) model.attempt (String.fromInt id)
            in
            ( { model | counter = model.counter + 1, attempt = attempt, problem = Nothing, dialog = ConfirmDialog.setBusy model.dialog }
            , Api.send "DELETE" ("/api/absences/" ++ String.fromInt id) (Just key) Nothing (D.succeed ()) Removed
            )

        Removed (Ok ()) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, flash = Just (Words.word ctx.locale "absenceRemoved"), attempt = Nothing, detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map DialogMsg cmd, load model.id, Klar.focus "driver-flash" Focused ] )

        Focused ->
            ( model, Cmd.none )

        Removed (Err f) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )

        Ask ->
            ConfirmDialog.open "driver-deactivate" model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d, removing = Nothing }) (Cmd.map DialogMsg)

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                ConfirmDialog.close model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        Confirm ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        body =
                            E.object [ ( "version", E.int detail.row.version ) ]

                        ( key, attempt ) =
                            Ui.attemptKey (model.seed ++ "-deactivate-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
                    in
                    ( { model | counter = model.counter + 1, attempt = attempt, dialog = ConfirmDialog.setBusy model.dialog }
                    , Api.send "POST" ("/api/drivers/" ++ String.fromInt model.id ++ "/deactivate") (Just key) (Just body) Drivers.detailDecoder Deactivated
                    )

                Nothing ->
                    ( model, Cmd.none )

        Deactivated (Ok detail) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | detail = Remote.Loaded detail, dialog = dialog, attempt = Nothing, flash = Just (Words.word ctx.locale "deactivated") }, Cmd.map DialogMsg cmd )

        Deactivated (Err f) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        name =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.name) |> Maybe.withDefault ""

        question =
            case model.removing of
                Just absence ->
                    { title = "removeAbsenceTitle"
                    , message = name ++ ", " ++ Words.kindName ctx.locale absence.kind ++ ", " ++ absenceDays ctx absence
                    , body = "removeAbsenceBody"
                    , confirm = "removeAbsence"
                    , onConfirm = RemoveAbsence absence.id
                    }

                Nothing ->
                    { title = "deactivateTitle", message = name, body = "deactivateBody", confirm = "deactivate", onConfirm = Confirm }
    in
    List.map (Overlay.map AbsenceMsg) (Absence.overlays ctx model.absence)
        ++ [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.message question.message
                , ConfirmDialog.consequences [ Words.word ctx.locale question.body ]
                , ConfirmDialog.confirmLabel (Words.word ctx.locale question.confirm)
                , ConfirmDialog.onConfirm question.onConfirm
                , ConfirmDialog.onCancel CancelDialog
                , ConfirmDialog.settings ctx.settings
                ]
                model.dialog
                (Words.word ctx.locale question.title)
           ]



-- VIEW


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        can permission =
            List.member permission permissions && (Maybe.map (\d -> Context.mayChange d.row.depotId ctx) detail |> Maybe.withDefault True)

        detail =
            Remote.toMaybe model.detail

        actions =
            case detail of
                Just d ->
                    if d.row.active then
                        List.concat
                            [ if can "shift.write" then
                                [ Button.view [ Button.primary, Button.id "driver-absence", Button.icon Icon.calendar, Button.onClick OpenAbsence, Button.settings ctx.settings ] (word "registerAbsence") ]

                              else
                                []
                            , if can "driver.write" then
                                [ Button.view [ Button.secondary, Button.id "driver-edit", Button.icon Icon.edit, Button.href (Link.internal ("/drivers/" ++ String.fromInt model.id ++ "/edit")), Button.settings ctx.settings ] (word "edit")
                                , Button.view [ Button.danger, Button.id "driver-deactivate", Button.onClick Ask, Button.settings ctx.settings ] (word "deactivate")
                                ]

                              else
                                []
                            ]

                    else
                        []

                Nothing ->
                    []

        badges =
            case detail of
                Just d ->
                    [ Badge.view [ Badge.tone (Ui.driverTone d.row.active), Badge.settings ctx.settings ]
                        (word
                            (if d.row.active then
                                "active"

                             else
                                "inactive"
                            )
                        )
                    ]
                        ++ (if d.row.absent then
                                [ Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (word "absentToday") ]

                            else
                                []
                           )

                Nothing ->
                    []
    in
    Detail.frame
        { back = { href = "/drivers", label = word "back" }
        , title = detail |> Maybe.map (\d -> d.row.name) |> Maybe.withDefault (word "title")
        , badges = badges
        , actions = actions
        }
        (List.concat
            [ case model.flash of
                Just text ->
                    [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "driver-flash", Alert.settings ctx.settings ] text ]

                Nothing ->
                    [ Html.text "" ]
            , case model.problem of
                Just f ->
                    [ Ui.failureAlert ctx.settings f ]

                Nothing ->
                    [ Html.text "" ]
            , RemoteView.view [ RemoteView.id "driver-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ] model.detail (detailBody ctx (can "shift.write") model)
            ]
        )


detailBody : Context -> Bool -> Model -> Detail -> List (Html Msg)
detailBody ctx canAbsence model d =
    let
        word =
            Words.word ctx.locale
    in
    [ Stat.row (tiles ctx d)
    , Detail.card ctx (word "hoursSection") (hoursPart ctx d)
    , Detail.card ctx (word "facts") [ facts ctx d ]
    , Detail.card ctx (word "shiftsSection") [ shiftsTable ctx model d ]
    , Detail.card ctx (word "routesSection") [ routesTable ctx model d ]
    , Detail.card ctx (word "absencesSection") (absencesPart ctx canAbsence model d)
    , Detail.card ctx (word "trail") [ History.view ctx d.trail ]
    ]


tiles : Context -> Detail -> List (Html Msg)
tiles ctx d =
    let
        word =
            Words.word ctx.locale
    in
    [ Stat.view [ Stat.label (word "weekHours"), Stat.id "tile-week-hours", Stat.value (Hours.clock ctx.locale d.hours.weekMin), Stat.settings ctx.settings ]
    , Stat.view [ Stat.label (word "avg4"), Stat.id "tile-avg4", Stat.value (Hours.clock ctx.locale d.hours.avg4Min), Stat.settings ctx.settings ]
    , Stat.view
        ([ Stat.label (word "onTime"), Stat.id "tile-on-time", Stat.settings ctx.settings ]
            ++ (case d.onTimeRate of
                    Just r ->
                        [ Stat.decimal 1 (r * 100), Stat.unit "%" ]

                    Nothing ->
                        [ Stat.value "-" ]
               )
        )
    ]


meter : Context -> String -> String -> Int -> Int -> Html Msg
meter ctx id title limit planned =
    let
        w =
            Hours.week limit planned

        word =
            Words.word ctx.locale
    in
    Chart.meter
        [ Chart.id id
        , Chart.title (title ++ ": " ++ Hours.clock ctx.locale planned ++ " / " ++ Hours.clock ctx.locale limit)
        , Chart.range 0 120
        , Chart.valueFormat (\v -> Format.int ctx.locale (round v) ++ " %")
        , Chart.thresholds
            [ { upTo = 90, label = word "meterFine", tone = Theme.Success }
            , { upTo = 100, label = word "meterFull", tone = Theme.Warning }
            , { upTo = 120, label = word "meterOver", tone = Theme.Danger }
            ]
        , Chart.settings ctx.settings
        ]
        (toFloat (min 120 w.percent))


hoursPart : Context -> Detail -> List (Html Msg)
hoursPart ctx d =
    let
        word =
            Words.word ctx.locale
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ meter ctx "meter-week" (word "weekHours") d.hours.contractMin d.hours.weekMin
        , meter ctx "meter-avg" (word "avg4") d.hours.contractMin d.hours.avg4Min
        , if d.hours.subject then
            meter ctx "meter-drive" (word "driveWeek") d.hours.driveLimitMin d.hours.driveWeekMin

          else
            Html.div [ Html.Attributes.id "driver-not-subject" ] [ Text.muted (word "notSubject") ]
        ]
    ]


facts : Context -> Detail -> Html Msg
facts ctx d =
    let
        word =
            Words.word ctx.locale

        r =
            d.row

        text key value =
            DescriptionList.text (word key)
                (if value == "" then
                    Detail.none ctx

                 else
                    value
                )

        expiry =
            Ui.dateText ctx.settings r.licenceExpiresOn
                ++ (if d.licenceDays < 0 then
                        " (" ++ word "expired" ++ ")"

                    else if d.licenceDays <= 30 then
                        " (" ++ Words.daysLeft ctx.locale d.licenceDays ++ ")"

                    else
                        ""
                   )
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
        [ text "employeeNo" r.employeeNo
        , text "depot" r.depotName
        , text "phone" r.phone
        , text "licence" (Words.licenceName ctx.locale r.licence)
        , text "licenceExpires" expiry
        , text "coldChain" (Detail.yesNo ctx r.coldChain)
        , text "contract" (Hours.clock ctx.locale r.contractMinWeek ++ " / " ++ word "week")
        , text "hourly" (Detail.money ctx r.hourlyMinor)
        ]


shiftsTable : Context -> Model -> Detail -> Html Msg
shiftsTable ctx model d =
    let
        word =
            Words.word ctx.locale

        time posix =
            Settings.dateTime ctx.settings (Time.millisToPosix posix)
    in
    Table.view ShiftsMsg
        [ Table.remote (Remote.Loaded d.shifts)
        , Table.rowId Ids.int .id
        , Table.rowLabel (\s -> time s.startsAt)
        , Table.columns
            [ Table.text (Table.columnId "starts") (word "starts") (\s -> time s.startsAt) [ Table.minWidth 160 ]
            , Table.text (Table.columnId "ends") (word "ends") (\s -> time s.endsAt) [ Table.minWidth 160 ]
            , Table.text (Table.columnId "kind") (word "kind") (\s -> Words.shiftKind ctx.locale s.kind) []
            , Table.badge (Table.columnId "status")
                (word "status")
                (\s -> ( shiftTone s.status, Words.shiftStatus ctx.locale s.status ))
                []
            ]
        , Table.ariaLabel (word "shiftsSection")
        , Table.emptyState [ EmptyState.title (word "noShifts") ]
        , Table.settings ctx.settings
        ]
        model.shifts


shiftTone : String -> Theme.Tone
shiftTone status =
    case status of
        "cancelled" ->
            Theme.Danger

        "confirmed" ->
            Theme.Success

        "worked" ->
            Theme.Neutral

        _ ->
            Theme.Info


routesTable : Context -> Model -> Detail -> Html Msg
routesTable ctx model d =
    let
        word =
            Words.word ctx.locale
    in
    Table.view RoutesMsg
        [ Table.remote (Remote.Loaded d.routes)
        , Table.rowId Ids.int .id
        , Table.rowLabel .code
        , Table.columns
            [ if Context.can "route.read" ctx then
                Table.link (Table.columnId "code") (word "route") { text = .code, target = \r -> Link.internal ("/routes/" ++ String.fromInt r.id) } [ Table.minWidth 140 ]

              else
                Table.text (Table.columnId "code") (word "route") .code [ Table.minWidth 140 ]
            , Table.text (Table.columnId "plannedOn") (word "day") (\r -> Ui.dateText ctx.settings r.plannedOn) []
            , Table.int (Table.columnId "stops") (word "stops") .stops [ Table.alignRight ]
            , Table.status (Table.columnId "status") (word "status") (\r -> ( Ui.routeTone r.status, RouteWords.statusName ctx.locale r.status )) []
            ]
        , Table.ariaLabel (word "routesSection")
        , Table.emptyState [ EmptyState.title (word "noRoutes") ]
        , Table.settings ctx.settings
        ]
        model.routes


{-| One mark for every day of every absence, so the calendar shows them.
-}
markers : Context -> Detail -> List Calendar.Marker
markers ctx d =
    let
        days from to =
            case ( Date.fromIso from, Date.fromIso to ) of
                ( Just a, Just b ) ->
                    List.range 0 (min 130 (Date.diffDays a b))
                        |> List.map (\n -> Date.addDays n a)

                _ ->
                    []

        tone kind =
            if kind == "sick" then
                Theme.Danger

            else
                Theme.Info
    in
    List.concatMap
        (\a -> List.map (\day -> Calendar.dot day (tone a.kind) (Words.kindName ctx.locale a.kind)) (days a.fromOn a.toOn))
        d.absences


{-| The days of an absence: one date when it is a single day.
-}
absenceDays : Context -> Absence -> String
absenceDays ctx a =
    Ui.days ctx.settings a.fromOn a.toOn


absencesPart : Context -> Bool -> Model -> Detail -> List (Html Msg)
absencesPart ctx canAbsence model d =
    let
        word =
            Words.word ctx.locale

        row : Absence -> Html Msg
        row a =
            Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                [ Badge.view [ Badge.tone (Ui.driverTone (a.kind /= "sick")), Badge.settings ctx.settings ] (Words.kindName ctx.locale a.kind)
                , Html.text (absenceDays ctx a)
                , if a.note == "" then
                    Html.text ""

                  else
                    Text.muted a.note
                , if canAbsence then
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("absence-remove-" ++ String.fromInt a.id)
                        , Button.onClick (AskRemove a)
                        , Button.settings ctx.settings
                        ]
                        (word "removeAbsence")

                  else
                    Html.text ""
                ]
    in
    [ Layout.stack [ Layout.gap 3 ]
        [ Calendar.view CalendarMsg
            [ Calendar.ariaLabel (word "absencesSection")
            , Calendar.markers (markers ctx d)
            , Calendar.settings ctx.settings
            ]
            model.calendar
        , if List.isEmpty d.absences then
            Text.muted (word "noAbsences")

          else
            Layout.stack [ Layout.gap 2 ] (List.map row d.absences)
        ]
    ]
