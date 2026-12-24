module Page.BillingRun exposing (Model, Msg, init, update, view)

{-| Screen 37, the billing run (S31) in three steps: choose the term and the year levels, look at what the
server would write, and write it. The preview comes from the server's own list, so the page adds nothing up.
A run that is repeated creates nothing: every student has at most one tuition invoice per term.
-}

import Api
import Api.Billing as Data exposing (Preview, PreviewRow)
import Api.Sections exposing (Term)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.CheckboxGroup as CheckboxGroup
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { terms : Remote (List Term)
    , term : Select.State Int
    , levels : List Int
    , step : Step
    , busy : Bool
    , problem : Maybe String
    , table : Table.State Int
    , keys : Api.Keys
    }


type Step
    = Choose
    | Look Preview
    | Done ( Int, Int )


type Msg
    = GotTerms (Result Api.Failure (List Term))
    | Reload
    | TermMsg (Select.Msg Int)
    | Levels (List Int)
    | Ask
    | Previewed (Result Api.Failure Preview)
    | Back
    | Run
    | Ran (Result Api.Failure ( Int, Int ))
    | TableMsg Table.Msg


allLevels : List Int
allLevels =
    List.range 8 13


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { terms = Remote.Loading
      , term = Select.init "billing-term"
      , levels = allLevels
      , step = Choose
      , busy = False
      , problem = Nothing
      , table = Table.init "billing-rows"
      , keys = Api.initKeys nonce
      }
    , terms context
    )


terms : Context -> Cmd Msg
terms context =
    Ui.get context.settings "/api/terms" Api.Sections.termsDecoder GotTerms


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        post path key decoder toMsg =
            Api.request
                { language = Context.language context.settings
                , method = "POST"
                , path = path
                , key = key
                , body =
                    Just
                        (Encode.object
                            [ ( "termId", Encode.int (Select.value model.term |> Maybe.withDefault 0) )
                            , ( "yearLevels", Encode.list Encode.int model.levels )
                            ]
                        )
                , decoder = decoder
                , toMsg = toMsg
                }

        ( key1, keys ) =
            Api.takeKey model.keys

        failed settled failure =
            if failure.status == 401 then
                ( settled, Cmd.none, Unauthorized )

            else
                ( { settled | problem = Just failure.message }, Cmd.none, NoEffect )
    in
    case msg of
        GotTerms result ->
            Ui.settle model.terms result |> (\( list, effect ) -> ( { model | terms = list }, Cmd.none, effect ))

        Reload ->
            ( { model | terms = Remote.refresh model.terms }, terms context, NoEffect )

        TermMsg inner ->
            Select.update inner model.term |> (\( term, cmd ) -> ( { model | term = term, problem = Nothing }, Cmd.map TermMsg cmd, NoEffect ))

        Levels levels ->
            ( { model | levels = levels, problem = Nothing }, Cmd.none, NoEffect )

        Ask ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | busy = True, problem = Nothing, keys = keys }, post "/api/billing/preview" key1 Data.previewDecoder Previewed, NoEffect )

        Previewed result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok preview ->
                    ( { settled | step = Look preview }, Cmd.none, NoEffect )

                Err failure ->
                    failed settled failure

        Back ->
            ( { model | step = Choose, problem = Nothing }, Cmd.none, NoEffect )

        Run ->
            if model.busy then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | busy = True, problem = Nothing, keys = keys }
                , post "/api/billing/run" key1 (Decode.map2 Tuple.pair (Decode.field "created" Decode.int) (Decode.field "alreadyInvoiced" Decode.int)) Ran
                , NoEffect
                )

        Ran result ->
            let
                settled =
                    { model | busy = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok counts ->
                    ( { settled | step = Done counts }, Cmd.none, NoEffect )

                Err failure ->
                    failed settled failure

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect ))


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx =
            text locale
    in
    ListKit.frame
        { title = tx "Fakturering av termin" "Billing run"
        , intro = tx "Én kladd med skolepenger for hver aktive elev som ikke har faktura for terminen." "One tuition draft for every active student without an invoice for the term."
        , actions = []
        }
        (Layout.stack [ Layout.gap 4 ]
            [ Stepper.view
                [ Stepper.current
                    (case model.step of
                        Choose ->
                            0

                        Look _ ->
                            1

                        Done _ ->
                            2
                    )
                , Stepper.ariaLabel (tx "Trinn i faktureringen" "Steps of the billing run")
                , Stepper.settings settings
                ]
                [ Stepper.step (tx "Velg" "Choose"), Stepper.step (tx "Se over" "Review"), Stepper.step (tx "Ferdig" "Done") ]
            , case model.problem of
                Just message ->
                    Alert.view [ Alert.id "billing-problem", Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            , case model.step of
                Choose ->
                    choose settings locale model

                Look preview ->
                    look settings locale model preview

                Done counts ->
                    done settings locale counts
            ]
        )


choose : Settings.Settings -> Locale -> Model -> Html Msg
choose settings locale model =
    let
        tx =
            text locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ -- a width inside a column would be read as a height, so the field has a row of its own
          Layout.row []
            [ Layout.stack [ Layout.width 320 ]
                [ Select.view TermMsg
                    [ Select.label (tx "Termin" "Term")
                    , Select.remote (Remote.map (List.filter (\t -> t.status /= "closed") >> List.map (\t -> Select.option t.id t.name)) model.terms)
                    , Select.onRetry Reload
                    , Select.settings settings
                    ]
                    model.term
                ]
            ]
        , CheckboxGroup.view
            [ CheckboxGroup.id "billing-levels"
            , CheckboxGroup.label (tx "Trinn" "Year levels")
            , CheckboxGroup.horizontal
            , CheckboxGroup.options (List.map (\level -> CheckboxGroup.option level (tx (String.fromInt level ++ ". trinn") ("Year " ++ String.fromInt level))) allLevels)
            , CheckboxGroup.selected model.levels
            , CheckboxGroup.onChange Levels
            , CheckboxGroup.settings settings
            ]
        , Layout.row []
            [ Button.view
                [ Button.primary
                , Button.id "billing-preview"
                , Button.loading model.busy
                , Button.disabled (Select.value model.term == Nothing || List.isEmpty model.levels)
                , Button.onClick Ask
                , Button.settings settings
                ]
                (tx "Se over" "Preview")
            ]
        ]


look : Settings.Settings -> Locale -> Model -> Preview -> Html Msg
look settings locale model preview =
    let
        tx =
            text locale

        count id label value =
            Stat.view [ Stat.id id, Stat.label label, Stat.int value, Stat.settings settings ]

        currency money =
            Money.currencyCode (Money.currencyOf money)
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.heading preview.term
        , Stat.row
            (count "billing-new" (tx "Elever å fakturere" "Students to invoice") preview.toInvoice
                :: count "billing-already" (tx "Allerede fakturert" "Already invoiced") preview.already
                :: count "billing-siblings" (tx "Søskenrabatter" "Sibling discounts") preview.siblings
                :: List.map
                    (\( _, total ) ->
                        Stat.view [ Stat.id ("billing-total-" ++ currency total), Stat.label (tx "Sum, " "Total, " ++ currency total), Stat.money total, Stat.settings settings ]
                    )
                    preview.totals
            )
        , if preview.withoutPayer > 0 then
            Alert.view [ Alert.id "billing-without-payer", Alert.tone Theme.Warning, Alert.settings settings ]
                (tx "Elever uten betaler, som ikke blir fakturert: " "Students without a payer, who are not invoiced: " ++ String.fromInt preview.withoutPayer)

          else
            Html.text ""
        , Table.view TableMsg
            [ Table.ariaLabel (tx "Fakturaene som blir laget" "The invoices to be made")
            , Table.settings settings
            , Table.rowId Ids.int .studentId
            , Table.remote (Remote.Loaded preview.rows)
            , Table.searchable
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columns (columns locale)
            , Table.emptyState [ EmptyState.title (tx "Alle er fakturert for terminen" "Everyone is invoiced for the term") ]
            ]
            model.table
        , Layout.row [ Layout.gap 2 ]
            [ Button.view [ Button.secondary, Button.id "billing-back", Button.onClick Back, Button.settings settings ] (tx "Tilbake" "Back")
            , Button.view [ Button.primary, Button.id "billing-run", Button.loading model.busy, Button.onClick Run, Button.settings settings ]
                (tx ("Lag " ++ String.fromInt preview.toInvoice ++ " kladder") ("Create " ++ String.fromInt preview.toInvoice ++ " drafts"))
            ]
        ]


columns : Locale -> List (Table.Column PreviewRow Msg)
columns locale =
    let
        tx =
            text locale
    in
    [ Table.text (Table.columnId "student") (tx "Elev" "Student") .student [ Table.minWidth 160 ]
    , Table.int (Table.columnId "year") (tx "Trinn" "Year") .yearLevel [ Table.width 80 ]
    , Table.text (Table.columnId "guardian") (tx "Betaler" "Payer") .guardian [ Table.minWidth 150 ]
    , Table.money (Table.columnId "tuition") (tx "Skolepenger" "Tuition") .tuition [ Table.width 140 ]
    , Table.money (Table.columnId "activity") (tx "Aktiviteter" "Activities") .activity [ Table.width 130 ]
    , Table.money (Table.columnId "discount") (tx "Søskenrabatt" "Sibling discount") .discount [ Table.width 150 ]
    , Table.money (Table.columnId "total") (tx "Sum" "Total") .total [ Table.width 140 ]
    ]


done : Settings.Settings -> Locale -> ( Int, Int ) -> Html Msg
done settings locale ( created, already ) =
    let
        tx =
            text locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ Alert.view
            [ Alert.id "billing-done"
            , Alert.tone
                (if created > 0 then
                    Theme.Success

                 else
                    Theme.Info
                )
            , Alert.settings settings
            ]
            (tx (String.fromInt created ++ " opprettet, " ++ String.fromInt already ++ " allerede fakturert.") (String.fromInt created ++ " created, " ++ String.fromInt already ++ " already invoiced."))
        , Layout.row [ Layout.gap 2 ]
            [ Button.view [ Button.primary, Button.id "billing-drafts", Button.href (Link.internal (Route.href Route.Invoices ++ "?status=draft")), Button.settings settings ] (tx "Se kladdene" "See the drafts")
            , Button.view [ Button.secondary, Button.id "billing-again", Button.onClick Back, Button.settings settings ] (tx "Ny kjøring" "Run again")
            ]
        ]
