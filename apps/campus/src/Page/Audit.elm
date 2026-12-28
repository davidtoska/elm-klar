module Page.Audit exposing (Model, Msg, actions, enter, entities, init, overlays, toldChange, update, view)

{-| Screen 29, the audit log: what was done, by whom and when, newest first. The filters (entity,
action, user and a date range) are the chips of a filter bar and are also kept in the address, so a
link from another screen can say "everything done to this section"; a row opens a drawer with the
entry and the fields it changed.
-}

import Api
import Api.Admin exposing (AuditRow, User)
import Api.Views
import Context exposing (Context)
import Copy.Admin as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Button as Button
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int AuditRow
    , asked : Bool
    , users : List User
    , usersFailed : Bool
    , drawer : Drawer.State
    , open : Maybe AuditRow
    , reverting : Bool
    , outcome : Maybe (Result String Int)
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg AuditRow)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer AuditRow))
    | GotUsers (Result Remote.Problem (ServerList.Answer User))
    | OpenRow AuditRow
    | Close
    | DrawerMsg Drawer.Msg
    | Revert Int
    | Reverted (KlarApi.Reply Int)


init : String -> Model
init nonce =
    { list = (ServerList.init "audit" []).state
    , asked = False
    , users = []
    , usersFailed = False
    , drawer = Drawer.init "audit-drawer"
    , open = Nothing
    , reverting = False
    , outcome = Nothing
    , keys = KlarApi.keys nonce
    }


entities : List String
entities =
    [ "student", "guardian", "staff", "course", "section", "lesson", "meeting", "room", "term", "user", "school", "attendance", "staff_absence", "application", "intake", "calendar_event", "message", "absence_notice", "report_card", "invoice", "fee_item", "report", "preferences", "savedViews", "saved_views" ]


actions : List String
actions =
    [ "student.create", "student.update", "student.withdraw", "student.bulk", "guardian.create", "guardian.update", "staff.create", "staff.update", "course.create", "course.update", "section.update", "section.roster", "section.waitlist", "enrolment.drop", "enrolment.move", "enrolment.promote", "lesson.create", "lesson.update", "meeting.create", "meeting.update", "meeting.end", "room.create", "room.update", "register.save", "register.remind", "attendance.excuse", "followup.contacted", "followup.resolved", "notice.create", "notice.update", "notice.delete", "gradebook.setup", "gradebook.scores", "gradebook.submit", "gradebook.approve", "gradebook.return", "gradebook.finals", "reportcard.comment", "reportcard.publish", "reportcard.reissue", "attendance.revert", "term.status", "term.dates", "term.close", "school.update", "user.create", "user.update", "message.create", "message.update", "message.send", "note.create", "application.create", "application.import", "application.update", "application.move", "application.reorder", "application.documents", "intake.update", "invoice.create", "invoice.update", "invoice.issue", "invoice.void", "invoice.remind", "invoice.credit", "billing.run", "payment.create", "payment.reverse", "feeItem.update", "calendar.create", "calendar.update", "calendar.delete", "absence.create", "absence.update", "absence.delete", "export.csv", "auth.login", "auth.logout", "auth.failed", "auth.switch", "preferences.update", "savedViews.update", "views.save" ]


{-| The fields of the filter bar: what the server can filter on, one condition each.
-}
fields : Locale -> List User -> List (Rule.Field AuditRow)
fields locale users =
    let
        choice label value =
            { value = value, label = label }
    in
    [ Rule.choiceField "entity" (Words.filterEntity locale) (List.map (\e -> choice (Words.entityName locale e) e) entities) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "action" (Words.filterAction locale) (List.map (\a -> choice (Words.actionName locale a) a) actions) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "user" (Words.filterUser locale) (List.map (\u -> choice u.name (String.fromInt u.id)) users) (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.dateField "from" (Words.filterFrom locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.GreaterOrEqual ]
    , Rule.dateField "to" (Words.filterTo locale) (\_ -> Nothing)
        |> Rule.withOperators [ Rule.LessOrEqual ]
    ]


{-| The address parameters a rule says (the first value of each condition).
-}
paramsOf : Locale -> List User -> Rule.Rule -> List ( String, String )
paramsOf locale users rule =
    let
        known =
            fields locale users

        one name =
            Rule.valuesOf known name rule |> Maybe.andThen List.head

        day name =
            Rule.conditionsOn known name rule |> List.head |> Maybe.andThen (.values >> List.head)
    in
    [ ( "entity", one "entity" ), ( "action", one "action" ), ( "user", one "user" ), ( "from", day "from" ), ( "to", day "to" ) ]
        |> List.filterMap (\( name, value ) -> Maybe.map (Tuple.pair name) value)
        |> List.filter (\( _, value ) -> value /= "")


{-| The rule an address says: the parameters it carries as one condition each.
-}
ruleOf : String -> Rule.Rule
ruleOf query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\pair ->
                        case String.split "=" pair of
                            [ name, value ] ->
                                if value /= "" then
                                    Just ( name, value )

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )

        condition ( name, value ) =
            case name of
                "entity" ->
                    Just (Rule.is name value)

                "action" ->
                    Just (Rule.is name value)

                "user" ->
                    Just (Rule.is name value)

                "from" ->
                    Just (Rule.when name Rule.GreaterOrEqual [ value ])

                "to" ->
                    Just (Rule.when name Rule.LessOrEqual [ value ])

                _ ->
                    Nothing
    in
    Rule.allOf (List.filterMap condition pairs)


loadUsers : Context -> Cmd Msg
loadUsers context =
    Ui.get context.settings "/api/users?pageSize=100" (KlarApi.pageDecoder Api.Admin.userDecoder) GotUsers


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        first =
            ServerList.fromQueryString query model.list

        second =
            ServerList.setRule (ruleOf query) first.state

        merged =
            if List.isEmpty second.requests then
                first

            else
                { second | cmd = Cmd.batch [ first.cmd, second.cmd ] }

        ( next, cmd, effect ) =
            follow context
                model
                (if List.isEmpty merged.requests && not model.asked then
                    ServerList.refresh merged.state

                 else
                    merged
                )
    in
    ( next
    , if model.asked then
        cmd

      else
        Cmd.batch [ cmd, loadUsers context ]
    , effect
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    let
                        ( next, cmd, effect ) =
                            follow context model step
                    in
                    case ( model.usersFailed, result ) of
                        ( True, Ok _ ) ->
                            ( { next | usersFailed = False }, Cmd.batch [ cmd, loadUsers context ], effect )

                        _ ->
                            ( next, cmd, effect )

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        GotUsers (Ok answer) ->
            ( { model | users = answer.rows }, Cmd.none, NoEffect )

        GotUsers (Err _) ->
            ( { model | usersFailed = True }, Cmd.none, NoEffect )

        OpenRow row ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("audit-" ++ String.fromInt row.id) model.drawer
            in
            ( { model | drawer = drawer, open = Just row, outcome = Nothing }, Cmd.map DrawerMsg cmd, NoEffect )

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        Revert batch ->
            let
                ( keys, sending ) =
                    Api.Views.revertExcuse (Context.language context.settings) batch Reverted model.keys
            in
            ( { model | reverting = True, outcome = Nothing, keys = keys }, sending, NoEffect )

        Reverted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                outcome =
                    Result.mapError (Api.reason (Settings.locale context.settings)) result

                ( next, cmd, effect ) =
                    follow context { model | reverting = False, outcome = Just outcome, keys = keys } (ServerList.refresh model.list)
            in
            ( next
            , cmd
            , if Ui.ended result == Unauthorized then
                Unauthorized

              else
                effect
            )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )


follow : Context -> Model -> ServerList.Step Int AuditRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "audit"
                , route = Route.AuditLog
                , params = paramsOf (Settings.locale context.settings) model.users (ServerList.rule step.state)
                , decoder = Api.Admin.auditRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


columns : Settings.Settings -> Locale -> List (Table.Column AuditRow Msg)
columns settings locale =
    [ Table.text (Table.columnId "at")
        (Words.colWhen locale)
        (\r -> Settings.dateTime settings r.at)
        [ Table.width 150, Table.unsortable ]
    , Table.text (Table.columnId "user") (Words.colUser locale) .user [ Table.width 170, Table.unsortable ]
    , Table.text (Table.columnId "action") (Words.colAction locale) (.action >> Words.actionName locale) [ Table.width 200, Table.unsortable ]
    , Table.text (Table.columnId "summary")
        (Words.colSummary locale)
        .summary
        [ Table.minWidth 260
        , Table.unsortable
        , Table.cell (\r -> Button.view [ Button.ghost, Button.small, Button.onClick (OpenRow r), Button.settings settings ] r.summary)
        ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        users =
            model.users
    in
    ListKit.frame
        { title = Words.auditTitle locale
        , intro = Words.auditIntro locale
        , actions = []
        }
        (Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields locale users)
                , FilterBar.ariaLabel (Words.auditFilterBar locale)
                , FilterBar.settings settings
                ]
                model.list
            , table settings locale model
            ]
        )


table : Settings.Settings -> Locale -> Model -> Html Msg
table settings locale model =
    ServerList.viewTable ListMsg
        [ Table.ariaLabel (Words.auditAria locale)
        , Table.settings settings
        , Table.columns (columns settings locale)
        , Table.rowId Ids.int .id
        , Table.searchable
        , Table.searchPlaceholder (Words.searchAudit locale)
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.emptyState [ EmptyState.title (Words.noEvents locale) ]
        ]
        model.list


{-| A bulk excuse can be taken back from here for a day; the server refuses it afterwards.
-}
revertPart : Settings.Settings -> Locale -> Model -> AuditRow -> Html Msg
revertPart settings locale model row =
    case ( row.action, row.entityId ) of
        ( "attendance.excuse", Just batch ) ->
            Layout.stack [ Layout.gap 2 ]
                [ case model.outcome of
                    Just (Ok count) ->
                        Alert.view [ Alert.id "audit-reverted", Alert.tone Theme.Success, Alert.settings settings ] (Words.reverted locale count)

                    Just (Err message) ->
                        Alert.view [ Alert.id "audit-revert-refused", Alert.tone Theme.Danger, Alert.settings settings ] message

                    Nothing ->
                        Text.secondary (Words.revertHint locale)
                , Layout.row []
                    [ Button.view
                        [ Button.secondary
                        , Button.id "audit-revert"
                        , Button.loading model.reverting
                        , Button.disabled (Maybe.map isOk model.outcome |> Maybe.withDefault False)
                        , Button.onClick (Revert batch)
                        , Button.settings settings
                        ]
                        (Words.revertBatch locale)
                    ]
                ]

        _ ->
            Html.text ""


isOk : Result x a -> Bool
isOk result =
    case result of
        Ok _ ->
            True

        Err _ ->
            False


{-| A changed field in words, with its values as the rest of the pages write them.
-}
toldChange : Settings.Settings -> String -> { field : String, from : String, to : String } -> { label : String, from : String, to : String }
toldChange settings entity change =
    let
        locale =
            Settings.locale settings

        plain _ =
            { label = Words.fieldName locale change.field
            , from = Ui.changed settings change.field change.from
            , to = Ui.changed settings change.field change.to
            }
    in
    if entity == "preferences" then
        case Words.preference locale change of
            Just told ->
                told

            Nothing ->
                plain ()

    else
        plain ()


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        written value =
            if value == "" then
                Nothing

            else
                Just value

        entry row =
            AuditLog.entry { id = row.id, actor = row.user, action = row.summary, at = row.at }
                |> (\base ->
                        if List.isEmpty row.changes then
                            base

                        else
                            AuditLog.withDiff
                                (Diff.fields
                                    (List.map
                                        (\change ->
                                            let
                                                told =
                                                    toldChange settings row.entity change
                                            in
                                            { label = told.label, before = written told.from, after = written told.to }
                                        )
                                        row.changes
                                    )
                                )
                                base
                   )
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose Close, Drawer.large, Drawer.settings settings ]
        model.drawer
        (Words.event locale)
        (case model.open of
            Just row ->
                [ AuditLog.view
                    [ AuditLog.id "audit-entry", AuditLog.settings settings ]
                    { label = Words.event locale
                    , ids = Ids.int
                    , entries = Remote.Loaded [ entry row ]
                    }
                , revertPart settings locale model row
                ]

            Nothing ->
                []
        )
    ]
