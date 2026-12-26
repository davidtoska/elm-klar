module Page.Releases exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The releases of a project (screen 30): the planned ones first, then those that are out, with how
much of each is done, and the form of a new one.
-}

import Api exposing (Failure, ProjectDetail)
import Api.Releases as Api exposing (Release)
import Context exposing (Context)
import Copy
import Copy.Releases as T
import Discard
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme exposing (Tone)
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Page.Releases.Form as ReleaseForm
import Route exposing (ProjectsTarget(..))


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , releases : Remote (List Release)
    , table : Table.State Int
    , modal : Modal.State
    , discard : Discard.State
    , form : Form.State ()
    , keys : Api.KeyBook
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotReleases (Result Failure (List Release))
    | TableMsg Table.Msg
    | OpenForm
    | ModalMsg Modal.Msg
    | CloseForm
    | DiscardMsg Discard.Msg
    | DropForm
    | FormMsg Form.Msg
    | Save
    | Replied Submission.Ticket (Result Failure Release)
    | Reload


init : Context -> String -> ( Model, Cmd Msg )
init ctx key =
    load
        { key = key
        , detail = Remote.NotAsked
        , releases = Remote.NotAsked
        , table = Table.init "releases-table"
        , modal = Modal.init "release-form-modal"
        , discard = Discard.init "release-form-modal"
        , form = Form.init ReleaseForm.form
        , keys = Api.newKeyBook ctx.keySeed
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail, releases = Remote.refresh model.releases }
    , Cmd.batch
        [ Api.get ("projects/" ++ model.key) Api.projectDetailDecoder GotDetail
        , Api.get ("releases?project=" ++ model.key) Api.listDecoder GotReleases
        ]
    )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expired : Result Failure a -> Maybe Event
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = settle model.detail result }, Cmd.none, expired result )

        GotReleases result ->
            ( { model | releases = settle model.releases result }, Cmd.none, expired result )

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

        OpenForm ->
            let
                ( modal, cmd ) =
                    Modal.open "release-new" model.modal
            in
            ( { model | modal = modal, form = Form.init ReleaseForm.form }, Cmd.map ModalMsg cmd, Nothing )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        CloseForm ->
            Discard.request messages (Form.isDirty model.form) model |> withoutEvent

        DiscardMsg inner ->
            Discard.update messages inner model |> withoutEvent

        DropForm ->
            Discard.drop messages model |> withoutEvent

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update ReleaseForm.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, Nothing )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale ctx.settings) ReleaseForm.form model.form
            in
            case ( attempt.request, Remote.toMaybe model.detail ) of
                ( Just request, Just detail ) ->
                    let
                        body =
                            E.object (( "projectId", E.int detail.project.id ) :: ReleaseForm.body request.values)

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | form = attempt.state, keys = keys }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.send { method = "POST", path = "releases", body = Just body, key = Just key } Api.releaseDecoder (Replied request.ticket)
                        ]
                    , Nothing
                    )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Replied ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (Result.map (always (Copy.saved (Settings.locale ctx.settings))) result |> Result.mapError ReleaseForm.problem) ReleaseForm.form model.form
            in
            ( { model | form = form }
            , Cmd.map FormMsg cmd
            , case result of
                Ok release ->
                    Just (Event.GoTo (ProjectsRelease release.id))

                Err _ ->
                    expired result
            )


withoutEvent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Event )
withoutEvent ( model, cmd ) =
    ( model, cmd, Nothing )


messages : Discard.Messages Msg
messages =
    { toModal = ModalMsg, toDiscard = DiscardMsg }



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        detail =
            Remote.toMaybe model.detail

        canCreate =
            detail |> Maybe.map (\d -> Nav.manages ctx "release.manage" d && not d.project.archived) |> Maybe.withDefault False
    in
    Nav.view ctx.settings (Nav.rights ctx detail) model.key detail (ProjectsReleases model.key) <|
        Table.view TableMsg
            [ Table.columns (columns ctx.settings l)
            , Table.remote model.releases
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.ariaLabel (T.releases l ++ " " ++ model.key)
            , Table.settings ctx.settings
            , Table.onRetry Reload
            , Table.emptyState [ EmptyState.title (T.empty l), EmptyState.description (T.emptyHint l), EmptyState.settings ctx.settings ]
            , Table.toolbarActions
                (if canCreate then
                    [ Button.view [ Button.id "release-new", Button.primary, Button.onClick OpenForm, Button.settings ctx.settings ] (T.newRelease l) ]

                 else
                    []
                )
            ]
            model.table


columns : Settings -> Locale -> List (Table.Column Release Msg)
columns settings l =
    [ Table.link (Table.columnId "name") (T.release l) { text = .name, target = \r -> Link.internal (Route.href (Route.ProjectsRoute (ProjectsRelease r.id))) } [ Table.minWidth 180 ]
    , Table.status (Table.columnId "state") (T.stateLabel l) (\r -> ( toneOf r, T.state l r.state )) [ Table.width 140 ]
    , Table.custom (Table.columnId "progress") (T.progress l) (progressCell settings l) [ Table.width 200, Table.sortNumber (\r -> toFloat r.doneCount / toFloat (max 1 r.issueCount)), Table.exportAs (\r -> T.ofIssues l r.doneCount r.issueCount) ]
    , Table.maybeDate (Table.columnId "target") (T.targetDate l) (.targetDate >> Date.fromIso) [ Table.width 140 ]
    , Table.maybeDate (Table.columnId "released") (T.releasedOn l) (.releasedAt >> Maybe.map (Settings.toDate settings)) [ Table.width 140 ]
    ]


toneOf : Release -> Tone
toneOf r =
    case r.state of
        "released" ->
            Theme.Success

        "planned" ->
            Theme.Info

        _ ->
            Theme.Neutral


progressCell : Settings -> Locale -> Release -> Html msg
progressCell settings l r =
    Layout.stack [ Layout.gap 1 ]
        [ Text.caption (T.ofIssues l r.doneCount r.issueCount)
        , Progress.view [ Progress.outOf r.doneCount (max 1 r.issueCount), Progress.ariaLabel (T.progress l ++ " " ++ r.name), Progress.size Theme.Small, Progress.settings settings ]
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings, Modal.onRequestClose CloseForm ]
        model.modal
        (T.newRelease (Settings.locale ctx.settings))
        [ ReleaseForm.view ctx.settings { toMsg = FormMsg, save = Save } [] model.form ]
    , Discard.view ctx.settings { toDiscard = DiscardMsg, onDiscard = DropForm } model.discard
    ]
