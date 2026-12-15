module Page.Projects exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , update
    , view
    )

{-| Projects: the list, the detail of one project and the create and edit form (admins).
-}

import Api exposing (Failure, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.Project as Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route exposing (ProjectsTarget(..))


type Event
    = Saved ProjectDetail
    | Expired


type alias Fields =
    { key : Form.Field String
    , name : Form.Field String
    , description : Form.Field String
    , lead : Form.Field (Maybe Int)
    , archived : Form.Field Bool
    }


type alias Values =
    { key : String
    , name : String
    , description : Maybe String
    , lead : Maybe Int
    , archived : Bool
    }


form : Form.Form () Fields Values
form =
    Spec.define "project" Fields Values
        |> Spec.with (Spec.text "Key" |> Spec.required |> Spec.rules [ Validate.maxLength 6 ])
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Description" |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.choice Ids.int "Lead" |> Spec.serverKey "leadId")
        |> Spec.with (Spec.toggle "Archived")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { target : ProjectsTarget
    , list : Remote (List Api.Project)
    , table : Table.State Int
    , detail : Remote ProjectDetail
    , users : Remote (List (Select.Option Int))
    , form : Form.State ()
    , keys : Api.KeyBook
    }


type Msg
    = TableMsg Table.Msg
    | GotList (Result Failure (List Api.Project))
    | GotDetail (Result Failure ProjectDetail)
    | GotUsers (Result Failure (List Api.User))
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure ProjectDetail)
    | Reload


init : Context -> ProjectsTarget -> ( Model, Cmd Msg )
init ctx target =
    let
        prefix =
            ctx.keySeed

        model =
            { target = target
            , list = Remote.NotAsked
            , table = Table.init "projects"
            , detail = Remote.NotAsked
            , users = Remote.NotAsked
            , form = Form.init form
            , keys = Api.newKeyBook prefix
            }
    in
    load model


load : Model -> ( Model, Cmd Msg )
load model =
    case model.target of
        ProjectsListing ->
            ( { model | list = Remote.refresh model.list }, Api.get "projects" Api.projectsDecoder GotList )

        ProjectsDetail id ->
            ( { model | detail = Remote.refresh model.detail }, Api.get ("projects/" ++ String.fromInt id) Api.projectDetailDecoder GotDetail )

        ProjectsCreate ->
            ( { model | users = Remote.refresh model.users }, Api.get "users" Api.usersDecoder GotUsers )

        ProjectsEdit id ->
            ( { model | detail = Remote.refresh model.detail, users = Remote.refresh model.users }
            , Cmd.batch
                [ Api.get ("projects/" ++ String.fromInt id) Api.projectDetailDecoder GotDetail
                , Api.get "users" Api.usersDecoder GotUsers
                ]
            )


fill : ProjectDetail -> Form.State () -> Form.State ()
fill detail state =
    state
        |> Form.set fields.key detail.project.key
        |> Form.set fields.name detail.project.name
        |> Form.set fields.description detail.project.description
        |> Form.set fields.lead detail.leadId
        |> Form.set fields.archived detail.project.archived
        |> Form.markClean


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update { settings } msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotList result ->
            ( { model | list = Remote.settle model.list (Result.mapError Api.failureProblem result) }, Cmd.none, expiredOf result )

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model | detail = Remote.settle model.detail (Ok detail), form = fill detail model.form }, Cmd.none, Nothing )

                Err failure ->
                    ( { model | detail = Remote.settle model.detail (Err (Api.failureProblem failure)) }, Cmd.none, expiredOf result )

        GotUsers result ->
            ( { model
                | users =
                    Remote.settle model.users
                        (result |> Result.map (List.map (\u -> Select.option u.id u.name)) |> Result.mapError Api.failureProblem)
              }
            , Cmd.none
            , Nothing
            )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale settings) form model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

                Just request ->
                    let
                        body =
                            encode model.target request.values

                        ( key, keys ) =
                            Api.keyFor body model.keys

                        ( method, path ) =
                            case model.target of
                                ProjectsEdit id ->
                                    ( "PUT", "projects/" ++ String.fromInt id )

                                _ ->
                                    ( "POST", "projects" )
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = method, path = path, body = Just body, key = Just key } Api.projectDetailDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

        Replied ticket (Ok detail) ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok "saved") form model.form
            in
            ( { model | form = state, keys = Api.keyDone model.keys }, Cmd.map FormMsg cmd, Just (Saved detail) )

        Replied ticket (Err failure) ->
            let
                error =
                    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
                        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

                    else
                        Submission.Failed (Api.failureProblem failure)

                ( state, cmd ) =
                    Form.finish ticket (Err error) form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, expiredOf (Err failure) )


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


encode : ProjectsTarget -> Values -> E.Value
encode target v =
    let
        lead =
            Maybe.map E.int v.lead |> Maybe.withDefault E.null

        description =
            E.string (Maybe.withDefault "" v.description)
    in
    case target of
        ProjectsEdit _ ->
            E.object [ ( "name", E.string v.name ), ( "description", description ), ( "leadId", lead ), ( "archived", E.bool v.archived ) ]

        _ ->
            E.object [ ( "key", E.string v.key ), ( "name", E.string v.name ), ( "description", description ), ( "leadId", lead ) ]



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        isAdmin =
            ctx.can "project.manage"
    in
    case model.target of
        ProjectsListing ->
            listView settings isAdmin model

        ProjectsDetail _ ->
            detailView settings isAdmin model

        ProjectsCreate ->
            formPage settings model

        ProjectsEdit id ->
            Layout.stack [ Layout.gap 4 ]
                (header settings (Copy.editProject (Settings.locale settings)) ("/projects/" ++ String.fromInt id)
                    :: RemoteView.view [ RemoteView.id "project-form-record", RemoteView.onRetry Reload, RemoteView.settings settings ] model.detail (\_ -> [ formView settings model ])
                )


header : Settings -> String -> String -> Html Msg
header settings title back =
    PageHeader.view [ PageHeader.title title, PageHeader.backLink { href = back, label = Copy.cancel (Settings.locale settings) } ]


listView : Settings -> Bool -> Model -> Html Msg
listView settings isAdmin model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.projects l)
            , PageHeader.subtitle (Copy.projectsHint l)
            , PageHeader.actions
                (if isAdmin then
                    [ Button.view [ Button.primary, Button.href (Link.internal "/projects/new"), Button.settings settings ] (Copy.newProject l) ]

                 else
                    []
                )
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .key
            , Table.ariaLabel (Copy.projects l)
            , Table.remote model.list
            , Table.columns
                [ Table.text (Table.columnId "key") (Copy.key l) .key [ Table.width 100, Table.cell (\p -> Link.view [ Link.settings settings ] (Link.internal ("/projects/" ++ String.fromInt p.id)) p.key) ]
                , Table.text (Table.columnId "name") (Copy.name l) .name [ Table.minWidth 200 ]
                , Table.text (Table.columnId "lead") (Copy.lead l) (\p -> nonEmptyOr (Copy.noLead l) p.leadName) [ Table.width 170 ]
                , Table.int (Table.columnId "issues") (Copy.issues l) .issueCount [ Table.width 100, Table.alignRight ]
                , Table.int (Table.columnId "open") (Copy.openIssues l) .openCount [ Table.width 100, Table.alignRight ]
                , Table.progress (Table.columnId "done") (Copy.done l) donePercent [ Table.width 160 ]
                , Table.status (Table.columnId "state")
                    (Copy.status l)
                    (\p ->
                        if p.archived then
                            ( Theme.Neutral, Copy.archived l )

                        else
                            ( Theme.Success, Copy.active l )
                    )
                    [ Table.width 110 ]
                ]
            , Table.searchable
            , Table.settings settings
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (Copy.noProjects l), EmptyState.settings settings ]
            ]
            model.table
        ]


donePercent : Api.Project -> Float
donePercent p =
    if p.issueCount == 0 then
        0

    else
        toFloat (p.issueCount - p.openCount) * 100 / toFloat p.issueCount


nonEmptyOr : String -> String -> String
nonEmptyOr fallback value =
    if value == "" then
        fallback

    else
        value


detailView : Settings -> Bool -> Model -> Html Msg
detailView settings isAdmin model =
    let
        l =
            Settings.locale settings

        title =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.project.key ++ " · " ++ d.project.name) |> Maybe.withDefault (Copy.projects l)
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = "/projects", label = Copy.projects l }
            , PageHeader.actions
                (case ( isAdmin, Remote.toMaybe model.detail ) of
                    ( True, Just d ) ->
                        [ Button.view [ Button.href (Link.internal ("/projects/" ++ String.fromInt d.project.id ++ "/edit")), Button.settings settings ] (Copy.edit l) ]

                    _ ->
                        []
                )
            ]
            :: RemoteView.view [ RemoteView.id "project-detail", RemoteView.onRetry Reload, RemoteView.settings settings ] model.detail (detailBody settings)
        )


detailBody : Settings -> ProjectDetail -> List (Html Msg)
detailBody settings d =
    let
        l =
            Settings.locale settings
    in
    [ Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 360 ]
        [ Card.view [ Card.title (Copy.description l) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ if d.project.description == "" then
                    Text.muted "-"

                  else
                    Markdown.view [ Markdown.headingOffset 2, Markdown.settings settings ] d.project.description
                , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
                    [ DescriptionList.text (Copy.lead l) (nonEmptyOr (Copy.noLead l) d.project.leadName)
                    , DescriptionList.text (Copy.issues l) (String.fromInt d.project.issueCount)
                    , DescriptionList.text (Copy.openIssues l) (String.fromInt d.project.openCount)
                    , DescriptionList.html (Copy.status l)
                        (if d.project.archived then
                            Badge.status Theme.Neutral (Copy.archived l)

                         else
                            Badge.status Theme.Success (Copy.active l)
                        )
                    ]
                ]
            ]
        , Card.view [ Card.title (Copy.workflow l) ]
            [ Layout.stack [ Layout.gap 2 ]
                (List.map (\s -> Layout.row [ Layout.gap 3, Layout.alignCenter ] [ Badge.status (categoryTone s.category) s.name, Text.caption s.key ]) d.workflow)
            ]
        , Card.view [ Card.title (Copy.members l ++ " (" ++ String.fromInt (List.length d.members) ++ ")") ]
            [ if List.isEmpty d.members then
                Text.muted (Copy.noMembers l)

              else
                Layout.stack [ Layout.gap 1 ] (List.map (\u -> Text.text (u.name ++ " · " ++ u.role)) d.members)
            ]
        , Card.view [ Card.title (Copy.labelsLabel l) ]
            [ if List.isEmpty d.labels then
                Text.muted (Copy.noLabels l)

              else
                Layout.row [ Layout.gap 2, Layout.wrap ] (List.map (\label -> Badge.view [ Badge.tone Theme.Info, Badge.settings settings ] (label.name ++ " " ++ String.fromInt label.issueCount)) d.labels)
            ]
        ]
    ]


categoryTone : String -> Theme.Tone
categoryTone category =
    case category of
        "done" ->
            Theme.Success

        "doing" ->
            Theme.Primary

        _ ->
            Theme.Neutral


formPage : Settings -> Model -> Html Msg
formPage settings model =
    Layout.stack [ Layout.gap 4 ]
        [ header settings (Copy.newProject (Settings.locale settings)) "/projects"
        , formView settings model
        ]


formView : Settings -> Model -> Html Msg
formView settings model =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        editing =
            case model.target of
                ProjectsEdit _ ->
                    True

                _ ->
                    False
    in
    FormLayout.view [ FormLayout.id "project-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.projectSection l)
            (Copy.projectSectionHint l)
            [ FormLayout.grid 2
                [ Form.textInput v fields.key [ TextInput.label (Copy.key l), TextInput.hint (Copy.keyHint l), TextInput.disabled editing, TextInput.autofocus ]
                , Form.textInput v fields.name [ TextInput.label (Copy.name l) ]
                , FormLayout.fullRow (Form.textArea v fields.description [ TextArea.label (Copy.description l), TextArea.rows 4 ])
                , Form.select v fields.lead model.users [ Select.label (Copy.lead l), Select.clearable, Select.placeholder (Copy.noLead l), Select.settings settings ]
                ]
            ]
        , if editing then
            Form.switch v fields.archived [ Switch.label (Copy.archived l) ]

          else
            Html.text ""
        , FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.id "project-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
