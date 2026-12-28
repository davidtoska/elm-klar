module Page.OnCallNow exposing (Model, Msg, init, update, view)

{-| Screen 22: who is on call now. A card per schedule (who now, who next, a gap in red), the escalation
policies as vertical steppers, and "My shifts" with the `.ics` link and a calendar with a dot on every
day the person is on call.
-}

import Api
import Api.OnCall as OnCall exposing (Mine, NowItem, Policy)
import Context exposing (Context, Out(..))
import Copy.OnCall as Copy
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.CardList as CardList
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Theme as Theme
import Route
import Teams
import Ui
import Ui.Signals as Signals


type alias Model =
    { now : Remote (List NowItem)
    , policies : Remote (List Policy)
    , mine : Remote (List Mine)
    , calendar : Calendar.State
    }


type Msg
    = GotNow (Result Remote.Problem (List NowItem))
    | GotPolicies (Result Remote.Problem (List Policy))
    | GotMine (Result Remote.Problem (List Mine))
    | CalendarMsg Calendar.Msg
    | Retry


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    let
        today =
            Date.fromPosix (Settings.zone ctx.settings) (Signals.nowOf ctx.settings)
    in
    ( { now = Remote.Loading
      , policies = Remote.Loading
      , mine = Remote.Loading
      , calendar = Calendar.init "my-shifts-calendar" |> Calendar.setToday today |> Calendar.showDate today
      }
    , fetchAll ctx
    , []
    )


fetchAll : Context -> Cmd Msg
fetchAll ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Cmd.batch [ OnCall.fetchNow l GotNow, OnCall.fetchPolicies l GotPolicies, OnCall.fetchMine l GotMine ]


ended : Bool -> List Out
ended yes =
    if yes then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotNow result ->
            let
                ( now, e ) =
                    Api.settle model.now result
            in
            ( { model | now = now }, Cmd.none, ended e )

        GotPolicies result ->
            let
                ( policies, e ) =
                    Api.settle model.policies result
            in
            ( { model | policies = policies }, Cmd.none, ended e )

        GotMine result ->
            let
                ( mine, e ) =
                    Api.settle model.mine result
            in
            ( { model | mine = mine }, Cmd.none, ended e )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar
            in
            ( { model | calendar = calendar }, Cmd.map CalendarMsg cmd, [] )

        Retry ->
            ( { model | now = Remote.refresh model.now, policies = Remote.refresh model.policies, mine = Remote.refresh model.mine }, fetchAll ctx, [] )


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


{-| Every day a shift of the person touches, on the wall clock of the settings' zone.
-}
daysOf : Context -> Mine -> List Date
daysOf ctx shift =
    let
        zone =
            Settings.zone ctx.settings

        first =
            Date.fromPosix zone shift.startsAt

        last =
            Date.fromPosix zone shift.endsAt
    in
    List.range 0 (max 0 (Date.diffDays first last))
        |> List.map (\n -> Date.addDays n first)


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        time =
            Ui.timeText ctx.settings

        person span =
            case Maybe.andThen .user span of
                Just p ->
                    Layout.row [ Layout.gap 2 ] [ Avatar.view [ Avatar.extraSmall, Avatar.decorative, Avatar.settings ctx.settings ] p.name, Html.text p.name ]

                Nothing ->
                    Html.text (pick l "Nobody" "Ingen")

        spanTime span =
            case span of
                Just s ->
                    Html.text (time s.startsAt ++ " – " ++ time s.endsAt)

                Nothing ->
                    Html.text ""

        marks =
            Remote.map (List.concatMap (\s -> List.map (\d -> Calendar.dot d Theme.Primary s.scheduleName) (daysOf ctx s))) model.mine
    in
    { header =
        PageHeader.view
            [ PageHeader.title (pick l "On call now" "På vakt nå")
            , PageHeader.subtitle (pick l "Who answers a page now and next, per schedule." "Hvem som svarer på et varsel nå og neste gang, per vaktplan.")
            , PageHeader.actions
                (if ctx.can "oncall.edit" then
                    [ Button.view [ Button.id "new-policy", Button.href (Link.internal (Route.href Route.PolicyNew)), Button.settings ctx.settings ] (Copy.newPolicy l)
                    , Button.view [ Button.id "new-schedule", Button.href (Link.internal (Route.href Route.ScheduleNew)), Button.settings ctx.settings ] (Copy.newSchedule l)
                    ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ CardList.view [ CardList.id "oncall-now", CardList.settings ctx.settings ]
                { label = pick l "Schedules" "Vaktplaner"
                , items = model.now
                , ids = Ids.int
                , id = .scheduleId
                , title = .scheduleName
                , fields =
                    [ CardList.field (pick l "Team" "Team") (\i -> Html.text i.teamName)
                    , CardList.field (pick l "Now" "Nå")
                        (\i ->
                            if i.gap then
                                Html.text (pick l "Nobody on call" "Ingen på vakt")

                            else
                                person i.current
                        )
                    , CardList.field (pick l "Until" "Til") (\i -> Maybe.map (.endsAt >> time >> Html.text) i.current |> Maybe.withDefault (Html.text (pick l "Until the next shift" "Til neste vakt")))
                    , CardList.field (pick l "Next" "Neste") (\i -> person i.next)
                    , CardList.field (pick l "Next shift" "Neste vakt") (\i -> spanTime i.next)
                    , CardList.field ""
                        (\i ->
                            Link.view [ Link.id ("schedule-link-" ++ String.fromInt i.scheduleId), Link.settings ctx.settings ]
                                (Link.internal (Route.href (Route.Schedule i.scheduleId)))
                                (pick l "Open schedule" "Åpne vaktplan")
                        )
                    ]
                }
            , section (pick l "Escalation policies" "Eskaleringsregler")
                (case model.policies of
                    Remote.Loaded policies ->
                        Layout.grid [ Layout.gap 3, Layout.minColumn 260 ]
                            (List.map (policyView ctx) policies)

                    _ ->
                        Html.text ""
                )
            , section (pick l "My shifts" "Mine vakter")
                (Layout.stack [ Layout.gap 2 ]
                    [ Link.view [ Link.id "my-shifts-ics", Link.settings ctx.settings ]
                        (Link.serverFile { url = "/api/oncall/mine.ics", fileName = "pulse-shifts.ics" })
                        (pick l "Add to your calendar (.ics)" "Legg til i kalenderen din (.ics)")
                    , ListItem.viewRemote [ ListItem.ariaLabel (pick l "My shifts" "Mine vakter"), ListItem.listId "my-shifts", ListItem.onRetry Retry, ListItem.settings ctx.settings ]
                        (Remote.map
                            (List.map
                                (\s ->
                                    ( String.fromInt s.scheduleId ++ "-" ++ time s.startsAt
                                    , ListItem.view [ ListItem.secondary (time s.startsAt ++ " – " ++ time s.endsAt), ListItem.href (Route.href (Route.Schedule s.scheduleId)) ] s.scheduleName
                                    )
                                )
                            )
                            model.mine
                        )
                    , Calendar.view CalendarMsg
                        [ Calendar.ariaLabel (pick l "Days on call" "Dager på vakt")
                        , Calendar.remote marks
                        , Calendar.settings ctx.settings
                        ]
                        model.calendar
                    ]
                )
            ]
    , overlays = []
    }


policyView : Context -> Policy -> Html Msg
policyView ctx policy =
    let
        l =
            Settings.locale ctx.settings

        target level =
            if String.isEmpty level.scheduleName then
                level.userName

            else
                level.scheduleName
    in
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 2 ]
            (Html.strong [] [ Html.text policy.name ]
                :: (if ctx.can "oncall.edit" && Teams.owns ctx policy.teamId then
                        [ Button.view [ Button.small, Button.id ("edit-policy-" ++ String.fromInt policy.id), Button.ariaLabel (Copy.editNamed l policy.name), Button.href (Link.internal (Route.href (Route.PolicyEdit policy.id))), Button.settings ctx.settings ] (Copy.edit l)
                        ]

                    else
                        []
                   )
            )
        , Stepper.view
            [ Stepper.vertical
            , Stepper.small
            , Stepper.nonLinear
            , Stepper.ariaLabel policy.name
            , Stepper.settings ctx.settings
            ]
            (List.map
                (\level ->
                    Stepper.step (target level)
                        |> Stepper.withDescription (pick l "Waits " "Venter " ++ String.fromInt level.delayMinutes ++ pick l " min for an answer" " min på svar")
                )
                policy.levels
            )
        ]


section : String -> Html Msg -> Html Msg
section title body =
    Card.view [ Card.title title, Card.headingLevel 2 ] [ body ]
