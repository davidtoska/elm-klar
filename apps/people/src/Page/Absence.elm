module Page.Absence exposing (Fields, Model, Msg, Values, form, init, isDirty, update, view)

{-| Report absence (S28): sick leave or care, for oneself (`/leave/absence`) or, by a
manager, for a direct report (`/people/:id/absence`). A sick leave may be sent without a
last day; it then grows day by day until somebody presses "Back at work" on it. The card
under the form is the server's preview of what is sent.
-}

import Api
import Api.Leave as Leave exposing (Preview)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.LeavePreview as Facts
import Page.NoAccess as NoAccess
import Route
import Ui


type alias Fields =
    { kind : Form.Field (Maybe String)
    , from : Form.Field (Maybe Date)
    , unknownEnd : Form.Field Bool
    , to : Form.Field (Maybe Date)
    , grade : Form.Field (Maybe Float)
    , reason : Form.Field String
    }


type alias Values =
    { kind : String
    , from : Date
    , unknownEnd : Bool
    , to : Maybe Date
    , grade : Maybe Float
    , reason : Maybe String
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    let
        sick f state =
            Form.get f.kind state == Just "sick"

        endKnown f state =
            not (sick f state && Form.get f.unknownEnd state)
    in
    Spec.define "absence" Fields Values
        |> Spec.with (Spec.choice Ids.string "Reason for absence" |> Spec.label (words "Årsak til fraværet" "Reason for absence") |> Spec.initial (Just "sick") |> Spec.required |> Spec.serverKey "type")
        |> Spec.with (Spec.date "First day of absence" |> Spec.label (words "Første fraværsdag" "First day of absence") |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.toggle "I do not know the last day yet" |> Spec.label (words "Siste dag er ikke kjent ennå" "The last day is not known yet") |> Spec.initial True)
        |> Spec.with (Spec.date "Last day of absence" |> Spec.label (words "Siste fraværsdag" "Last day of absence") |> Spec.serverKey "endDate")
        |> Spec.with (Spec.number "Sick leave grade" |> Spec.label (words "Sykmeldingsgrad" "Sick leave grade") |> Spec.initial (Just 100) |> Spec.range 20 100 |> Spec.whole |> Spec.serverKey "gradePercent")
        |> Spec.with (Spec.text "Note" |> Spec.label (\l -> C.noteWord l) |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "reason")
        |> Spec.shownWhen sick .unknownEnd
        |> Spec.shownWhen sick .grade
        |> Spec.requiredWhen sick .grade
        |> Spec.shownWhen endKnown .to
        |> Spec.requiredWhen endKnown .to
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { employee : Maybe Int
    , name : Remote Person
    , form : Form.State ()
    , preview : Remote Preview
    , asked : Maybe String
    , ticket : Int
    , keys : KlarApi.Keys
    }


{-| The person the absence is for, and whether the viewer may register it.
-}
type alias Person =
    { name : String, may : Bool }


type Msg
    = FormMsg Form.Msg
    | GotName (Result Remote.Problem Person)
    | GotPreview Int (Result Remote.Problem Preview)
    | Reload
    | Save
    | Replied Submission.Ticket (KlarApi.Reply Int)


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx employee =
    ( { employee = employee
      , name = employee |> Maybe.map (\_ -> Remote.Loading) |> Maybe.withDefault (Remote.Loaded { name = ctx.user.name, may = True })
      , form = Form.init form
      , preview = Remote.NotAsked
      , asked = Nothing
      , ticket = 0
      , keys = Context.keys ctx "absence"
      }
    , loadName ctx employee
    )


loadName : Context -> Maybe Int -> Cmd Msg
loadName ctx employee =
    case employee of
        Just id ->
            Api.get (Ui.lang ctx)
                ("/api/employees/" ++ String.fromInt id)
                (D.map3 (\first last may -> { name = first ++ " " ++ last, may = may })
                    (D.field "firstName" D.string)
                    (D.field "lastName" D.string)
                    (D.at [ "can", "reportAbsence" ] D.bool)
                )
                GotName

        Nothing ->
            Cmd.none


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| What the form holds now, as the server reads it; the preview and the write share it.
-}
sent : Model -> Maybe { kind : String, from : String, to : String, grade : Int }
sent model =
    let
        sick =
            Form.get fields.kind model.form == Just "sick"

        open =
            sick && Form.get fields.unknownEnd model.form

        to =
            Form.get fields.to model.form |> Maybe.map Date.toIso
    in
    case ( Form.get fields.kind model.form, Form.get fields.from model.form, open || to /= Nothing ) of
        ( Just kind, Just from, True ) ->
            Just
                { kind = kind
                , from = Date.toIso from
                , to =
                    if open then
                        ""

                    else
                        Maybe.withDefault "" to
                , grade =
                    if sick then
                        Form.get fields.grade model.form |> Maybe.map round |> Maybe.withDefault 100

                    else
                        100
                }

        _ ->
            Nothing


ask : Context -> Model -> ( Model, Cmd Msg )
ask ctx model =
    let
        wanted =
            sent model |> Maybe.map (Leave.absencePreviewPath model.employee)

        ticket =
            model.ticket + 1
    in
    if wanted == model.asked then
        ( model, Cmd.none )

    else
        case wanted of
            Nothing ->
                ( { model | asked = Nothing, preview = Remote.NotAsked, ticket = ticket }, Cmd.none )

            Just path ->
                ( { model | asked = wanted, ticket = ticket, preview = Remote.refresh model.preview }
                , Api.get (Ui.lang ctx) path Leave.previewDecoder (GotPreview ticket)
                )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                ( next, askCmd ) =
                    ask ctx { model | form = state }
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, askCmd ], False )

        GotName result ->
            ( { model | name = Remote.settle model.name result }, Cmd.none, Ui.expired result )

        GotPreview ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none, False )

            else
                ( { model | preview = Remote.settle model.preview result }, Cmd.none, Ui.expired result )

        Reload ->
            ( { model | name = Remote.Loading }, loadName ctx model.employee, False )

        Save ->
            save ctx model

        Replied ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> C.savedWord (Ui.lang ctx)) |> Result.mapError KlarApi.submissionError) form model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok id ->
                    ( { next | form = Form.markClean state }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Nav.pushUrl ctx.key (Route.href (Route.LeaveRequest id)) ]
                    , False
                    )

                Err _ ->
                    ( next, Cmd.map FormMsg cmd, Ui.expired result )


save : Context -> Model -> ( Model, Cmd Msg, Bool )
save ctx model =
    if Submission.status (Form.submission model.form) == FormLayout.Submitting then
        ( model, Cmd.none, False )

    else
        let
            attempt =
                Form.submit (Ui.lang ctx) form model.form
        in
        case ( attempt.request, sent model ) of
            ( Just request, Just v ) ->
                let
                    payload =
                        E.object
                            ([ ( "type", E.string v.kind )
                             , ( "startDate", E.string v.from )
                             , ( "endDate", E.string v.to )
                             , ( "gradePercent", E.int v.grade )
                             , ( "reason", E.string (request.values.reason |> Maybe.withDefault "" |> String.trim) )
                             ]
                                ++ (model.employee |> Maybe.map (\id -> [ ( "employeeId", E.int id ) ]) |> Maybe.withDefault [])
                            )

                    ( keys, cmd ) =
                        Api.write (Ui.lang ctx)
                            { method = "POST", url = "/api/leave/requests", body = Just payload }
                            (D.field "id" D.int)
                            (Replied request.ticket)
                            model.keys
                in
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ]
                , False
                )

            _ ->
                ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        ( backTo, backLabel ) =
            case model.employee of
                Just id ->
                    ( Route.href (Route.EmployeeLeave id), t "Tilbake" "Back" )

                Nothing ->
                    ( Route.href Route.Leave, t "Mitt fravær" "My time off" )
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (t "Meld fravær" "Report absence")
            , PageHeader.subtitle
                (case ( model.employee, Remote.toMaybe model.name ) of
                    ( Just _, Just person ) ->
                        t "For " "For " ++ person.name

                    ( Just _, Nothing ) ->
                        ""

                    _ ->
                        t "Sykdom og omsorg registreres med en gang." "Sickness and care are registered at once."
                )
            , PageHeader.backLink { href = backTo, label = backLabel }
            ]
            :: RemoteView.view [ RemoteView.id "absence-form", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.name
                (\person ->
                    if person.may then
                        [ formView ctx model backTo ]

                    else
                        [ NoAccess.view ctx.settings "leave.override" ]
                )
        )


formView : Context -> Model -> String -> Html Msg
formView ctx model backTo =
    let
        t =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "absence", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (t "Fraværet" "The absence")
            ""
            [ Form.radio v
                fields.kind
                [ Select.option "sick" (C.kindName (Ui.lang ctx) "sick"), Select.option "care" (C.kindName (Ui.lang ctx) "care") ]
                []
            , FormLayout.grid 2
                [ Form.datePicker v fields.from [ DatePicker.settings ctx.settings ]
                , Form.datePicker v fields.to [ DatePicker.settings ctx.settings ]
                ]
            , Form.switch v fields.unknownEnd [ Switch.settings ctx.settings ]
            , Form.numberInput v
                fields.grade
                [ NumberInput.suffixText "%"
                , NumberInput.min 20
                , NumberInput.max 100
                , NumberInput.step 10
                , NumberInput.hint (t "100 % er helt borte fra jobb." "100 % is fully away from work.")
                , NumberInput.settings ctx.settings
                ]
            , Form.textArea v fields.reason [ TextArea.rows 3, TextArea.settings ctx.settings ]
            ]
        , previewCard ctx model
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal backTo), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "send-absence", Button.loading saving, Button.settings ctx.settings ] (t "Registrer" "Register")
            ]
        ]


previewCard : Context -> Model -> Html Msg
previewCard ctx model =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.title (t "Dette registreres" "What is registered"), Card.id "absence-preview" ]
        [ case ( Remote.toMaybe model.preview, model.preview ) of
            ( Just p, _ ) ->
                Layout.stack [ Layout.gap 3 ]
                    [ Facts.facts ctx p
                    , if p.open then
                        Text.muted (t "Fraværet løper til du eller lederen trykker «Tilbake på jobb»." "The absence runs until you or the manager press \"Back at work\".")

                      else
                        Html.text ""
                    ]

            ( Nothing, Remote.Failed problem ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ]
                    (Remote.detail (Ui.lang ctx) problem |> Maybe.withDefault (t "Forhåndsvisningen kunne ikke hentes." "The preview could not be fetched."))

            ( Nothing, Remote.NotAsked ) ->
                Text.muted (t "Velg første dag for å se hva som registreres." "Choose the first day to see what is registered.")

            _ ->
                Text.muted (t "Regner ut ..." "Working it out ...")
        ]
