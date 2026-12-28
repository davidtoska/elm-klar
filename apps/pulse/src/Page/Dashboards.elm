module Page.Dashboards exposing (Model, Msg, init, update, view)

{-| Screen 27, the dashboards as cards: the person's starred ones first. A dashboard is made here with its name and team;
its panels come from the explorer.
-}

import Api
import Api.Dashboards as Dashboards exposing (Dashboard, Row)
import Context exposing (Context, Out(..))
import Copy.Dashboards as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.CardList as CardList
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Teams


type alias Fields =
    { title : Form.Field String, team : Form.Field (Maybe Int), description : Form.Field String }


type alias Values =
    { title : String, team : Int, description : Maybe String }


form : Form.Form () Fields Values
form =
    Spec.define "dashboard" Fields Values
        |> Spec.with (Spec.text "Title" |> Spec.label Copy.title |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int "Team" |> Spec.label Copy.team |> Spec.required |> Spec.serverKey "teamId")
        |> Spec.with (Spec.text "Description" |> Spec.label Copy.description |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "description")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { rows : Remote (List Row), dialog : Modal.State, form : Form.State (), keys : KlarApi.Keys }


type Msg
    = Got (Result Remote.Problem (List Row))
    | Reload
    | Star Row
    | GotStar Int (KlarApi.Reply Bool)
    | New
    | DialogMsg Modal.Msg
    | Close
    | FormMsg Form.Msg
    | Create
    | Created Submission.Ticket (KlarApi.Reply Dashboard)


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { rows = Remote.Loading, dialog = Modal.init "dashboard-dialog", form = Form.init form, keys = KlarApi.keys ctx.keySeed }
    , Dashboards.list (Settings.locale ctx.settings) Got
    , []
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Got result ->
            ( { model | rows = Api.settle model.rows result |> Tuple.first }
            , Cmd.none
            , case result of
                Err failure ->
                    Teams.ended failure

                Ok _ ->
                    []
            )

        Reload ->
            ( { model | rows = Remote.refresh model.rows }, Dashboards.list l Got, [] )

        Star row ->
            -- the card stays where it is until the page is opened again, so it does not move away under the pointer
            let
                ( keys, cmd ) =
                    Dashboards.star l row.id (not row.starred) (GotStar row.id) model.keys
            in
            ( { model | rows = Remote.map (setStar row.id (not row.starred)) model.rows, keys = keys }, cmd, [] )

        GotStar id reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> gotStar l id result { model | keys = keys })

        New ->
            let
                ( dialog, cmd ) =
                    Modal.open "new-dashboard" model.dialog
            in
            ( { model | dialog = dialog, keys = KlarApi.keys ctx.keySeed, form = Form.init form |> Form.set fields.team (Teams.first ctx) |> Form.markClean }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            Modal.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        Close ->
            Modal.close model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        FormMsg inner ->
            Form.update form inner model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, [] ))

        Create ->
            let
                attempt =
                    Form.submit l form model.form

                ( keys, cmd ) =
                    case attempt.request of
                        Just request ->
                            Dashboards.create l
                                { title = request.values.title, description = Maybe.withDefault "" request.values.description, teamId = request.values.team }
                                (Created request.ticket)
                                model.keys

                        Nothing ->
                            ( model.keys, Cmd.none )
            in
            ( { model | form = attempt.state, keys = keys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

        Created ticket reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> created l ticket result { model | keys = keys })


created : Locale -> Submission.Ticket -> Result Remote.Problem Dashboard -> Model -> ( Model, Cmd Msg, List Out )
created l ticket result model =
    case result of
        Ok dashboard ->
            Form.finish ticket (Ok (Copy.created l dashboard.row.title)) form model.form
                |> (\( state, cmd ) ->
                        ( { model | form = state }
                        , Cmd.map FormMsg cmd
                        , [ Notify Theme.Success (Copy.created l dashboard.row.title), Go (Route.Dashboard dashboard.row.id) ]
                        )
                   )

        Err failure ->
            Form.finish ticket (Err (KlarApi.submissionError failure)) form model.form
                |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, Teams.ended failure ))


gotStar : Locale -> Int -> Result Remote.Problem Bool -> Model -> ( Model, Cmd Msg, List Out )
gotStar l id result model =
    case result of
        Ok on ->
            ( { model | rows = Remote.map (setStar id on) model.rows }, Cmd.none, [] )

        Err failure ->
            ( model, Dashboards.list l Got, Teams.ended failure ++ [ Notify Theme.Danger (Api.explain l failure) ] )


setStar : Int -> Bool -> List Row -> List Row
setStar id on =
    List.map
        (\r ->
            if r.id == id then
                { r | starred = on }

            else
                r
        )


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Route.title l Route.Dashboards)
            , PageHeader.subtitle (Copy.lead l)
            , PageHeader.actions
                (if ctx.can "dashboard.edit" then
                    [ Button.view [ Button.primary, Button.id "new-dashboard", Button.onClick New, Button.settings ctx.settings ] (Copy.newDashboard l) ]

                 else
                    []
                )
            ]
    , body =
        if Remote.toMaybe model.rows == Just [] then
            EmptyState.view [ EmptyState.icon Icon.barChart, EmptyState.title (Copy.noDashboards l), EmptyState.description (Copy.noDashboardsBody l), EmptyState.settings ctx.settings ]

        else
            CardList.view
                [ CardList.id "dashboards"
                , CardList.href (\r -> Link.internal (Route.href (Route.Dashboard r.id)))
                , CardList.actions
                    (\r ->
                        [ Button.view
                            [ Button.small, Button.icon Icon.star, Button.pressed r.starred, Button.ariaLabel (Copy.star l r.title), Button.onClick (Star r), Button.settings ctx.settings ]
                            (if r.starred then
                                Copy.starred l

                             else
                                Copy.starShort l
                            )
                        ]
                    )
                , CardList.onRetry Reload
                , CardList.settings ctx.settings
                ]
                { label = Route.title l Route.Dashboards
                , items = model.rows
                , ids = Ids.int
                , id = .id
                , title = .title
                , fields =
                    [ CardList.field (Copy.description l) (.description >> Html.text)
                    , CardList.field (Copy.team l) (.teamName >> Html.text)
                    , CardList.field (Copy.panels l) (.panelCount >> String.fromInt >> Html.text)
                    , CardList.field (Copy.owner l) (.ownerName >> Html.text)
                    ]
                }
    , overlays = [ newDialog ctx model ]
    }


newDialog : Context -> Model -> Overlay Msg
newDialog ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    Modal.view DialogMsg
        [ Modal.onRequestClose Close, Modal.settings ctx.settings ]
        model.dialog
        (Copy.newDashboard l)
        [ FormLayout.view [ FormLayout.id "dashboard-form", FormLayout.onSubmit Create, FormLayout.saving saving ]
            [ Form.summary v
            , Form.textInput v fields.title []
            , Form.select v fields.team (Remote.Loaded (Teams.options ctx)) []
            , Form.textInput v fields.description []
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Create, FormLayout.settings ctx.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.onClick Close, Button.settings ctx.settings ] (Copy.cancel l)
                , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.id "dashboard-create", Button.settings ctx.settings ] (Copy.create l)
                ]
            ]
        ]
