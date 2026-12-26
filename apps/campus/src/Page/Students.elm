module Page.Students exposing (Model, Msg, enter, init, overlays, update, view)

{-| The students: a `ServerList` and three filters (year level, group, status), all kept in the
address (`/students?yearLevel=10&status=active&page=2`). Nothing is asked until `enter`: the
page is made before sign-in.
-}

import Api
import Api.People exposing (Group, StudentRow)
import Api.Views
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Encode as Encode
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StudentFilters as Filters exposing (Filters, noFilters)
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { list : ServerList.State Int StudentRow
    , filters : Filters
    , groups : Remote (List Group)
    , groupSelect : Select.State Int
    , views : SavedViews.State
    , viewsAsked : Bool
    , bulkGroup : Select.State Int
    , pending : Maybe Pending
    , confirm : ConfirmDialog.State
    , counter : Int
    }


{-| A bulk action that waits for the person's confirmation.
-}
type alias Pending =
    { action : Action
    , label : String
    , target : Target
    , count : Int
    , note : String
    }


type Action
    = MoveTo Int
    | SetStatus String


type Target
    = Picked (List Int)
    | Matching { filters : Filters, search : String, except : List Int }


type Msg
    = ListMsg (ServerList.Msg StudentRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer StudentRow))
    | GotGroups (Result Api.Failure (List Group))
    | RetryGroups
    | YearChosen String
    | StatusChosen String
    | ChronicChosen Bool
    | GroupMsg (Select.Msg Int)
    | ClearFilters
    | ViewsMsg SavedViews.Msg
    | GotViews (Result Api.Failure (Maybe (List SavedViews.SavedView)))
    | ViewsSaved (Result Api.Failure (Maybe (List SavedViews.SavedView)))
    | BulkGroupMsg (Select.Msg Int)
    | BulkAsk String Action
    | GotCount String Action Target (Result Api.Failure Int)
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmedBulk
    | BulkMessage
    | CancelBulk
    | BulkDone (Result Api.Failure Int)


init : Model
init =
    { list = (ServerList.init "students" []).state |> ServerList.setParamNames Filters.names
    , filters = noFilters
    , groups = Remote.Loading
    , groupSelect = Select.init "student-group"
    , views = SavedViews.init "student-views"
    , viewsAsked = False
    , bulkGroup = Select.init "student-bulk-group"
    , pending = Nothing
    , confirm = ConfirmDialog.init "student-bulk-dialog"
    , counter = 0
    }


loadGroups : Context -> Cmd Msg
loadGroups context =
    Ui.get context.settings "/api/groups" Api.People.groupsDecoder GotGroups


{-| The route was entered, or its address changed: put the filters and the list where the
address says.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        wanted =
            Filters.fromQuery query |> Filters.allowed (rights context)

        synced =
            { model
                | filters = wanted
                , groupSelect = Select.setValue (String.toInt wanted.group) model.groupSelect
            }

        ( next, cmd, effect ) =
            follow context synced (ListKit.enter Filters.names (Filters.params wanted) query model.list)
    in
    ( { next | viewsAsked = True }
    , Cmd.batch
        [ cmd
        , loadGroups context
        , if model.viewsAsked then
            Cmd.none

          else
            Api.Views.getViews (Context.language context.settings) "students" GotViews
        ]
    , effect
    )


rights : Context -> { attendance : Bool }
rights context =
    { attendance = Context.can context "attendance.read" }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        GotGroups result ->
            Ui.settle model.groups result |> (\( groups, effect ) -> ( { model | groups = groups }, Cmd.none, effect ))

        RetryGroups ->
            ( { model | groups = Remote.refresh model.groups }, loadGroups context, NoEffect )

        YearChosen year ->
            toAddress { model | filters = Filters.setYear year model.filters }

        StatusChosen status ->
            toAddress { model | filters = Filters.setStatus status model.filters }

        ChronicChosen on ->
            toAddress { model | filters = Filters.setChronic on model.filters }

        GroupMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.groupSelect

                group =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                moved =
                    { model | groupSelect = select, filters = Filters.setGroup group model.filters }
            in
            if moved.filters /= model.filters then
                let
                    ( next, _, effect ) =
                        toAddress moved
                in
                ( next, Cmd.map GroupMsg cmd, effect )

            else
                ( moved, Cmd.map GroupMsg cmd, NoEffect )

        ClearFilters ->
            toAddress { model | filters = noFilters, groupSelect = Select.clear model.groupSelect }

        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner model.views

                moved =
                    { model | views = views }

                save =
                    if SavedViews.views views /= SavedViews.views model.views then
                        saveViews context moved

                    else
                        Cmd.none

                locale =
                    Settings.locale context.settings
            in
            if SavedViews.revision views /= SavedViews.revision model.views then
                let
                    filters =
                        SavedViews.active views
                            |> Maybe.map .rule
                            |> Maybe.withDefault Rule.emptyGroup
                            |> Filters.fromRule locale (Remote.withDefault [] model.groups)
                            |> Filters.allowed (rights context)

                    ( next, _, effect ) =
                        toAddress { moved | filters = filters, groupSelect = Select.setValue (String.toInt filters.group) model.groupSelect }
                in
                ( next, Cmd.batch [ Cmd.map ViewsMsg cmd, save ], effect )

            else
                ( moved, Cmd.batch [ Cmd.map ViewsMsg cmd, save ], NoEffect )

        GotViews result ->
            let
                stored =
                    case result of
                        Ok (Just views) ->
                            views

                        _ ->
                            Filters.seededViews (Settings.locale context.settings)

                -- a view that asks for absence is not offered to a role that may not read it
                usable view_ =
                    let
                        asked =
                            Filters.fromRule (Settings.locale context.settings) (Remote.withDefault [] model.groups) view_.rule
                    in
                    Filters.allowed (rights context) asked == asked
            in
            ( { model | views = SavedViews.setViews (List.filter usable stored) model.views }, Cmd.none, unauthorizedOn result )

        ViewsSaved result ->
            ( model, Cmd.none, unauthorizedOn result )

        BulkGroupMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.bulkGroup
            in
            ( { model | bulkGroup = select }, Cmd.map BulkGroupMsg cmd, NoEffect )

        BulkAsk opener action ->
            case ServerList.target Ids.int model.list of
                Nothing ->
                    ( model, Cmd.none, NoEffect )

                Just (ServerList.Picked ids) ->
                    askConfirm context opener action (Picked ids) (List.length ids) model

                Just (ServerList.Matching { query, except }) ->
                    let
                        target =
                            Matching { filters = model.filters, search = String.trim query.search, except = except }
                    in
                    ( model
                    , Api.Views.bulkCount (Context.language context.settings) (targetFields target |> Encode.object) (GotCount opener action target)
                    , NoEffect
                    )

        BulkMessage ->
            case ServerList.target Ids.int model.list of
                Just (ServerList.Picked ids) ->
                    ( model, Cmd.none, GoTo (Route.href Route.MessageNew ++ "?students=" ++ String.join "," (List.map String.fromInt ids)) )

                _ ->
                    ( model, Cmd.none, Caution (Copy.students (Settings.locale context.settings)) (Locale.pick (Settings.locale context.settings) { nb = "En melding går til elevene du huker av i listen, ikke til alle som passer. Send til trinn, klasser eller grupper fra Meldinger.", en = "A message goes to the students you tick in the list, not to all matching. Send to years, groups or sections from Messages." }) )

        GotCount opener action target (Ok count) ->
            askConfirm context opener action target count model

        GotCount _ _ _ (Err failure) ->
            ( model, Cmd.none, failed context failure )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        ConfirmedBulk ->
            case model.pending of
                Just pending ->
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, counter = model.counter + 1 }
                    , Api.Views.bulk (Context.language context.settings)
                        ("campus-" ++ context.keySeed ++ "-bulk" ++ String.fromInt model.counter)
                        (Encode.object (actionFields pending.action ++ targetFields pending.target))
                        BulkDone
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CancelBulk ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeConfirm model

        BulkDone (Ok count) ->
            let
                ( closed, closeCmd, _ ) =
                    closeConfirm model

                cleared =
                    ServerList.mapTable Table.clearSelection closed.list

                ( next, cmd, _ ) =
                    follow context closed (ServerList.refresh cleared.state)
            in
            ( next
            , Cmd.batch [ closeCmd, cmd ]
            , Notice (Locale.pick (Settings.locale context.settings) { nb = "Endringen er lagret", en = "Change saved" }) (People.bulkDone (Settings.locale context.settings) count)
            )

        BulkDone (Err failure) ->
            ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


unauthorizedOn : Result Api.Failure a -> Effect
unauthorizedOn result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Unauthorized

            else
                NoEffect

        Ok _ ->
            NoEffect


failed : Context -> Api.Failure -> Effect
failed context failure =
    if failure.status == 401 then
        Unauthorized

    else
        Caution (People.bulkFailed (Settings.locale context.settings)) (Api.reason (Settings.locale context.settings) failure)


saveViews : Context -> Model -> Cmd Msg
saveViews context model =
    Api.Views.putViews (Context.language context.settings)
        ("campus-" ++ context.keySeed ++ "-views" ++ String.fromInt model.counter)
        "students"
        (SavedViews.views model.views)
        ViewsSaved


askConfirm : Context -> String -> Action -> Target -> Int -> Model -> ( Model, Cmd Msg, Effect )
askConfirm context opener action target count model =
    let
        locale =
            Settings.locale context.settings

        label =
            case action of
                MoveTo id ->
                    People.actionText locale (Remote.withDefault [] model.groups |> List.filter (\g -> g.id == id) |> List.head |> Maybe.map .name |> Maybe.withDefault "")

                SetStatus status ->
                    People.actionText locale status

        note =
            case target of
                Matching m ->
                    People.matchingNote locale (Filters.describe locale (Remote.withDefault [] model.groups) m.filters)

                Picked _ ->
                    ""

        ( confirm, cmd ) =
            ConfirmDialog.open opener model.confirm
    in
    ( { model | confirm = confirm, pending = Just { action = action, label = label, target = target, count = count, note = note } }
    , Cmd.map ConfirmMsg cmd
    , NoEffect
    )


closeConfirm : Model -> ( Model, Cmd Msg, Effect )
closeConfirm model =
    let
        ( confirm, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = confirm, pending = Nothing }, Cmd.map ConfirmMsg cmd, NoEffect )


actionFields : Action -> List ( String, Encode.Value )
actionFields action =
    case action of
        MoveTo id ->
            [ ( "action", Encode.string "setGroup" ), ( "groupId", Encode.int id ) ]

        SetStatus status ->
            [ ( "action", Encode.string "setStatus" ), ( "status", Encode.string status ) ]


targetFields : Target -> List ( String, Encode.Value )
targetFields target =
    case target of
        Picked ids ->
            [ ( "ids", Encode.list Encode.int ids ) ]

        Matching m ->
            [ ( "query"
              , Encode.object
                    (List.map (\( name, value ) -> ( name, Encode.string value )) (Filters.params m.filters ++ [ ( "q", m.search ) ] |> List.filter (\( _, v ) -> v /= "")))
              )
            , ( "except", Encode.list Encode.int m.except )
            ]


{-| The confirmation of a bulk action, for the shell's overlays.
-}
overlays : Settings.Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        count =
            model.pending |> Maybe.map .count |> Maybe.withDefault 0
    in
    [ ConfirmDialog.view ConfirmMsg
        ([ ConfirmDialog.tone Theme.Warning
         , ConfirmDialog.message (model.pending |> Maybe.map (\p -> People.bulkMessage locale p.label p.count) |> Maybe.withDefault "")
         , ConfirmDialog.confirmLabel (People.bulkApply locale)
         , ConfirmDialog.onConfirm ConfirmedBulk
         , ConfirmDialog.onCancel CancelBulk
         , ConfirmDialog.settings settings
         ]
            ++ (case model.pending of
                    Just p ->
                        if String.isEmpty p.note then
                            []

                        else
                            [ ConfirmDialog.consequences [ p.note ] ]

                    Nothing ->
                        []
               )
        )
        model.confirm
        (People.bulkTitle locale count)
    ]


{-| A changed filter goes to the address; `enter` then gives it to the list, which asks the server (page 1).
-}
toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted
    , Cmd.none
    , GoTo (Route.href Route.Students ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (Filters.params wanted.filters)))
    )


follow : Context -> Model -> ServerList.Step Int StudentRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "students"
                , route = Route.Students
                , params = []
                , decoder = Api.People.studentRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


columns : Settings.Settings -> Locale -> { attendance : Bool, fees : Bool } -> List (Table.Column StudentRow Msg)
columns settings locale may =
    [ Table.text (Table.columnId "number") (People.number locale) .number [ Table.width 130, Table.cell (\s -> ListKit.link settings (Route.StudentDetail s.id) s.number) ]
    , Table.text (Table.columnId "name") (People.name locale) (\s -> s.lastName ++ ", " ++ s.firstName) [ Table.minWidth 220 ]
    , Table.int (Table.columnId "yearLevel") (People.yearLabel locale) .yearLevel [ Table.alignRight, Table.width 100 ]
    , Table.text (Table.columnId "group") (People.groupLabel locale) .group [ Table.width 100 ]
    , Table.badge (Table.columnId "status") (People.filterStatus locale) (\s -> ( Ui.statusTone s.status, Copy.statusName locale s.status )) []
    , Table.text (Table.columnId "primaryGuardian") (People.primaryGuardian locale) (\s -> Maybe.withDefault "" s.primaryGuardian) [ Table.minWidth 180, Table.unsortable ]
    ]
        ++ (if may.attendance then
                [ Table.text (Table.columnId "attendance")
                    (Locale.pick locale { nb = "Oppmøte 30 dager", en = "Attendance 30 days" })
                    (\s -> s.attendanceBp |> Maybe.map (\bp -> Format.percent locale 1 (toFloat bp / 10000)) |> Maybe.withDefault "")
                    [ Table.alignRight, Table.width 150 ]
                ]

            else
                []
           )
        ++ (if may.fees then
                [ Table.text (Table.columnId "balance") (Locale.pick locale { nb = "Rest", en = "Balance" }) (.balance >> Maybe.map (Money.toString locale) >> Maybe.withDefault "") [ Table.alignRight, Table.width 150 ] ]

            else
                []
           )


bulkButtons : Context -> Model -> List (Html Msg)
bulkButtons context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        group =
            Select.value model.bulkGroup
    in
    [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignEnd ]
        ([ Select.view BulkGroupMsg
            [ Select.label (People.bulkGroupLabel locale)
            , Select.remote (Remote.map (List.map (\g -> Select.option g.id g.name)) model.groups)
            , Select.onRetry RetryGroups
            , Select.clearable
            , Select.size Theme.Small
            , Select.settings settings
            ]
            model.bulkGroup
         , Button.view
            [ Button.small
            , Button.id "bulk-move"
            , Button.disabled (group == Nothing)
            , Button.onClick (BulkAsk "bulk-move" (MoveTo (Maybe.withDefault 0 group)))
            , Button.settings settings
            ]
            (People.bulkMove locale)
         , Button.view [ Button.small, Button.id "bulk-leave", Button.onClick (BulkAsk "bulk-leave" (SetStatus "leave")), Button.settings settings ] (People.bulkSetLeave locale)
         , Button.view [ Button.small, Button.id "bulk-active", Button.onClick (BulkAsk "bulk-active" (SetStatus "active")), Button.settings settings ] (People.bulkSetActive locale)
         ]
            ++ (if Context.can context "message.send" then
                    [ Button.view [ Button.small, Button.id "bulk-message", Button.onClick BulkMessage, Button.settings settings ] (Locale.pick locale { nb = "Send melding til foresatte", en = "Message guardians" }) ]

                else
                    []
               )
        )
    ]


{-| Filters that hide everyone: "No students match" with the way back; no students at all: add the first.
-}
emptyState : Context -> Filters -> List (EmptyState.Attribute Msg)
emptyState context f =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    if f /= noFilters then
        [ EmptyState.title (People.noMatch locale)
        , EmptyState.actions [ Button.view [ Button.secondary, Button.id "student-empty-clear", Button.onClick ClearFilters, Button.settings settings ] (Copy.clearFilters locale) ]
        ]

    else if Context.can context "student.write" then
        [ EmptyState.title (People.noStudents locale)
        , EmptyState.actions [ Button.view [ Button.primary, Button.id "student-empty-new", Button.href (Link.internal (Route.href Route.StudentNew)), Button.settings settings ] (People.addFirst locale) ]
        ]

    else
        [ EmptyState.title (People.noStudents locale) ]


exportLink : Context -> Model -> Html Msg
exportLink context model =
    Html.a
        [ Attributes.href (Api.exportUrl "students/export.csv" (Filters.params model.filters) (ServerList.query model.list))
        , Attributes.download ""
        , Attributes.id "student-export"
        ]
        [ Html.text (People.exportAll (Settings.locale context.settings)) ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        f =
            model.filters
    in
    ListKit.frame
        { title = Copy.students locale
        , intro = People.studentsIntro locale
        , actions =
            exportLink context model
                :: (if Context.can context "student.write" then
                        [ Button.view
                            [ Button.primary
                            , Button.icon Icon.plus
                            , Button.href (Link.internal (Route.href Route.StudentNew))
                            , Button.id "student-new"
                            , Button.settings settings
                            ]
                            (Locale.pick locale { nb = "Ny elev", en = "New student" })
                        ]

                    else
                        []
                   )
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (People.filterYear locale)
                    , SegmentedControl.id "student-year"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (People.allYears locale)
                            :: List.map (\y -> SegmentedControl.option y y) Filters.years
                        )
                    , SegmentedControl.selected f.year
                    , SegmentedControl.onChange YearChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (People.filterStatus locale)
                    , SegmentedControl.id "student-status"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (People.allYears locale)
                            :: List.map (\s -> SegmentedControl.option s (Copy.statusName locale s)) Filters.statuses
                        )
                    , SegmentedControl.selected f.status
                    , SegmentedControl.onChange StatusChosen
                    ]
                , if (rights context).attendance then
                    Switch.view
                        [ Switch.id "student-chronic"
                        , Switch.label (Locale.pick locale { nb = "Kronisk fravær", en = "Chronic absence" })
                        , Switch.checked (f.chronic == "true")
                        , Switch.onCheck ChronicChosen
                        , Switch.settings settings
                        ]

                  else
                    Html.text ""
                , Select.view GroupMsg
                    [ Select.label (People.filterGroup locale)
                    , Select.remote (Remote.map (List.map (\g -> Select.option g.id g.name)) model.groups)
                    , Select.onRetry RetryGroups
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.groupSelect
                , SavedViews.view ViewsMsg
                    [ SavedViews.currentRule (Filters.ruleOf f)
                    , SavedViews.label (People.savedViewsLabel locale)
                    , SavedViews.settings settings
                    ]
                    model.views
                , if f /= noFilters then
                    Button.view [ Button.secondary, Button.small, Button.id "student-clear", Button.onClick ClearFilters, Button.settings settings ] (Copy.clearFilters locale)

                  else
                    Html.text ""
                ]
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (People.studentsLabel locale)
                , Table.settings settings
                , Table.columns (columns settings locale { attendance = Context.can context "attendance.read", fees = Context.can context "fees.read" })
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (People.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.sortableColumns (List.map Table.columnId [ "number", "name", "yearLevel", "group", "status", "attendance", "balance" ])
                , Table.selectable
                , Table.bulkActions (bulkButtons context model)
                , Table.exportCsv "students.csv"
                , Table.emptyState (emptyState context f)
                ]
                model.list
            ]
        )
