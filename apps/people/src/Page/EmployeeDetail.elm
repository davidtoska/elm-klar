module Page.EmployeeDetail exposing (Model, Msg, init, update, view)

{-| One employee: the sections personal, job, compensation and emergency contact,
the onboarding checklist and the change history.
-}

import Api exposing (Failure, OnboardingTask, Page)
import Api.Employee exposing (Detail, HistoryEntry)
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Time
import Ui


type alias Model =
    { id : Int
    , detail : Remote Detail
    , history : Remote (Page HistoryEntry)
    , historyTable : Table.State Int
    , tasks : Remote (List OnboardingTask)
    , writes : Api.Writes
    , notice : Maybe ( Theme.Tone, String )
    }


type Msg
    = GotDetail (Result Failure Detail)
    | GotHistory (Result Failure (Page HistoryEntry))
    | GotTasks (Result Failure (List OnboardingTask))
    | HistoryTableMsg Table.Msg
    | Refresh
    | RefreshTasks
    | ToggleTask OnboardingTask Bool
    | TaskSaved (Result Failure OnboardingTask)
    | DismissNotice


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , history = Remote.Loading
      , historyTable = Table.init "history"
      , tasks = Remote.NotAsked
      , writes = Api.noWrites
      , notice = Nothing
      }
    , requests ctx id
    )


requests : Context -> Int -> Cmd Msg
requests ctx id =
    Cmd.batch
        [ Api.get (Ui.lang ctx) (path id) Api.Employee.detailDecoder GotDetail
        , Api.get (Ui.lang ctx) (path id ++ "/history?pageSize=100") Api.Employee.historyPageDecoder GotHistory
        ]


path : Int -> String
path id =
    "/api/employees/" ++ String.fromInt id


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotDetail result ->
            let
                next =
                    { model | detail = Ui.settle model.detail result }
            in
            case result of
                Ok detail ->
                    if detail.seesPersonal && not (Remote.isLoaded model.tasks) then
                        ( { next | tasks = Remote.Loading }, Api.get (Ui.lang ctx) (path model.id ++ "/onboarding") Api.onboardingDecoder GotTasks, False )

                    else
                        ( next, Cmd.none, False )

                Err _ ->
                    ( next, Cmd.none, Ui.expired result )

        GotHistory result ->
            ( { model | history = Ui.settle model.history result }, Cmd.none, Ui.expired result )

        GotTasks result ->
            ( { model | tasks = Ui.settle model.tasks result }, Cmd.none, Ui.expired result )

        HistoryTableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.historyTable
            in
            ( { model | historyTable = table }, Cmd.map HistoryTableMsg cmd, False )

        Refresh ->
            ( { model | detail = Remote.refresh model.detail, history = Remote.refresh model.history, tasks = Remote.NotAsked }, requests ctx model.id, False )

        RefreshTasks ->
            ( { model | tasks = Remote.refresh model.tasks }, Api.get (Ui.lang ctx) (path model.id ++ "/onboarding") Api.onboardingDecoder GotTasks, False )

        ToggleTask task done ->
            let
                body =
                    E.object [ ( "done", E.bool done ) ]

                ( key, writes ) =
                    Api.keyFor ctx.keySeed ("task" ++ String.fromInt task.id) body model.writes
            in
            ( { model | writes = writes, notice = Nothing }
            , Api.send (Ui.lang ctx) "PUT" ("/api/onboarding-tasks/" ++ String.fromInt task.id) key body Api.onboardingTaskDecoder TaskSaved
            , False
            )

        TaskSaved result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok saved ->
                    ( { model
                        | writes = writes
                        , tasks =
                            Remote.map
                                (List.map
                                    (\task ->
                                        if task.id == saved.id then
                                            { task | done = saved.done, doneAt = saved.doneAt }

                                        else
                                            task
                                    )
                                )
                                model.tasks
                      }
                    , Cmd.none
                    , False
                    )

                Err failure ->
                    ( { model | writes = writes, notice = Just ( Theme.Danger, failure.message ) }, Cmd.none, Ui.expired result )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 6 ]
        (header ctx model
            :: RemoteView.view [ RemoteView.id "employee", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.detail
                (\detail -> content ctx model detail)
        )


{-| The page title stays outside the remote content, so it exists while loading.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        t =
            Ui.t ctx

        back =
            PageHeader.backLink { href = Route.toPath Route.Directory, label = t Copy.navDirectory }
    in
    PageHeader.view
        (case Remote.toMaybe model.detail of
            Just detail ->
                let
                    e =
                        detail.employee
                in
                [ PageHeader.title (e.firstName ++ " " ++ e.lastName)
                , PageHeader.subtitle (e.title ++ " · " ++ e.departmentName)
                , back
                , PageHeader.badges [ Badge.status (Ui.statusTone e.status) (Labels.statusLabel (Ui.lang ctx) e.status) ]
                , PageHeader.meta [ PageHeader.metaItem (t Copy.number) e.number ]
                , PageHeader.actions
                    (if detail.canEdit then
                        [ Button.view [ Button.primary, Button.icon Icon.edit, Button.id "edit-employee", Button.href (Link.internal (Route.toPath (Route.EmployeeEdit e.id))), Button.settings ctx.settings ] (t Copy.editEmployee) ]

                     else
                        []
                    )
                ]

            Nothing ->
                [ PageHeader.title (t Copy.navDirectory), back ]
        )


content : Context -> Model -> Detail -> List (Html Msg)
content ctx model detail =
    let
        lang =
            Ui.lang ctx

        t =
            Ui.t ctx

        e =
            detail.employee

        hidden =
            Alert.view [ Alert.tone Theme.Info, Alert.compact, Alert.settings ctx.settings ] (t Copy.hiddenReason)

        maybeText label value =
            DescriptionList.maybe label value

        list items =
            DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ] items
    in
    [ case model.notice of
        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] message

        Nothing ->
            Html.text ""
    , Layout.grid [ Layout.minColumn 380, Layout.gap 6 ]
        [ Card.view [ Card.title (t Copy.sectionPersonal) ]
            [ if detail.seesPersonal then
                list
                    [ DescriptionList.text (t Copy.email) e.email
                    , DescriptionList.text (t Copy.phone) e.phone
                    , maybeText (t Copy.birthDate) detail.birthDate
                    , maybeText (t Copy.address) detail.address
                    ]

              else
                list [ DescriptionList.text (t Copy.email) e.email, DescriptionList.text (t Copy.phone) e.phone ]
            ]
        , Card.view [ Card.title (t Copy.sectionJob) ]
            [ list
                [ DescriptionList.text (t Copy.jobTitle) e.title
                , DescriptionList.html (t Copy.departmentName) (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Department e.departmentId))) e.departmentName)
                , DescriptionList.text (t Copy.manager)
                    (if e.managerId == 0 then
                        "-"

                     else
                        e.managerName
                    )
                , DescriptionList.text (t Copy.location) e.location
                , DescriptionList.text (t Copy.employmentType) (Labels.employmentLabel lang e.employmentType)
                , DescriptionList.text (t Copy.hired) e.hireDate
                ]
            ]
        , Card.view [ Card.title (t Copy.sectionCompensation) ]
            [ if detail.seesCompensation then
                list
                    [ DescriptionList.text (t Copy.salary)
                        (Maybe.map2 Tuple.pair detail.salaryMinor detail.currency
                            |> Maybe.andThen (\( minor, code ) -> Money.currency code |> Maybe.andThen (\c -> Money.fromMinor c minor))
                            |> Maybe.map (Money.toString lang)
                            |> Maybe.withDefault "-"
                        )
                    , DescriptionList.text (t Copy.bonus) (detail.bonusPercent |> Maybe.map (\p -> String.fromInt p ++ " %") |> Maybe.withDefault "-")
                    ]

              else
                hidden
            ]
        , Card.view [ Card.title (t Copy.sectionEmergency) ]
            [ if detail.seesPersonal then
                list
                    [ maybeText (t Copy.emergencyName) (nonEmpty detail.emergencyName)
                    , maybeText (t Copy.emergencyPhone) (nonEmpty detail.emergencyPhone)
                    , maybeText (t Copy.emergencyRelation) (nonEmpty detail.emergencyRelation)
                    ]

              else
                hidden
            ]
        ]
    , if detail.seesPersonal then
        onboardingCard ctx model

      else
        Html.text ""
    , Card.view [ Card.title (t Copy.sectionHistory) ]
        (if detail.seesPersonal then
            [ Table.view HistoryTableMsg
                [ Table.rowId Ids.int .id
                , Table.rowLabel .field
                , Table.remote (Remote.map .items model.history)
                , Table.columns
                    [ Table.text (Table.columnId "at") (t Copy.historyWhen) (\h -> whenText ctx h.at) [ Table.width 160 ]
                    , Table.text (Table.columnId "field") (t Copy.historyField) (.field >> Labels.field lang) []
                    , Table.text (Table.columnId "old") (t Copy.historyOld) .old [ Table.wrap ]
                    , Table.text (Table.columnId "new") (t Copy.historyNew) .new [ Table.wrap ]
                    , Table.text (Table.columnId "actor") (t Copy.historyBy) .actor []
                    ]
                , Table.pageSizes [ 10, 25, 50 ]
                , Table.settings ctx.settings
                , Table.onRetry Refresh
                , Table.ariaLabel (t Copy.sectionHistory)
                , Table.emptyState [ EmptyState.title (t Copy.noHistory) ]
                ]
                model.historyTable
            ]

         else
            [ hidden ]
        )
    ]


{-| A server timestamp in the person's zone and language.
-}
whenText : Context -> Time.Posix -> String
whenText ctx at =
    Settings.dateTime ctx.settings at


onboardingCard : Context -> Model -> Html Msg
onboardingCard ctx model =
    let
        t =
            Ui.t ctx
    in
    Card.view [ Card.title (t Copy.sectionOnboarding) ]
        (RemoteView.view
            [ RemoteView.id "onboarding"
            , RemoteView.onRetry RefreshTasks
            , RemoteView.settings ctx.settings
            , RemoteView.emptyState [ EmptyState.title (t Copy.noOnboarding) ]
            ]
            (Remote.map identity model.tasks)
            (\tasks ->
                if List.isEmpty tasks then
                    [ Text.muted (t Copy.noOnboarding) ]

                else
                    [ Layout.stack [ Layout.gap 2 ]
                        (Text.caption (t (Copy.onboardingProgress (List.length (List.filter .done tasks)) (List.length tasks)))
                            :: List.map (taskRow ctx) tasks
                        )
                    ]
            )
        )


taskRow : Context -> OnboardingTask -> Html Msg
taskRow ctx task =
    Checkbox.view
        [ Checkbox.id ("task-" ++ String.fromInt task.id)
        , Checkbox.label task.title
        , Checkbox.hint (Ui.t ctx (Copy.dueOn task.dueDate))
        , Checkbox.checked task.done
        , Checkbox.onCheck (ToggleTask task)
        ]


nonEmpty : Maybe String -> Maybe String
nonEmpty value =
    value
        |> Maybe.andThen
            (\v ->
                if v == "" then
                    Nothing

                else
                    Just v
            )
