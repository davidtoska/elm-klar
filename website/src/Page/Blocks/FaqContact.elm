module Page.Blocks.FaqContact exposing (Model, Msg, init, update, view)

{-| A help section: common questions that open in place, and a contact form
with validation, a list of problems after a failed submit and the state of the send.
-}

import Html exposing (Html)
import Klar
import Klar.Accordion as Accordion
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Process
import Task


questions : List ( String, String )
questions =
    [ ( "How do I add people to my workspace?", "Open Settings, then Members, and choose Invite. Each person gets an email with a link that works for seven days." )
    , ( "Can I change my plan later?", "Yes. Upgrades take effect at once and are charged by the day. A downgrade takes effect at the end of the billing period." )
    , ( "Where is my data stored?", "In data centers in the EU. Backups are encrypted and kept for 35 days." )
    , ( "How do I export my invoices?", "Open Invoices, filter the period you need and choose Export. You get a CSV file that spreadsheet programs open." )
    ]


type alias Model =
    { faq : Accordion.State Int
    , name : String
    , email : String
    , message : String
    , showErrors : Bool
    , status : FormLayout.Status
    }


init : Model
init =
    { faq = Accordion.init "help-faq"
    , name = ""
    , email = ""
    , message = ""
    , showErrors = False
    , status = FormLayout.Idle
    }


type Msg
    = FaqMsg (Accordion.Msg Int)
    | NameChanged String
    | EmailChanged String
    | MessageChanged String
    | Submit
    | Sent
    | FocusField String
    | NoOp


problems : Locale -> Model -> List Validate.Problem
problems locale model =
    Validate.collect locale
        [ ( "contact-name", [ Validate.required ], model.name )
        , ( "contact-email", [ Validate.required, Validate.email ], model.email )
        , ( "contact-message", [ Validate.required, Validate.minLength 20 ], model.message )
        ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FaqMsg inner ->
            let
                ( faq, cmd ) =
                    Accordion.update inner model.faq
            in
            ( { model | faq = faq }, Cmd.map FaqMsg cmd )

        NameChanged value ->
            ( { model | name = value }, Cmd.none )

        EmailChanged value ->
            ( { model | email = value }, Cmd.none )

        MessageChanged value ->
            ( { model | message = value }, Cmd.none )

        Submit ->
            if model.status == FormLayout.Submitting then
                ( model, Cmd.none )

            else if List.isEmpty (problems Locale.default model) then
                ( { model | showErrors = False, status = FormLayout.Submitting }, send model )

            else
                ( { model | showErrors = True }, FormLayout.focusSummary "contact-form" NoOp )

        Sent ->
            ( { model | message = "", status = FormLayout.Succeeded "Thanks. We answer within one working day." }, Cmd.none )

        FocusField id ->
            ( model, Klar.focus id NoOp )

        NoOp ->
            ( model, Cmd.none )


{-| Stands in for your request to the server.
-}
send : Model -> Cmd Msg
send _ =
    Process.sleep 900 |> Task.perform (\_ -> Sent)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.grid [ Layout.minColumn 320, Layout.gap 6 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Text.headingAt 3 "Frequently asked questions"
            , Accordion.view FaqMsg
                [ Accordion.headingLevel 4, Accordion.settings settings ]
                model.faq
                (List.indexedMap (\index ( question, answer ) -> Accordion.section Ids.int index question [ Text.paragraph answer ]) questions)
            ]
        , Card.view [ Card.title "Still need help?", Card.subtitle "Write to us and we reply by email.", Card.headingLevel 3 ]
            [ viewForm settings model ]
        ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        errors =
            if model.showErrors then
                problems (Settings.locale settings) model

            else
                []

        form =
            [ FormLayout.id "contact-form"
            , FormLayout.onSubmit Submit
            , FormLayout.labels [ ( "contact-name", "Name" ), ( "contact-email", "Email" ), ( "contact-message", "Message" ) ]
            , FormLayout.onFocusField FocusField
            , FormLayout.stacked
            , FormLayout.settings settings
            ]
    in
    FormLayout.view form
        [ FormLayout.errorSummary form errors
        , TextInput.view
            [ TextInput.id "contact-name"
            , TextInput.label "Name"
            , TextInput.required
            , TextInput.autocomplete "name"
            , TextInput.value model.name
            , TextInput.onInput NameChanged
            , TextInput.errorMaybe (Validate.errorFor "contact-name" errors)
            , TextInput.settings settings
            ]
        , TextInput.view
            [ TextInput.id "contact-email"
            , TextInput.label "Email"
            , TextInput.required
            , TextInput.email
            , TextInput.autocomplete "email"
            , TextInput.value model.email
            , TextInput.onInput EmailChanged
            , TextInput.errorMaybe (Validate.errorFor "contact-email" errors)
            , TextInput.settings settings
            ]
        , TextArea.view
            [ TextArea.id "contact-message"
            , TextArea.label "Message"
            , TextArea.required
            , TextArea.hint "What happened, and what did you expect?"
            , TextArea.minRows 4
            , TextArea.maxLength 2000
            , TextArea.value model.message
            , TextArea.onInput MessageChanged
            , TextArea.errorMaybe (Validate.errorFor "contact-message" errors)
            , TextArea.settings settings
            ]
        , FormLayout.actions
            [ FormLayout.status form model.status
            , Layout.spacer
            , Button.view [ Button.primary, Button.submit, Button.loading (model.status == FormLayout.Submitting), Button.settings settings ] "Send message"
            ]
        ]
