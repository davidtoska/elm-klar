module Page.Gallery.FormModel exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: the form model. A flat form first (a customer account: four
texts, a country, several segments, a server problem on one text, a dirty check,
load and read back a record), then a wizard with every kind of field, steps, a
repeating group and a review step (`Page.Gallery.FormModel.Wizard`).

The application's own code of the flat form is between the markers `A`, `B`
and `C`.

-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Dialog as Dialog
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.Gallery.FormModel.Options as OptionStates
import Page.Gallery.FormModel.OrderLines as OrderLines
import Page.Gallery.FormModel.Pickers as Pickers
import Page.Gallery.FormModel.PriceList as PriceList
import Page.Gallery.FormModel.Terms as Terms
import Page.Gallery.FormModel.UserName as UserName
import Page.Gallery.FormModel.Wizard as Wizard
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options



-- THE APPLICATION'S DOMAIN (not part of the count: every version has it)


type CountryId
    = CountryId String


type SegmentId
    = SegmentId Int


type alias Account =
    { name : String
    , legalName : String
    , registrationNumber : String
    , website : String
    , country : CountryId
    , segments : List SegmentId
    }


countryOptions : List (Select.Option CountryId)
countryOptions =
    [ Select.option (CountryId "no") "Norway"
    , Select.option (CountryId "se") "Sweden"
    , Select.option (CountryId "dk") "Denmark"
    , Select.option (CountryId "de") "Germany"
    , Select.option (CountryId "nl") "Netherlands"
    , Select.option (CountryId "pl") "Poland"
    ]


segmentOptions : List (Select.Option SegmentId)
segmentOptions =
    [ Select.option (SegmentId 1) "Grocery" |> Select.withGroup "Retail"
    , Select.option (SegmentId 2) "Fashion" |> Select.withGroup "Retail"
    , Select.option (SegmentId 3) "Machinery" |> Select.withGroup "Industry"
    , Select.option (SegmentId 4) "Chemicals" |> Select.withGroup "Industry"
    , Select.option (SegmentId 5) "Logistics" |> Select.withGroup "Services"
    , Select.option (SegmentId 6) "Software" |> Select.withGroup "Services"
    ]


{-| The account the "Load" button loads.
-}
savedAccount : Account
savedAccount =
    { name = "Northwind Trading"
    , legalName = "Northwind Trading AS"
    , registrationNumber = "12345678"
    , website = "https://northwind.example"
    , country = CountryId "no"
    , segments = [ SegmentId 1, SegmentId 5 ]
    }


{-| Local validation fixture for the form's server-problem presentation.
-}
type BackendField
    = Name
    | LegalName
    | Registration
    | Website
    | CountryField


type alias BackendProblem =
    { field : BackendField, message : String }


save : { a | name : String, registration : String, country : CountryId } -> List BackendProblem
save values =
    List.filterMap identity
        [ if values.name == "Acme Trading" then
            Just { field = Name, message = "A customer with this name already exists." }

          else
            Nothing
        , if values.registration == "00000000" then
            Just { field = Registration, message = "This registration number belongs to another customer." }

          else
            Nothing
        , if values.country == CountryId "pl" then
            Just { field = CountryField, message = "We cannot take customers in this country yet." }

          else
            Nothing
        ]



-- A: THE DECLARATION


type alias Fields =
    { name : Form.Field String
    , legalName : Form.Field String
    , registration : Form.Field String
    , website : Form.Field String
    , country : Form.Field (Maybe CountryId)
    , segments : Form.Field (List SegmentId)
    }


type alias Values =
    { name : String
    , legalName : String
    , registration : String
    , website : Maybe String
    , country : CountryId
    , segments : List SegmentId
    }


countryIds : Ids CountryId
countryIds =
    Ids.make { toKey = \(CountryId code) -> code, fromKey = Just << CountryId }


segmentIds : Ids SegmentId
segmentIds =
    Ids.make { toKey = \(SegmentId n) -> String.fromInt n, fromKey = Maybe.map SegmentId << String.toInt }


form : Form.Form () Fields Values
form =
    Spec.define "account" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
        |> Spec.with (Spec.text "Legal name" |> Spec.required)
        |> Spec.with (Spec.text "Registration number" |> Spec.required |> Spec.rules [ registrationFormat ])
        |> Spec.with (Spec.text "Website" |> Spec.rules [ httpUrl ])
        |> Spec.with (Spec.choice countryIds "Country" |> Spec.required)
        |> Spec.with (Spec.choices segmentIds "Segments" |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


registrationFormat : Validate.Validator
registrationFormat =
    Validate.digits 8


httpUrl : Validate.Validator
httpUrl =
    Validate.url



-- B: LOAD, READ BACK, AND THE SERVER'S PROBLEMS


fill : Account -> Form.State () -> Form.State ()
fill a =
    Form.set f.name a.name
        >> Form.set f.legalName a.legalName
        >> Form.set f.registration a.registrationNumber
        >> Form.set f.website a.website
        >> Form.set f.country (Just a.country)
        >> Form.set f.segments a.segments


toAccount : Values -> Account
toAccount v =
    { name = v.name
    , legalName = v.legalName
    , registrationNumber = v.registration
    , website = Maybe.withDefault "" v.website
    , country = v.country
    , segments = v.segments
    }


fromBackend : BackendProblem -> Form.Problem ()
fromBackend p =
    case p.field of
        Name ->
            Form.problem f.name p.message

        LegalName ->
            Form.problem f.legalName p.message

        Registration ->
            Form.problem f.registration p.message

        Website ->
            Form.problem f.website p.message

        CountryField ->
            Form.problem f.country p.message



-- C: THE MODEL, THE UPDATE AND THE VIEW


type alias Model =
    { form : Form.State ()
    , saved : Maybe Account
    , wizard : Wizard.Model
    , terms : Terms.Model
    , options : OptionStates.Model
    , userName : UserName.Model
    , pickers : Pickers.Model
    , orderLines : OrderLines.Model
    , priceList : PriceList.Model
    , dialog : Dialog.State ()
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Load
    | Revert
    | OpenDialog
    | DialogMsg Dialog.Msg
    | WizardMsg Wizard.Msg
    | TermsMsg Terms.Msg
    | OptionsMsg OptionStates.Msg
    | UserNameMsg UserName.Msg
    | PickersMsg Pickers.Msg
    | OrderLinesMsg OrderLines.Msg
    | PriceListMsg PriceList.Msg


init : ( Model, Cmd Msg )
init =
    ( { form = Form.init form, saved = Nothing, dialog = Dialog.init "gallery-form-dialog" form, wizard = Wizard.init, terms = Terms.init, options = OptionStates.init, userName = UserName.init, pickers = Pickers.init, orderLines = OrderLines.init, priceList = PriceList.init }, Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        OpenDialog ->
            Dialog.open "open-gallery-form-dialog" (Form.init form) model.dialog
                |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            let
                ( dialog, cmd, outcome ) =
                    Dialog.update Settings.default form inner model.dialog
            in
            case outcome of
                Dialog.Submit ticket _ ->
                    Dialog.finish ticket (Ok "Saved") form dialog
                        |> Tuple.mapBoth (\settled -> { model | dialog = settled }) (\c -> Cmd.batch [ Cmd.map DialogMsg cmd, Cmd.map DialogMsg c ])

                _ ->
                    ( { model | dialog = dialog }, Cmd.map DialogMsg cmd )

        WizardMsg inner ->
            Wizard.update inner model.wizard
                |> Tuple.mapBoth (\wizard -> { model | wizard = wizard }) (Cmd.map WizardMsg)

        TermsMsg inner ->
            Terms.update inner model.terms
                |> Tuple.mapBoth (\terms -> { model | terms = terms }) (Cmd.map TermsMsg)

        OptionsMsg inner ->
            OptionStates.update inner model.options
                |> Tuple.mapBoth (\options -> { model | options = options }) (Cmd.map OptionsMsg)

        UserNameMsg inner ->
            UserName.update inner model.userName
                |> Tuple.mapBoth (\userName -> { model | userName = userName }) (Cmd.map UserNameMsg)

        PickersMsg inner ->
            Pickers.update inner model.pickers
                |> Tuple.mapBoth (\pickers -> { model | pickers = pickers }) (Cmd.map PickersMsg)

        OrderLinesMsg inner ->
            OrderLines.update inner model.orderLines
                |> Tuple.mapBoth (\orderLines -> { model | orderLines = orderLines }) (Cmd.map OrderLinesMsg)

        PriceListMsg inner ->
            PriceList.update inner model.priceList
                |> Tuple.mapBoth (\priceList -> { model | priceList = priceList }) (Cmd.map PriceListMsg)

        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        Load ->
            ( { model | form = Form.init form |> fill savedAccount |> Form.markClean }, Cmd.none )

        Revert ->
            ( { model | form = Form.revert form model.form }, Cmd.none )

        Save ->
            let
                attempt =
                    Form.submit Locale.default form model.form
            in
            case attempt.request of
                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd )

                Just request ->
                    let
                        found =
                            List.map fromBackend (save request.values)

                        result =
                            if List.isEmpty found then
                                Ok "Saved."

                            else
                                Err (Submission.Rejected (List.map (\p -> { field = p.field, message = p.message }) found))

                        ( state, cmd ) =
                            Form.finish request.ticket result form attempt.state
                    in
                    ( { model
                        | form = state
                        , saved =
                            if List.isEmpty found then
                                Just (toAccount request.values)

                            else
                                model.saved
                      }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, Cmd.map FormMsg cmd ]
                    )


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none


accountForm : Config.Config -> Locale -> Model -> Html Msg
accountForm playground locale model =
    let
        v =
            Form.bind locale FormMsg form model.form
    in
    FormLayout.view (Options.klarFormLayout playground (List.concat [ Config.keep playground "Form.Layout" "id" (FormLayout.id "account"), Config.keep playground "Form.Layout" "onSubmit" (FormLayout.onSubmit Save) ]))
        [ Form.summary v
        , FormLayout.unsavedFlag (Options.klarFormLayout playground (List.concat [ Config.keep playground "Form.Layout" "settings" (FormLayout.settings (Settings.withLocale locale Settings.default)) ])) (Form.isDirty model.form)
        , FormLayout.section "Account"
            "Who the customer is, as registered."
            [ FormLayout.grid 2
                [ Form.textInput v f.name (Options.klarTextInput playground (List.concat [ Config.keep playground "TextInput" "hint" (TextInput.hint "How the customer appears in lists.") ]))
                , Form.textInput v f.legalName []
                , Form.textInput v f.registration (Options.klarTextInput playground (List.concat [ Config.keep playground "TextInput" "placeholder" (TextInput.placeholder "8 digits") ]))
                , Form.textInput v f.website (Options.klarTextInput playground (List.concat [ Config.keep playground "TextInput" "url" TextInput.url ]))
                , Form.select v f.country (Remote.Loaded countryOptions) []
                , Form.multiSelect v f.segments (Remote.Loaded segmentOptions) []
                ]
            ]
        , FormLayout.actions
            [ Submission.view [ FormLayout.settings (Settings.withLocale locale Settings.default) ] (Form.submission model.form)
            , Layout.spacer
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick Revert), Config.keep playground "Button" "disabled" (Button.disabled (not (Form.isDirty model.form))) ])) "Revert"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick Load) ])) "Load saved account"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "submit" Button.submit ])) "Save"
            ]
        ]



-- THE PAGE (not part of the count)


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    Doc.overlayHost
        { attributes = []
        , overlays =
            Dialog.view DialogMsg
                (Options.klarFormDialog playground
                    [ Dialog.title "Edit account"
                    , Dialog.settings (Settings.withLocale locale Settings.default)
                    ]
                )
                form
                (\v ->
                    [ Form.textInput v (Form.fields form).name []
                    , Form.textInput v (Form.fields form).legalName []
                    ]
                )
                model.dialog
        , page =
            [ Doc.configuredPage playground
                { title = "Form model"
                , description = "A form declared once: the values of every field live in one state that knows when it is dirty, loads and returns a record, takes the server's problems per field, owns the steps and the repeating rows, and lists every problem with a way to go to it. Try the flat form first: press Save on the empty form (every problem shows and the focus moves to the summary), type the name Acme Trading and the registration number 00000000, then Save (the server refuses and its words show at the fields until you edit them), or Load a saved account and type a letter and delete it again (clean again)."
                }
                [ Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Form.Check", "Form.Submission", "Ids" ]
                    "A flat form"
                    "A customer account: texts, a country, several segments, the server's problems, the mark for unsaved changes."
                    [ Doc.configuredExample playground [ "Form.Spec", "Form", "Form.Check", "Form.Submission", "Ids" ] { title = "A customer account", description = Nothing, code = Nothing } (accountForm playground locale model)
                    , Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
                        [ Text.caption
                            ("Unsaved changes: "
                                ++ (if Form.isDirty model.form then
                                        "yes"

                                    else
                                        "no"
                                   )
                            )
                        , Text.caption
                            (case model.saved of
                                Just account ->
                                    "Last saved: " ++ account.name ++ ", " ++ account.registrationNumber ++ ", " ++ String.fromInt (List.length account.segments) ++ " segments."

                                Nothing ->
                                    "Nothing saved yet."
                            )
                        ]
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Form.Check", "Ids" ]
                    "A wizard"
                    "Four steps over one declaration: every kind of field (text, long text, number, choice, several choices, switch, tags, files), a repeating group of contacts with a rule across the rows, a checkbox the model does not hold but still counts, and a review step that lists every problem of every step. Click Next on an empty step; click a later step in the stepper (it checks the steps on the way); add and remove contacts; Load a saved customer and change a letter."
                    [ Doc.configuredExample playground
                        [ "Form.Spec", "Form", "Form.Check", "Ids" ]
                        { title = "Customer onboarding"
                        , description = Just "Next, Back, the stepper and the review list all come from the form. The code of the declaration is in Page.Gallery.FormModel.Wizard."
                        , code = Just wizardCode
                        }
                        (Html.map WizardMsg (Wizard.view playground locale model.wizard))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Form.Check", "Ids" ]
                    "Dates, money, identifiers and fields that depend on others"
                    "Every value of a business form is a kind of its own, on Klar's own types: a radio choice, an organisation number that is only part of the form for a company (shown and required when Company is chosen, left out of the values otherwise), a credit limit in exact money with its limits, a first delivery date with an earliest day, a contract period, and a checkbox that must be ticked. Choose Company and type an organisation number with a wrong check digit, type 600000 as the credit limit and leave the field, or pick a date before the earliest one."
                    [ Doc.example
                        { title = "A customer's terms"
                        , description = Just "Spec.date, Spec.dateRange, Spec.money, Spec.masked, Form.radio and Form.checkbox; Spec.shownWhen and Spec.requiredWhen for the organisation number."
                        , code = Just termsCode
                        }
                        (Html.map TermsMsg (Terms.view playground locale model.terms))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec" ]
                    "Asking the server while the user types"
                    "A user name must be free, and only the server knows. The application sends the request when the name changes and tells the form with Form.awaiting (the field's hint says “Checking ...”) and Form.answered (the answer, for the name it was about). Type aurora and wait; type quickly past it (the answer about the older text is dropped); press Create account while the question is open (the form refuses and says the name is still being checked; this page remembers the press and creates the account when the name turns out free)."
                    [ Doc.example
                        { title = "A user name that must be free"
                        , description = Just "The library sends nothing: the request is the application's, here a pause of 800 ms."
                        , code = Just UserName.code
                        }
                        (Html.map UserNameMsg (UserName.view locale model.userName))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Select", "MultiSelect", "Remote" ]
                    "Options from a server"
                    "Form.select and Form.multiSelect take their options as a Remote. The field keeps the chosen value in the form while the options load, and a failed list offers “Try again” through Select.onRetry and MultiSelect.onRetry."
                    [ Doc.example
                        { title = "Every state of the options"
                        , description = Just "Loading, failed, empty, refreshing and old data of one list, shown in a select and a multiple select of a form."
                        , code = Just optionsCode
                        }
                        (Html.map OptionsMsg (OptionStates.view playground locale model.options))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Autocomplete", "TreeSelect", "Transfer", "Picking" ]
                    "Type-ahead, trees and two lists"
                    "A choice can be typed (Form.autocomplete) or picked from a hierarchy (Form.treeSelect), and several choices can be checked in a tree (Form.multiTreeSelect) or moved between two lists (Form.transfer). Each control keeps its own state inside the form state, so the model has one Form.State. Type “con” and leave the customer field, type “zzz” and leave it (the text stays, with a problem), check Nordics, move two products, and press Save with a field empty."
                    [ Doc.example
                        { title = "A promotion"
                        , description = Just "The label, hint, required mark, problems and focus of the summary are the form's, as for a select."
                        , code = Just Pickers.code
                        }
                        (Html.map PickersMsg (Pickers.view locale model.pickers))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec" ]
                    "Defaults for a new row"
                    "A repeating group declares what each new row starts with: Spec.initial on the row's own fields. The form starts with one line (Spec.atLeast 1) that already has a quantity of 1 and Ship now on. Change them and click Add line: the new line has the declared values again, with no code in the update. Press Save order with a product left empty."
                    [ Doc.example
                        { title = "Order lines"
                        , description = Just "Spec.initial (Just 1) on the quantity and Spec.initial True on the switch; Form.addRow adds the row."
                        , code = Just OrderLines.code
                        }
                        (Html.map OrderLinesMsg (OrderLines.view locale model.orderLines))
                    ]
                , Doc.configuredSection playground
                    [ "Form", "Form.Spec", "Money" ]
                    "One row per currency"
                    "A price list has a row for each currency, with one Spec.money field in the row. Form.fillRows loads the rows and Form.setCurrency gives each its own currency, so the NOK, EUR and USD rows each read what is typed in their own currency. The EUR row has no price yet and still shows its currency. The form starts clean: type a price, and Save prices."
                    [ Doc.example
                        { title = "Prices in NOK, EUR and USD"
                        , description = Just "Form.fillRows with a fill that calls Form.setCurrency before Form.set; the currency code is a text field the view never draws."
                        , code = Just PriceList.code
                        }
                        (Html.map PriceListMsg (PriceList.view locale model.priceList))
                    ]
                , Doc.configuredSection playground
                    [ "Form.Dialog" ]
                    "Forms in a dialog or drawer"
                    "Klar.Form.Dialog wraps a Form inside a Modal or Drawer with built-in unsaved-changes confirmation, submission tickets, and stale-response protection."
                    [ Doc.configuredExample playground
                        [ "Form.Dialog" ]
                        { title = "Modal or drawer form"
                        , description = Just "Keep a Dialog.State in your model, pass the returned overlays to Overlay.host / AppShell.overlays, and settle replies with Dialog.finish."
                        , code = Just "Dialog.view DialogMsg [ Dialog.title \"Edit record\" ] form renderFields model.dialog"
                        }
                        (Button.view [ Button.id "open-gallery-form-dialog", Button.secondary, Button.onClick OpenDialog ] "Open form dialog")
                    ]
                ]
            ]
        }


optionsCode : String
optionsCode =
    String.join "\n"
        [ "Form.select v f.carrier model.carriers [ Select.onRetry FetchCarriers ]"
        , "Form.multiSelect v f.zones model.zones [ MultiSelect.onRetry FetchZones ]"
        , ""
        , "-- model.carriers : Remote (List (Select.Option CarrierId))"
        , "-- Refreshing: Remote.refresh (Loaded carriers)"
        , "-- Old data: Remote.refreshWith (Loaded carriers) (Err problem) time"
        ]


termsCode : String
termsCode =
    String.join "\n"
        [ "form : Form.Form () Fields Terms"
        , "form ="
        , "    Spec.define \"terms\" Fields Terms"
        , "        |> Spec.with (Spec.choice kindIds \"Customer kind\" |> Spec.required)"
        , "        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber \"Organisation number\")"
        , "        |> Spec.with (Spec.money Money.nok \"Credit limit\" |> Spec.required |> Spec.minMoney (Money.zero Money.nok) |> Spec.maxMoney highestCreditLimit)"
        , "        |> Spec.with (Spec.date \"First delivery\" |> Spec.required |> Spec.minDate firstDeliveryDay)"
        , "        |> Spec.with (Spec.dateRange \"Contract period\")"
        , "        |> Spec.with (Spec.toggle \"I accept the terms of delivery\" |> Spec.rule identity acceptMessage)"
        , "        |> Spec.shownWhen isCompany .organisationNumber"
        , "        |> Spec.requiredWhen isCompany .organisationNumber"
        , "        |> Spec.build"
        , ""
        , "-- the view"
        , "Form.radio v f.kind kinds [ Radio.horizontal ]"
        , "Form.maskedInput v f.organisationNumber []"
        , "Form.moneyInput v f.creditLimit []"
        , "Form.datePicker v f.firstDelivery []"
        , "Form.dateRangePicker v f.contract []"
        , "Form.checkbox v f.accepted []"
        ]


wizardCode : String
wizardCode =
    String.join "\n"
        [ "form : Form.Form Step Fields Customer"
        , "form ="
        , "    Spec.define \"wizard\" Fields Customer"
        , "        |> Spec.step Account (\\_ -> \"Account\")"
        , "        |> Spec.with (Spec.text \"Name\" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])"
        , "        |> Spec.with (Spec.choice countryIds \"Country\" |> Spec.required)"
        , "        |> Spec.with (Spec.tags \"Certifications\")"
        , "        |> Spec.with (Spec.files \"Signed contract\" |> Spec.one |> Spec.required)"
        , "        |> Spec.step Contacts (\\_ -> \"Contacts\")"
        , "        |> Spec.with (Spec.rows { label = \"Contacts\", item = \\_ -> \"Contact\" } contactForm |> Spec.atLeast 1 |> Spec.rule onlyOnePrimary message)"
        , "        |> Spec.step Delivery (\\_ -> \"Delivery\")"
        , "        |> Spec.with (Spec.number \"Lead time in days\" |> Spec.required |> Spec.whole)"
        , "        |> Spec.step Review (\\_ -> \"Review\")"
        , "        |> Spec.build"
        ]
