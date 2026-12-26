module Page.InvoiceForm exposing (Model, Msg, init, isDirty, save, update, view)

{-| New invoice and edit of a draft (S30). The student decides who can pay and in which currency; the
currency of a saved invoice never changes. A price list item fills in a line, which can then be changed.
-}

import Api
import Api.Fees as Data exposing (Detail, FeeItem, Payer)
import Api.Json
import Api.Sections exposing (Term)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Json.Decode as Decode
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Page.InvoiceSpec as Spec
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { id : Maybe Int
    , currency : Money.Currency
    , form : Form.State ()
    , base : Remote Detail
    , items : Remote (List FeeItem)
    , terms : Remote (List Term)
    , found : Remote (List (Select.Option Int))
    , searched : String
    , payers : Remote (List Payer)
    , stale : Bool
    , keys : Api.Keys
    }


type Msg
    = GotBase (Result Api.Failure Detail)
    | GotItems (Result Api.Failure (List FeeItem))
    | GotTerms (Result Api.Failure (List Term))
    | GotFound String (Result Api.Failure (List (Select.Option Int)))
    | GotAccount Int (Result Api.Failure Data.Account)
    | Reload
    | RetryLists
    | RetryPayers
    | Focused
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Detail)


init : Context -> String -> Maybe Int -> ( Model, Cmd Msg )
init context nonce id =
    ( { id = id
      , currency = Money.nok
      , form = blank Money.nok
      , base = Remote.Loading
      , items = Remote.Loading
      , terms = Remote.Loading
      , found = Remote.Loading
      , searched = ""
      , payers = Remote.Loaded []
      , stale = False
      , keys = Api.initKeys nonce
      }
    , Cmd.batch
        [ Ui.get context.settings "/api/fee-items" Data.feeItemsDecoder GotItems
        , loadTerms context
        , id |> Maybe.map (load context) |> Maybe.withDefault Cmd.none
        , search context ""
        ]
    )


loadTerms : Context -> Cmd Msg
loadTerms context =
    Ui.get context.settings "/api/terms" Api.Sections.termsDecoder GotTerms


{-| The lists of the form again; what is typed stays.
-}
readLists : Context -> Model -> ( Model, Cmd Msg )
readLists context model =
    ( { model | terms = Remote.refresh model.terms, found = Remote.refresh model.found }
    , Cmd.batch [ loadTerms context, search context model.searched ]
    )


blank : Money.Currency -> Form.State ()
blank currency =
    Form.init (Spec.form currency)
        |> Form.set (Spec.fields currency).kind (Just "other")
        |> Spec.addFirstLine currency
        |> Form.markClean


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/invoices/" ++ String.fromInt id) Data.detailDecoder GotBase


account : Context -> Int -> Cmd Msg
account context student =
    Ui.get context.settings ("/api/students/" ++ String.fromInt student ++ "/invoices") Data.accountDecoder (GotAccount student)


search : Context -> String -> Cmd Msg
search context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "students" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map4 (\id first last group -> Select.option id (first ++ " " ++ last) |> Select.withMeta group)
                (Decode.field "id" Decode.int)
                (Decode.field "firstName" Decode.string)
                (Decode.field "lastName" Decode.string)
                (Decode.field "group" Decode.string)
            )
        )
        (GotFound typed)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


{-| The message of Ctrl+S.
-}
save : Msg
save =
    Save


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotBase result ->
            let
                ( base, effect ) =
                    Ui.settle model.base result
            in
            case result of
                Ok detail ->
                    let
                        currency =
                            detail.invoice.currency
                    in
                    ( { model
                        | base = base
                        , currency = currency
                        , stale = False
                        , payers = Remote.refresh model.payers
                        , form =
                            Form.init (Spec.form currency)
                                |> Spec.fill detail
                                |> Form.setOption (Spec.fields currency).student (Select.option detail.invoice.studentId detail.invoice.student)
                                |> Form.markClean
                      }
                    , Cmd.batch
                        [ account context detail.invoice.studentId
                        , if model.stale then
                            -- "Load again" is gone with its press
                            Klar.focus "invoice-save" Focused

                          else
                            Cmd.none
                        ]
                    , effect
                    )

                Err _ ->
                    ( { model | base = base }, Cmd.none, effect )

        GotItems result ->
            let
                ( items, effect ) =
                    Ui.settle model.items result
            in
            ( { model | items = items }, Cmd.none, effect )

        GotTerms result ->
            Ui.settle model.terms result |> (\( terms, effect ) -> ( { model | terms = terms }, Cmd.none, effect ))

        GotFound typed result ->
            if typed /= model.searched then
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.found result |> (\( found, effect ) -> ( { model | found = found }, Cmd.none, effect ))

        GotAccount student result ->
            if Form.get (Spec.fields model.currency).student model.form /= Just student then
                ( model, Cmd.none, NoEffect )

            else
                case result of
                    Ok found ->
                        ( billTo student found model, Cmd.none, NoEffect )

                    Err failure ->
                        ( { model | payers = Remote.settle model.payers (Err (Api.toProblem failure)) }, Cmd.none, unauthorized failure )

        RetryLists ->
            readLists context model |> (\( next, cmd ) -> ( next, cmd, NoEffect ))

        RetryPayers ->
            ( { model | payers = Remote.refresh model.payers }
            , Form.get (Spec.fields model.currency).student model.form |> Maybe.map (account context) |> Maybe.withDefault Cmd.none
            , NoEffect
            )

        Focused ->
            ( model, Cmd.none, NoEffect )

        Reload ->
            let
                ( next, lists ) =
                    readLists context model
            in
            ( { next | base = Remote.refresh model.base, items = Remote.refresh model.items }
            , Cmd.batch
                [ lists
                , model.id |> Maybe.map (load context) |> Maybe.withDefault Cmd.none
                , Ui.get context.settings "/api/fee-items" Data.feeItemsDecoder GotItems
                ]
            , NoEffect
            )

        FormMsg inner ->
            let
                ( typedForm, cmd ) =
                    Form.update (Spec.form model.currency) inner model.form

                form =
                    Spec.pickItems model.currency (Remote.toMaybe model.items |> Maybe.withDefault []) model.form typedForm

                f =
                    Spec.fields model.currency

                typed =
                    Form.query f.student form

                chosen =
                    Form.get f.student form
            in
            ( { model
                | form = form
                , searched = typed
                , found =
                    if typed /= model.searched then
                        Remote.refresh model.found

                    else
                        model.found
                , payers =
                    if chosen /= Form.get f.student model.form then
                        Remote.Loading

                    else
                        model.payers
              }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , if typed /= model.searched then
                    search context typed

                  else
                    Cmd.none
                , case ( chosen, chosen /= Form.get f.student model.form ) of
                    ( Just student, True ) ->
                        account context student

                    _ ->
                        Cmd.none
                ]
            , NoEffect
            )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) (Spec.form model.currency) model.form

                ( key, keys ) =
                    Api.takeKey model.keys

                ( method, path ) =
                    case model.id of
                        Just n ->
                            ( "PUT", "/api/invoices/" ++ String.fromInt n )

                        Nothing ->
                            ( "POST", "/api/invoices" )

                send r =
                    Api.request
                        { language = Context.language context.settings
                        , method = method
                        , path = path
                        , key = key
                        , body = Just (Spec.encode model.currency (Remote.toMaybe model.base |> Maybe.map (.invoice >> .version) |> Maybe.withDefault 0) r.values)
                        , decoder = Data.detailDecoder
                        , toMsg = Saved r.ticket
                        }
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, keys = keys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, attempt.request |> Maybe.map send |> Maybe.withDefault Cmd.none ]
                , NoEffect
                )

        Saved ticket result ->
            let
                ( form, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.submissionError) (Spec.form model.currency) model.form

                settled =
                    { model | form = form, keys = Api.settleKey result model.keys }

                locale =
                    Settings.locale context.settings
            in
            case result of
                Ok detail ->
                    ( { settled | form = Form.markClean form, base = Remote.Loaded detail }
                    , Cmd.map FormMsg cmd
                    , GoToAnnounce (Route.href (Route.InvoiceDetail detail.invoice.id))
                        (text locale "Kladden er lagret" "Draft saved")
                        (detail.invoice.student ++ ", " ++ Money.toString locale detail.invoice.total)
                    )

                Err failure ->
                    ( { settled | stale = failure.code == "conflict" || failure.code == "notDraft" }, Cmd.map FormMsg cmd, unauthorized failure )


{-| The guardians of the chosen student, the one who pays the bills chosen, and the student's currency.
Lines priced in another currency cannot be carried over, so they start again.
-}
billTo : Int -> Data.Account -> Model -> Model
billTo student found model =
    let
        keep =
            model.id /= Nothing || found.currency == model.currency

        old =
            Spec.fields model.currency

        currency =
            if keep then
                model.currency

            else
                found.currency

        f =
            Spec.fields currency

        clean =
            not (Form.isDirty model.form)

        start =
            if keep then
                model.form

            else
                blank currency
                    |> Form.set f.student (Just student)
                    |> (case Form.chosenOption old.student model.form of
                            Just option ->
                                Form.setOption f.student option

                            Nothing ->
                                identity
                       )
                    |> Form.set f.kind (Form.get old.kind model.form)
                    |> Form.set f.term (Form.get old.term model.form)
                    |> Form.set f.note (Form.get old.note model.form)

        known =
            List.any (\p -> Just p.id == Form.get f.payer start) found.payers

        form =
            if known then
                start

            else
                Form.set f.payer (found.payers |> List.head |> Maybe.map .id) start
    in
    { model
        | currency = currency
        , payers = Remote.Loaded found.payers
        , form =
            if clean then
                Form.markClean form

            else
                form
    }


unauthorized : Api.Failure -> Effect
unauthorized failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect



-- VIEW


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        back =
            case model.id of
                Just id ->
                    Route.href (Route.InvoiceDetail id)

                Nothing ->
                    Route.href Route.Invoices

        ready =
            case model.id of
                Just _ ->
                    Remote.map2 (\_ items -> items) model.base model.items

                Nothing ->
                    model.items
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title =
                if model.id == Nothing then
                    text locale "Ny faktura" "New invoice"

                else
                    text locale "Endre kladden" "Edit draft"
            , subtitle = text locale "En kladd får nummer og forfall når den utstedes." "A draft gets its number and due date when it is issued."
            , back =
                Just
                    ( back
                    , if model.id == Nothing then
                        text locale "Fakturaer" "Invoices"

                      else
                        text locale "Fakturaen" "The invoice"
                    )
            , actions = []
            , badges = []
            }
        , Layout.stack [] (RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry Reload ] ready (viewForm context model back >> List.singleton))
        ]


viewForm : Context -> Model -> String -> List FeeItem -> Html Msg
viewForm context model back items =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        spec =
            Spec.form model.currency

        bound =
            Form.bind locale FormMsg spec model.form

        f =
            Spec.fields model.currency

        options =
            items
                |> List.filter (\i -> i.active && i.currency == model.currency)
                |> List.map (\i -> Select.option i.id i.name |> Select.withMeta (Money.toString locale i.amount))
    in
    FormLayout.view
        [ FormLayout.id "invoice-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
        [ if model.stale then
            Ui.loadAgain settings { name = "invoice", onLoad = Reload }

          else
            Html.text ""
        , FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , FormLayout.grid 2
            [ Form.select bound f.student model.found [ Select.serverSearch, Select.onRetry RetryLists, Select.settings settings ]
            , Form.select bound f.payer (Remote.map (List.map payerOption) model.payers) [ Select.onRetry RetryPayers, Select.settings settings ]
            , Form.select bound f.kind (Remote.Loaded (List.map (\k -> Select.option k (Words.kind locale k)) [ "tuition", "deposit", "other" ])) [ Select.settings settings ]
            , Form.select bound f.term (Remote.map (List.reverse >> List.map (\t -> Select.option t.id t.name)) model.terms) [ Select.onRetry RetryLists, Select.clearable, Select.settings settings ]
            ]
        , Text.secondary (text locale "Valuta: " "Currency: " ++ Money.currencyCode model.currency ++ text locale ", fra elevens faktureringsvaluta." ", from the student's billing currency.")
        , Layout.stack [ Layout.gap 3 ]
            (List.indexedMap (viewLine context model bound options) (Spec.rows model.currency model.form)
                ++ [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignCenter ]
                        [ Form.addRow bound f.lines [ Button.secondary, Button.id "invoice-add-line" ] (text locale "Legg til linje" "Add line")
                        , Layout.spacer
                        , Text.heading
                            (text locale "Sum: " "Total: "
                                ++ (Spec.total model.currency model.form |> Maybe.map (Money.toString locale) |> Maybe.withDefault "-")
                            )
                        ]
                   ]
            )
        , Form.textArea bound f.note [ TextArea.rows 2, TextArea.settings settings ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal back), Button.id "invoice-cancel", Button.settings settings ] (text locale "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "invoice-save", Button.settings settings ]
                (text locale "Lagre kladd" "Save draft")
            ]
        ]


payerOption : Payer -> Select.Option Int
payerOption payer =
    Select.option payer.id payer.name


viewLine : Context -> Model -> Form.View Msg -> List (Select.Option Int) -> Int -> Spec.LineFields -> Html Msg
viewLine context model bound options i row =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (text locale "Linje " "Line " ++ String.fromInt (i + 1)), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.select bound row.item (Remote.Loaded options) [ Select.clearable, Select.settings settings ]
                , Form.textInput bound row.description [ TextInput.settings settings ]
                , Form.numberInput bound row.quantity [ NumberInput.settings settings ]
                , Form.moneyInput bound row.unit [ MoneyInput.settings settings ]
                ]
            , if List.length (Spec.rows model.currency model.form) > 1 then
                Layout.row [] [ Form.removeRow bound (Spec.fields model.currency).lines i [ Button.danger, Button.small ] ]

              else
                Html.text ""
            ]
        ]
