module Page.UserForm exposing (Model, Msg, TeamRow, Values, fill, form, init, isDirty, update, view)

{-| Administration: a new person (`/admin/users/new`) or an edited one (`/admin/users/:id/edit`) on
`Klar.Form`. The team memberships are repeating rows (`Spec.rows`: a team and "lead"); the server's
field problems (`email` taken, `teams.1.teamId` twice, the last admin's role) come back through
`KlarApi.submissionError`; an edit sends the version it was loaded at, and a 409 shows both versions field by field
(`Klar.ConflictResolver`), so that nothing is typed again.
-}

import Api
import Api.Admin as Admin exposing (UserRow)
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as Copy
import Html exposing (Html)
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.ConflictResolver as Conflict
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Validate as Validate
import Merge
import Route
import Teams



-- THE DECLARATION


type alias TeamRow =
    { teamId : Int, isLead : Bool }


type alias TeamFields =
    { teamId : Form.Field (Maybe Int)
    , isLead : Form.Field Bool
    }


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , role : Form.Field (Maybe String)
    , title : Form.Field String
    , timeZone : Form.Field (Maybe String)
    , teams : Form.Field (Form.Rows TeamFields)
    }


type alias Values =
    { name : String
    , email : String
    , role : String
    , title : Maybe String
    , timeZone : String
    , teams : List TeamRow
    }


teamForm : Form.Form () TeamFields TeamRow
teamForm =
    Spec.define "team" TeamFields TeamRow
        |> Spec.with (Spec.choice Ids.int "Team" |> Spec.label (named "Team" "Team") |> Spec.required |> Spec.serverKey "teamId")
        |> Spec.with (Spec.toggle "Lead" |> Spec.label (named "Lead of this team" "Leder for dette teamet") |> Spec.serverKey "isLead")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "user" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Email" |> Spec.label (named "Email" "E-post") |> Spec.required |> Spec.rules [ Validate.email, Validate.maxLength 200 ] |> Spec.serverKey "email")
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label (named "Role" "Rolle") |> Spec.required |> Spec.serverKey "role")
        |> Spec.with (Spec.text "Job title" |> Spec.label (named "Job title" "Stilling") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "Time zone" |> Spec.label (named "Time zone" "Tidssone") |> Spec.required |> Spec.serverKey "timeZone")
        |> Spec.with (Spec.rows { label = "Teams", item = named "Team" "Team" } teamForm |> Spec.label (named "Teams" "Team") |> Spec.atMost 20 |> Spec.serverKey "teams")
        |> Spec.build


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


{-| Loads a record into the form; `Form.Check.roundTrip` proves it against `form`.
-}
fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.email v.email
        |> Form.set fields.role (Just v.role)
        |> Form.set fields.title (Maybe.withDefault "" v.title)
        |> Form.set fields.timeZone (Just v.timeZone)
        |> Form.fillRows fields.teams fillTeam v.teams


fillTeam : TeamRow -> TeamFields -> Form.State () -> Form.State ()
fillTeam row f state =
    state
        |> Form.set f.teamId (Just row.teamId)
        |> Form.set f.isLead row.isLead


fromUser : UserRow -> Values
fromUser u =
    { name = u.name
    , email = u.email
    , role = u.role
    , title =
        if String.isEmpty u.title then
            Nothing

        else
            Just u.title
    , timeZone = u.timeZone
    , teams = List.map (\t -> { teamId = t.id, isLead = t.isLead }) u.teams
    }



-- THE MODEL


type alias Model =
    { editing : Maybe Int
    , form : Form.State ()
    , loaded : Remote String
    , version : Int
    , keys : KlarApi.Keys
    , base : Maybe Values
    , theirs : Maybe UserRow
    , resolver : Conflict.State
    , ownRole : ConfirmDialog.State
    }


type Msg
    = FormMsg Form.Msg
    | GotUser Int (Result Remote.Problem UserRow)
    | Retry
    | Save
    | Replied Submission.Ticket (KlarApi.Reply UserRow)
    | ConflictMsg Conflict.Msg
    | ConflictShown
    | Merged
    | Cancel
    | OwnRoleMsg ConfirmDialog.Msg
    | OwnRoleConfirmed


init : Context -> Maybe Int -> ( Model, Cmd Msg, List Out )
init ctx editing =
    ( { editing = editing
      , form = Form.init form |> Form.set fields.role (Just "engineer") |> Form.set fields.timeZone (Just ctx.user.timeZone) |> Form.markClean
      , loaded =
            if editing == Nothing then
                Remote.Loaded ""

            else
                Remote.Loading
      , version = 0
      , keys = KlarApi.keys ctx.keySeed
      , base = Nothing
      , theirs = Nothing
      , resolver = Conflict.init "user-conflict"
      , ownRole = ConfirmDialog.init "own-role-dialog"
      }
    , Maybe.map (load ctx) editing |> Maybe.withDefault Cmd.none
    , []
    )


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Settings.locale ctx.settings) ("/users/" ++ String.fromInt id) Admin.userDecoder (GotUser id)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        GotUser id result ->
            case ( result, model.editing == Just id ) of
                ( _, False ) ->
                    ( model, Cmd.none, [] )

                ( Ok u, True ) ->
                    ( { model | loaded = Remote.Loaded u.name, form = Form.init form |> fill (fromUser u) |> Form.markClean, version = u.version, base = Just (fromUser u) }, Cmd.none, [] )

                ( Err failure, True ) ->
                    failed failure ( { model | loaded = Remote.Failed failure }, Cmd.none, [] )

        Retry ->
            ( { model | loaded = Remote.Loading }, Maybe.map (load ctx) model.editing |> Maybe.withDefault Cmd.none, [] )

        Save ->
            if givesUpAdmin ctx model then
                ConfirmDialog.open "user-save" model.ownRole |> (\( c, cmd ) -> ( { model | ownRole = c }, Cmd.map OwnRoleMsg cmd, [] ))

            else
                save ctx model

        OwnRoleMsg inner ->
            ConfirmDialog.update inner model.ownRole |> (\( c, cmd ) -> ( { model | ownRole = c }, Cmd.map OwnRoleMsg cmd, [] ))

        OwnRoleConfirmed ->
            let
                ( closed, cmd ) =
                    ConfirmDialog.close model.ownRole

                ( next, saveCmd, outs ) =
                    save ctx { model | ownRole = closed }
            in
            ( next, Cmd.batch [ Cmd.map OwnRoleMsg cmd, saveCmd ], outs )

        Replied ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> replied ctx l ticket result { model | keys = keys })

        ConflictMsg inner ->
            Conflict.update inner model.resolver |> (\( c, cmd ) -> ( { model | resolver = c }, Cmd.map ConflictMsg cmd, [] ))

        ConflictShown ->
            ( model, Cmd.none, [] )

        Merged ->
            case model.theirs of
                Just u ->
                    update ctx
                        Save
                        { model
                            | form = Merge.take model.resolver (compared ctx model) model.form
                            , version = u.version
                            , base = Just (fromUser u)
                            , theirs = Nothing
                        }

                Nothing ->
                    ( model, Cmd.none, [] )

        Cancel ->
            ( model, Cmd.none, [ Go Route.Users ] )


replied : Context -> Locale -> Submission.Ticket -> Result Remote.Problem UserRow -> Model -> ( Model, Cmd Msg, List Out )
replied ctx l ticket result model =
    case result of
        Ok saved ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Ok (Copy.saved l)) form model.form
            in
            ( { model | form = state, version = saved.version, theirs = Nothing }
            , Cmd.map FormMsg cmd
            , [ Notify Theme.Success (Copy.savedUser l saved.name)
              , if saved.id == ctx.user.id then
                    AccountChanged

                else
                    Go Route.Users
              ]
            )

        Err failure ->
            let
                ( state, cmd ) =
                    Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form

                theirs =
                    if KlarApi.code failure == "conflict" then
                        Remote.extension "current" Admin.userDecoder failure

                    else
                        Nothing
            in
            failed failure
                ( { model | form = state, theirs = theirs, resolver = Conflict.reset model.resolver }
                , Cmd.batch
                    [ Cmd.map FormMsg cmd
                    , if theirs == Nothing then
                        Cmd.none

                      else
                        Klar.focus "user-conflict" ConflictShown
                    ]
                , []
                )


{-| The fields of the conflict that is open.
-}
compared : Context -> Model -> List Merge.Part
compared ctx model =
    let
        l =
            Settings.locale ctx.settings

        teamText row =
            (List.filter (\t -> t.id == row.teamId) ctx.teams |> List.head |> Maybe.map .name |> Maybe.withDefault (String.fromInt row.teamId))
                ++ (if row.isLead then
                        " (" ++ Copy.roleName l "lead" ++ ")"

                    else
                        ""
                   )
    in
    case ( model.base, model.theirs, Result.toMaybe (Form.toValues l form model.form) ) of
        ( Just base, Just theirs, Just yours ) ->
            let
                part toText id en nb get set =
                    Merge.field { base = base, yours = yours, theirs = fromUser theirs } toText ( id, named en nb l ) get set

                optional =
                    Maybe.withDefault ""
            in
            [ part identity "name" "Name" "Navn" .name (Form.set fields.name)
            , part identity "email" "Email" "E-post" .email (Form.set fields.email)
            , part optional "title" "Job title" "Stilling" .title (optional >> Form.set fields.title)
            , part identity "timeZone" "Time zone" "Tidssone" .timeZone (Just >> Form.set fields.timeZone)
            , part (Copy.roleName l) "role" "Role" "Rolle" .role (Just >> Form.set fields.role)
            , part (List.map teamText >> List.sort >> String.join ", ") "teams" "Teams" "Team" .teams (Form.fillRows fields.teams fillTeam)
            ]

        _ ->
            []


failed : Remote.Problem -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
failed failure ( model, cmd, outs ) =
    if KlarApi.sessionEnded failure then
        ( model, cmd, outs ++ [ SessionEnded ] )

    else
        ( model, cmd, outs )


{-| An administrator who picks another role on the own account, in a form that would be sent.
-}
givesUpAdmin : Context -> Model -> Bool
givesUpAdmin ctx model =
    case ( model.editing == Just ctx.user.id && ctx.user.role == "admin", Form.toValues (Settings.locale ctx.settings) form model.form ) of
        ( True, Ok values ) ->
            values.role /= "admin"

        _ ->
            False


save : Context -> Model -> ( Model, Cmd Msg, List Out )
save ctx model =
    let
        attempt =
            Form.submit (Settings.locale ctx.settings) form model.form

        ( keys, cmd ) =
            attempt.request
                |> Maybe.map (\request -> send ctx model request.ticket request.values)
                |> Maybe.withDefault ( model.keys, Cmd.none )
    in
    ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )


send : Context -> Model -> Submission.Ticket -> Values -> ( KlarApi.Keys, Cmd Msg )
send ctx model ticket v =
    let
        body =
            Admin.userBody
                { name = v.name
                , email = v.email
                , role = v.role
                , title = Maybe.withDefault "" v.title
                , timeZone = v.timeZone
                , teams = v.teams
                , version = model.version
                }

        ( method, path ) =
            case model.editing of
                Just id ->
                    ( "PUT", "/users/" ++ String.fromInt id )

                Nothing ->
                    ( "POST", "/users" )
    in
    Api.send (Settings.locale ctx.settings) method path (Just body) Admin.userDecoder (Replied ticket) model.keys



-- THE VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        title =
            case ( model.editing, model.loaded ) of
                ( Just _, Remote.Loaded name ) ->
                    Copy.editTitle l name

                ( Just _, _ ) ->
                    Copy.edit l

                ( Nothing, _ ) ->
                    Copy.newTitle l
    in
    { header =
        PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href Route.Users, label = Copy.backToUsers l }
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "user-form-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.loaded
                (\_ -> [ conflict ctx model, formView ctx model ])
            )
    , overlays =
        [ ConfirmDialog.view OwnRoleMsg
            [ ConfirmDialog.message (Copy.ownRoleBody l)
            , ConfirmDialog.confirmLabel (Copy.ownRoleConfirm l)
            , ConfirmDialog.tone Theme.Danger
            , ConfirmDialog.onConfirm OwnRoleConfirmed
            , ConfirmDialog.settings ctx.settings
            ]
            model.ownRole
            (Copy.ownRoleTitle l)
        ]
    }


conflict : Context -> Model -> Html Msg
conflict ctx model =
    case model.theirs of
        Just _ ->
            let
                title =
                    Copy.conflictBody (Settings.locale ctx.settings)
            in
            Card.view [ Card.title title, Card.headingLevel 2 ]
                [ Conflict.view ConflictMsg
                    [ Conflict.onApply (\_ -> Merged), Conflict.settings ctx.settings ]
                    { label = title, ids = Ids.string, fields = Remote.Loaded (Merge.fields (compared ctx model)) }
                    model.resolver
                ]

        Nothing ->
            Html.text ""


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        roles =
            List.map (\r -> Select.option r (Copy.roleName l r)) [ "admin", "lead", "engineer", "comms", "viewer" ]

        zones =
            List.map (\z -> Select.option z z) Teams.timeZones

        teams =
            List.map (\t -> Select.option t.id t.name) ctx.teams
    in
    FormLayout.view [ FormLayout.id "user-form", FormLayout.onSubmit Save, FormLayout.saving saving ]
        [ Form.summary v
        , FormLayout.section (Copy.sectionPerson l)
            ""
            [ FormLayout.grid 2
                [ Form.textInput v fields.name []
                , Form.textInput v fields.email []
                , Form.textInput v fields.title []
                , Form.select v fields.timeZone (Remote.Loaded zones) []
                ]
            ]
        , FormLayout.section (Copy.sectionAccess l)
            (if model.editing == Nothing then
                ""

             else
                Copy.lastAdminHint l
            )
            [ FormLayout.grid 2 [ Form.select v fields.role (Remote.Loaded roles) [] ] ]
        , FormLayout.section (Copy.sectionTeams l)
            (Copy.sectionTeamsHint l)
            (List.indexedMap (teamView v teams) (Form.rowFields fields.teams model.form)
                ++ [ Form.addRow v fields.teams [] (Copy.addTeam l) ]
            )
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ if model.theirs == Nothing then
                Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)

              else
                -- the card above the form says it, with the choice
                Html.text ""
            , Layout.spacer
            , Button.view [ Button.onClick Cancel, Button.settings ctx.settings ] (Copy.cancel l)
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "user-save", Button.settings ctx.settings ] (Copy.save l)
            ]
        ]


teamView : Form.View Msg -> List (Select.Option Int) -> Int -> TeamFields -> Html Msg
teamView v teams index row =
    Card.view []
        [ FormLayout.grid 2
            [ Form.select v row.teamId (Remote.Loaded teams) []
            , Form.checkbox v row.isLead []
            ]
        , Form.removeRow v fields.teams index [ Button.secondary ]
        ]
