module Page.GradebookSetup exposing (Model, Msg, init, isDirty, save, update, view)

{-| Screen 20, the categories and assessments of a section: two repeating groups in one form. The
weights of the categories show their sum live in a `Progress` and an error until it is 100; the
assessments are ordered with move buttons. The server's row errors (`assessments.3.maxPointsX10`)
land on their rows. Removing an assessment that has scores is answered 409 `hasScores`: the page then
asks for a confirmation and sends the same form again with it. A section whose grades are submitted
is read-only, with the reason.
-}

import Api
import Api.Gradebook as Data exposing (Gradebook)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.NoAccess as NoAccess
import Page.SetupSpec as Spec
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { id : Int
    , data : Remote Gradebook
    , form : Form.State ()
    , keys : KlarApi.Keys
    , needsConfirm : Bool
    , stale : Bool
    }


type Msg
    = Got (Result Remote.Problem Gradebook)
    | FormMsg Form.Msg
    | Save
    | SaveConfirmed
    | Saved Submission.Ticket Bool (KlarApi.Reply Gradebook)
    | Reload
    | Focused


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , data = Remote.Loading
      , form = Form.init Spec.form |> Form.markClean
      , keys = KlarApi.keys nonce
      , needsConfirm = False
      , stale = False
      }
    , load context id
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id ++ "/gradebook") Data.decoder Got


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The message of Ctrl+S.
-}
save : Msg
save =
    Save


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( data, effect ) =
                    Ui.settle model.data result
            in
            case result of
                Ok gb ->
                    ( { model | data = data, form = Form.init Spec.form |> Spec.fill gb |> Form.markClean, needsConfirm = False, stale = False }
                    , if model.stale then
                        -- "Load again" is gone with its press
                        Klar.focus "setup-save" Focused

                      else
                        Cmd.none
                    , effect
                    )

                Err _ ->
                    ( { model | data = data }, Cmd.none, effect )

        Reload ->
            ( { model | data = Remote.refresh model.data }, load context model.id, NoEffect )

        Focused ->
            ( model, Cmd.none, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update Spec.form inner model.form
            in
            ( { model | form = state, needsConfirm = False }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            send context False model

        SaveConfirmed ->
            send context True model

        Saved ticket confirmed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) Spec.form model.form

                settled =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok gb ->
                    ( { settled | data = Remote.Loaded gb, form = Form.init Spec.form |> Spec.fill gb |> Form.markClean, needsConfirm = False, stale = False }
                    , Cmd.map FormMsg cmd
                    , Notice (text (Settings.locale context.settings) "Oppsettet er lagret" "Setup saved") gb.name
                    )

                Err failure ->
                    let
                        hasScores =
                            KlarApi.code failure == "hasScores"
                    in
                    ( { settled | needsConfirm = hasScores && not confirmed, stale = Remote.kind failure == Remote.conflict && not hasScores }
                    , Cmd.map FormMsg cmd
                    , Ui.ended result
                    )


send : Context -> Bool -> Model -> ( Model, Cmd Msg, Effect )
send context confirm model =
    let
        busy =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        attempt =
            Form.submit (Settings.locale context.settings) Spec.form model.form

        ( keys, sending ) =
            Api.whenValid attempt.request
                (\r ->
                    { language = Context.language context.settings
                    , method = "PUT"
                    , path = "/api/sections/" ++ String.fromInt model.id ++ "/gradebook/setup"
                    , body = Just (Spec.encode confirm r.values)
                    , decoder = Data.decoder
                    , toMsg = Saved r.ticket confirm
                    }
                )
                model.keys
    in
    if busy then
        ( model, Cmd.none, NoEffect )

    else
        ( { model | form = attempt.state, keys = keys }
        , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
        , NoEffect
        )



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    NoAccess.recordOr context model.data viewSetup model


viewSetup : Context -> Model -> Html Msg
viewSetup context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale (Route.GradebookSetup model.id)
            , subtitle = model.data |> Remote.toMaybe |> Maybe.map (\g -> g.name ++ ", " ++ g.term) |> Maybe.withDefault ""
            , back = Just ( Route.href Route.Gradebooks, RouteTitle.title locale Route.Gradebooks )
            , actions = []
            , badges = []
            }
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.onRetry Reload, RemoteView.id "gradebook-setup-load", RemoteView.settings settings ]
                model.data
                (\gb -> [ viewLocked settings gb, viewForm context model gb ])
            )
        ]


viewLocked : Settings.Settings -> Gradebook -> Html Msg
viewLocked settings gb =
    let
        locale =
            Settings.locale settings
    in
    if gb.editable then
        Html.text ""

    else
        Alert.view [ Alert.tone Theme.Warning, Alert.title (text locale "Oppsettet er låst" "The setup is locked"), Alert.settings settings ]
            (if gb.lockedReason == "termClosed" then
                text locale "Terminen er lukket." "The term is closed."

             else
                text locale "Karakterene er levert, så kategorier og vurderinger kan ikke endres." "The grades are submitted, so categories and assessments cannot change."
            )


viewForm : Context -> Model -> Gradebook -> Html Msg
viewForm context model gb =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        catRows =
            Spec.categoryRowFields model.form

        sum =
            catRows |> List.map (\r -> Form.get r.weight model.form |> Maybe.withDefault 0 |> round) |> List.sum

        categoryOptions =
            catRows
                |> List.indexedMap
                    (\i r ->
                        let
                            name =
                                String.trim (Form.get r.name model.form)
                        in
                        Select.option i
                            (if String.isEmpty name then
                                text locale "Kategori " "Category " ++ String.fromInt (i + 1)

                             else
                                name
                            )
                    )
                |> Remote.Loaded

        locked =
            not gb.editable
    in
    FormLayout.view
        [ FormLayout.id "setup-form", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings settings ]
        [ FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.section (text locale "Kategorier" "Categories")
            (text locale "Vektene må bli til sammen 100 prosent." "The weights must add up to 100 percent.")
            (Progress.view
                [ Progress.value (toFloat (min 100 sum))
                , Progress.label (text locale "Sum av vekter" "Sum of weights")
                , Progress.valueText (String.fromInt sum ++ " %")
                , Progress.showValue
                , Progress.tone
                    (if sum == 100 then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Progress.settings settings
                ]
                :: (if sum /= 100 && not (List.isEmpty catRows) then
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "weight-sum-alert", Alert.settings settings ]
                            (text locale ("Vektene er " ++ String.fromInt sum ++ " prosent; de må være 100.") ("The weights add up to " ++ String.fromInt sum ++ " percent; they must be 100."))
                        ]

                    else
                        []
                   )
                ++ List.indexedMap (categoryRow settings locale locked bound) catRows
                ++ [ Form.addRow bound f.categories [ Button.secondary, Button.disabled locked ] (text locale "Legg til kategori" "Add category") ]
            )
        , FormLayout.section (text locale "Vurderinger" "Assessments")
            (text locale "Rekkefølgen her er rekkefølgen i karakterboka." "The order here is the order in the gradebook.")
            (List.indexedMap (assessmentRow settings locale locked bound categoryOptions) (Spec.assessmentRowFields model.form)
                ++ [ Form.addRow bound f.assessments [ Button.secondary, Button.disabled (locked || List.isEmpty catRows) ] (text locale "Legg til vurdering" "Add assessment") ]
            )
        , if model.needsConfirm then
            Alert.view [ Alert.tone Theme.Danger, Alert.title (text locale "Poeng slettes" "Scores will be deleted"), Alert.id "has-scores-alert", Alert.settings settings ]
                (text locale "Vurderinger du fjernet har poeng. Lagre på nytt for å slette dem sammen med vurderingene." "Assessments you removed have scores. Save again to delete them with the assessments.")

          else
            Html.text ""
        , if model.stale then
            Ui.loadAgain settings { name = "setup", onLoad = Reload }

          else
            Html.text ""
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Gradebooks)), Button.settings settings ] (Copy.cancel locale)
            , if model.needsConfirm then
                Button.view [ Button.danger, Button.id "setup-save-confirmed", Button.loading saving, Button.onClick SaveConfirmed, Button.settings settings ]
                    (text locale "Slett poengene og lagre" "Delete the scores and save")

              else
                Html.text ""
            , Button.view [ Button.primary, Button.submit, Button.loading saving, Button.disabled locked, Button.id "setup-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]


categoryRow : Settings.Settings -> Locale -> Bool -> Form.View Msg -> Int -> Spec.CategoryFields -> Html Msg
categoryRow settings locale locked bound i row =
    Card.view [ Card.title (text locale "Kategori " "Category " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 3
                [ Form.textInput bound row.name [ TextInput.disabled locked, TextInput.settings settings ]
                , Form.numberInput bound row.weight [ NumberInput.disabled locked, NumberInput.settings settings ]
                , Form.numberInput bound row.dropLowest [ NumberInput.disabled locked, NumberInput.settings settings ]
                ]
            , Form.removeRow bound Spec.fields.categories i [ Button.danger, Button.small, Button.disabled locked ]
            ]
        ]


assessmentRow : Settings.Settings -> Locale -> Bool -> Form.View Msg -> Remote (List (Select.Option Int)) -> Int -> Spec.AssessmentFields -> Html Msg
assessmentRow settings locale locked bound categories i row =
    Card.view [ Card.title (text locale "Vurdering " "Assessment " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.textInput bound row.title [ TextInput.disabled locked, TextInput.settings settings ]
                , Form.select bound row.category categories [ Select.disabled locked, Select.settings settings ]
                , Form.numberInput bound row.maxPoints [ NumberInput.disabled locked, NumberInput.settings settings ]
                , Form.datePicker bound row.dueOn [ DatePicker.disabled locked, DatePicker.settings settings ]
                ]
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ Form.switch bound row.counts [ Switch.disabled locked, Switch.settings settings ]
                , Form.switch bound row.published [ Switch.disabled locked, Switch.settings settings ]
                , Form.moveRowUp bound Spec.fields.assessments i [ Button.secondary, Button.small, Button.disabled locked ]
                , Form.moveRowDown bound Spec.fields.assessments i [ Button.secondary, Button.small, Button.disabled locked ]
                , Form.removeRow bound Spec.fields.assessments i [ Button.danger, Button.small, Button.disabled locked ]
                ]
            ]
        ]
