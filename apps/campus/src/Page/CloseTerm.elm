module Page.CloseTerm exposing (Model, Msg, init, isDirty, update, view)

{-| Screen 23, closing a term: a three-step `Form` wizard. Step 1 shows the server's status per year level
and the blockers (sections that are not approved) as links; Next is refused until every section is
approved with a mark for every student, and a warning when the term still has lessons. Step 2 asks for the issue date, the signatory and whether to publish at once. Step 3 says what
will happen in numbers. The last Next sends the close; a 422 lands on its field through `Form.rejected`.
-}

import Api
import Api.Approvals as Data exposing (CloseStatus)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.CloseSpec as Spec exposing (Step(..))
import Page.Gradebooks as Gradebooks
import Page.ListKit as ListKit
import Plural
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , data : Remote CloseStatus
    , form : Form.State Step
    , status : FormLayout.Status
    , keys : Api.Keys
    , done : Maybe Data.Done
    , failure : Maybe String
    }


type Msg
    = Got (Result Api.Failure CloseStatus)
    | FormMsg Form.Msg
    | Next
    | Back
    | Reload
    | Closed (Result Api.Failure Data.Done)


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , data = Remote.Loading
      , form = Form.init Spec.form |> Form.markClean
      , status = FormLayout.Idle
      , keys = Api.initKeys nonce
      , done = Nothing
      , failure = Nothing
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/terms/" ++ String.fromInt id ++ "/close-status") Data.closeStatusDecoder Got


isDirty : Model -> Bool
isDirty model =
    model.done == Nothing && Form.isDirty model.form


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


ready : Model -> Bool
ready model =
    model.data |> Remote.toMaybe |> Maybe.map .ready |> Maybe.withDefault False


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        fields =
            Spec.fields
    in
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            ( { model | data = data }, Cmd.none, effect )

        Reload ->
            ( { model | data = Remote.refresh model.data }, load context model.id, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Back ->
            let
                ( state, cmd ) =
                    Form.back Spec.form model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Next ->
            if model.status == FormLayout.Submitting then
                ( model, Cmd.none, NoEffect )

            else if Form.currentStep Spec.form model.form == Just Check && not (ready model) then
                ( model, Cmd.none, NoEffect )

            else
                let
                    next =
                        Form.advance Spec.form model.form
                in
                case next.submit of
                    Nothing ->
                        ( { model | form = next.state }, Cmd.map FormMsg next.cmd, NoEffect )

                    Just values ->
                        let
                            ( key, keys ) =
                                Api.takeKey model.keys
                        in
                        ( { model | form = next.state, status = FormLayout.Submitting, keys = keys, failure = Nothing }
                        , Cmd.batch
                            [ Cmd.map FormMsg next.cmd
                            , Api.request
                                { language = Context.language context.settings
                                , method = "POST"
                                , path = "/api/terms/" ++ String.fromInt model.id ++ "/close"
                                , key = key
                                , body = Just (Spec.encode 0 values)
                                , decoder = Data.doneDecoder
                                , toMsg = Closed
                                }
                            ]
                        , NoEffect
                        )

        Closed (Ok done) ->
            ( { model
                | status = FormLayout.Succeeded (text locale "Terminen er avsluttet." "The term is closed.")
                , keys = Api.settleKey (Ok done) model.keys
                , form = Form.markClean model.form
                , done = Just done
              }
            , Cmd.none
            , Notice (text locale "Terminen er avsluttet" "Term closed") (Plural.count locale done.cards { nb = ( "vitnemål", "vitnemål" ), en = ( "report card", "report cards" ) })
            )

        Closed (Err failure) ->
            let
                settled =
                    { model | keys = Api.settleKey (Err failure) model.keys, status = FormLayout.Idle }

                problems =
                    [ Dict.get "issuedOn" failure.fields |> Maybe.map (Form.problem fields.issuedOn)
                    , Dict.get "signatory" failure.fields |> Maybe.map (Form.problem fields.signatory)
                    ]
                        |> List.filterMap identity
            in
            if failure.status == 401 then
                ( settled, Cmd.none, Unauthorized )

            else if failure.status == 422 && not (List.isEmpty problems) then
                let
                    ( state, cmd ) =
                        Form.rejected problems Spec.form model.form
                in
                ( { settled | form = state }, Cmd.map FormMsg cmd, NoEffect )

            else if failure.code == "sectionsNotApproved" then
                let
                    ( state, cmd ) =
                        Form.goTo Spec.form Check model.form
                in
                ( { settled | form = state, failure = Just failure.message }, Cmd.batch [ Cmd.map FormMsg cmd, load context model.id ], NoEffect )

            else
                ( { settled
                    | failure =
                        Just
                            (if String.isEmpty failure.message then
                                text locale "Kunne ikke avslutte terminen." "Could not close the term."

                             else
                                Api.reason locale failure
                            )
                  }
                , Cmd.none
                , NoEffect
                )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale (Route.CloseTerm model.id)
            , subtitle = model.data |> Remote.toMaybe |> Maybe.map .name |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Approvals, RouteTitle.title locale Route.Approvals )
            , actions = []
            , badges = []
            }
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "close-term-load", RemoteView.settings settings ]
                model.data
                (\status -> [ viewWizard context model status ])
            )
        ]


viewWizard : Context -> Model -> CloseStatus -> Html Msg
viewWizard context model status =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        current =
            Form.currentStep Spec.form model.form

        blocked =
            current == Just Check && not status.ready
    in
    case model.done of
        Just done ->
            Alert.view [ Alert.id "close-done", Alert.tone Theme.Success, Alert.settings settings ]
                (tx "Terminen er avsluttet. " "The term is closed. "
                    ++ String.fromInt done.enrolmentsCompleted
                    ++ tx " påmeldinger er fullført og " " enrolments are completed and "
                    ++ String.fromInt done.cards
                    ++ tx " vitnemål er laget." " report cards are made."
                )

        Nothing ->
            Layout.stack [ Layout.gap 4 ]
                [ Form.stepper bound [ Stepper.ariaLabel (tx "Avslutt termin" "Close term") ]
                , FormLayout.view [ FormLayout.id "close-term-form", FormLayout.onSubmit Next, FormLayout.ariaLabel (tx "Avslutt termin" "Close term"), FormLayout.settings settings ]
                    [ Form.summary bound
                    , case model.failure of
                        Just message ->
                            Alert.view [ Alert.id "close-error", Alert.tone Theme.Danger, Alert.settings settings ] message

                        Nothing ->
                            Html.text ""
                    , Form.stepBody bound
                        [ case current of
                            Just Check ->
                                viewCheck context status

                            Just Cards ->
                                Layout.stack [ Layout.gap 3 ]
                                    [ Form.datePicker bound f.issuedOn [ DatePicker.settings settings ]
                                    , Form.textInput bound f.signatory [ TextInput.settings settings ]
                                    , Form.switch bound f.publish [ Switch.settings settings ]
                                    ]

                            _ ->
                                viewConfirm context model status
                        ]
                    , FormLayout.actions
                        [ FormLayout.status [ FormLayout.id "close-term-form", FormLayout.settings settings ] model.status
                        , Layout.spacer
                        , if current == Just Check then
                            Html.text ""

                          else
                            Button.view [ Button.id "close-back", Button.secondary, Button.onClick Back, Button.settings settings ] (tx "Tilbake" "Back")
                        , Button.view
                            [ Button.id "close-next"
                            , Button.primary
                            , Button.submit
                            , Button.disabled blocked
                            , Button.loading (model.status == FormLayout.Submitting)
                            , Button.settings settings
                            ]
                            (if current == Just Confirm then
                                tx "Avslutt terminen" "Close the term"

                             else
                                tx "Neste" "Next"
                            )
                        ]
                    ]
                ]


{-| Before the last day there are lessons left: what closing now does to them.
-}
lessonsLeft : Context -> CloseStatus -> Html Msg
lessonsLeft context status =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        early =
            Settings.today settings |> Maybe.map (\today -> Date.toIso today <= status.endsOn) |> Maybe.withDefault False
    in
    if early && status.lessonsLeft > 0 && status.status == "grading" then
        Alert.view [ Alert.id "close-early", Alert.tone Theme.Warning, Alert.settings settings ]
            (text locale "Terminen varer til " "The term runs to "
                ++ Ui.date settings status.endsOn
                ++ text locale ", og " " and "
                ++ Plural.count locale status.lessonsLeft { nb = ( "time har ikke ført fravær ennå.", "timer har ikke ført fravær ennå." ), en = ( "lesson has no register yet.", "lessons have no register yet." ) }
                ++ text locale
                    " De kan fortsatt føres etterpå, men det som føres da, kommer ikke med på vitnemålene."
                    " They can still be taken afterwards, but what is recorded then is not on the report cards."
            )

    else
        Html.text ""


viewCheck : Context -> CloseStatus -> Html Msg
viewCheck context status =
    let
        settings =
            context.settings

        tx nb en =
            text (Settings.locale settings) nb en

        marksMissing b =
            if b.gradeStatus == "approved" then
                ", " ++ Plural.count (Settings.locale settings) b.missing { nb = ( "elev uten standpunkt", "elever uten standpunkt" ), en = ( "student without a final mark", "students without a final mark" ) }

            else
                ""
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.subheading (tx "Status per trinn" "Status per year level")
        , Html.ul [ Html.Attributes.id "close-years" ]
            (List.map
                (\y ->
                    Html.li []
                        [ Text.text
                            (tx "Trinn " "Year "
                                ++ String.fromInt y.yearLevel
                                ++ tx ": åpne " ": open "
                                ++ String.fromInt y.open
                                ++ tx ", leverte " ", submitted "
                                ++ String.fromInt y.submitted
                                ++ tx ", returnerte " ", returned "
                                ++ String.fromInt y.returned
                                ++ tx ", godkjente " ", approved "
                                ++ String.fromInt y.approved
                            )
                        ]
                )
                status.years
            )
        , lessonsLeft context status
        , if status.ready then
            Alert.view [ Alert.id "close-ready", Alert.tone Theme.Success, Alert.settings settings ]
                (tx "Alle undervisningsgrupper er godkjent." "Every section is approved.")

          else
            Alert.viewWith [ Alert.id "close-blockers", Alert.tone Theme.Warning, Alert.settings settings ]
                [ Text.paragraph
                    (if status.status /= "grading" then
                        tx "Terminen er ikke i karaktersetting." "The term is not in grading."

                     else
                        tx "Disse undervisningsgruppene er ikke godkjent med standpunkt for alle ennå:" "These sections are not approved with a mark for every student yet:"
                    )
                , Html.ul []
                    (List.map
                        (\b -> Html.li [] [ ListKit.link settings (Route.Gradebook b.sectionId) b.name, Text.text (" (" ++ Gradebooks.statusName (Settings.locale settings) b.gradeStatus ++ marksMissing b ++ ")") ])
                        status.blockers
                    )
                ]
        ]


viewConfirm : Context -> Model -> CloseStatus -> Html Msg
viewConfirm context model status =
    let
        settings =
            context.settings

        tx nb en =
            text (Settings.locale settings) nb en

        issued =
            Form.get Spec.fields.issuedOn model.form |> Maybe.map Date.toIso |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.subheading (tx "Dette skjer" "What will happen")
        , lessonsLeft context status
        , Html.ul [ Html.Attributes.id "close-confirm" ]
            [ Html.li [] [ Text.text (Plural.count (Settings.locale settings) status.enrolments { nb = ( "påmelding settes til fullført.", "påmeldinger settes til fullført." ), en = ( "enrolment is completed.", "enrolments are completed." ) }) ]
            , Html.li []
                [ Text.text
                    (String.fromInt status.students
                        ++ tx " vitnemål lages som "
                            " report cards are made as "
                        ++ (if Form.get Spec.fields.publish model.form then
                                tx "publiserte, utstedt " "published, issued "

                            else
                                tx "utkast, utstedt " "drafts, issued "
                           )
                        ++ issued
                        ++ tx ", signert av " ", signed by "
                        ++ Form.get Spec.fields.signatory model.form
                    )
                ]
            , Html.li [] [ Text.text (tx "Terminen kan ikke endres etterpå." "The term cannot change afterwards.") ]
            ]
        ]
