module Page.Reminders exposing (Model, Msg, enter, init, overlays, update, view)

{-| Reminders (`/reminders`): the invoices that can be reminded now, by the level of their next
reminder. Whoever may send ticks them, sees how many and what the fees come to, and confirms; the
answer lists the letters to print. `?ids=1,2` (from the invoices) shows those only, ticked.
-}

import Api.Invoices
import Api.Reminders exposing (Candidate, Run)
import Context exposing (Context)
import Copy
import Copy.Lists as Lists
import Copy.Reminders as R
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Filters =
    { level : String
    , ids : String
    , customerId : String
    }


type alias Model =
    { list : ServerList.State Int Candidate
    , filters : Filters
    , asked : Maybe Filters
    , preselect : Bool
    , fee : MoneyInput.State
    , company : Maybe Api.Invoices.Company
    , confirm : ConfirmDialog.State
    , run : Maybe Run
    , letters : Table.State Int
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Candidate)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Candidate))
    | GotCompany (Result Remote.Problem Api.Invoices.Company)
    | LevelChosen String
    | ShowAll
    | Ask
    | FeeMsg MoneyInput.Msg
    | Confirm
    | Cancel
    | ConfirmMsg ConfirmDialog.Msg
    | Sent (KlarApi.Reply Run)
    | DismissRun
    | LettersMsg Table.Msg


init : String -> Model
init seed =
    { list = (ServerList.init "reminders" []).state
    , filters = Filters "" "" ""
    , asked = Nothing
    , preselect = False
    , fee = MoneyInput.init "reminder-fee" Money.nok
    , company = Nothing
    , confirm = ConfirmDialog.init "reminder-dialog"
    , run = Nothing
    , letters = Table.init "reminder-letters"
    , keys = KlarApi.keys (seed ++ "-reminders")
    , openings = KlarApi.keys (seed ++ "-reminders")
    }


enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query start =
    let
        named =
            Kit.pairs query

        get name =
            named |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        numbers =
            String.split "," >> List.filterMap String.toInt >> List.map String.fromInt >> String.join ","

        level =
            if List.member (get "level") [ "1", "2", "3" ] then
                get "level"

            else
                ""

        wanted =
            { level = level, ids = numbers (get "ids"), customerId = numbers (get "customerId") }

        model =
            { start | filters = wanted, preselect = start.preselect || (wanted.ids /= "" && start.asked /= Just wanted) }

        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, effect ) =
            if List.isEmpty step.requests && Just wanted /= model.asked then
                follow model (ServerList.refresh model.list)

            else
                follow model step
    in
    ( next, Cmd.batch [ cmd, Ui.get "/api/company" Api.Invoices.companyDecoder GotCompany ], effect )


params : Filters -> List ( String, String )
params f =
    List.filter (\( _, value ) -> value /= "") [ ( "level", f.level ), ( "ids", f.ids ), ( "customerId", f.customerId ) ]


follow : Model -> ServerList.Step Int Candidate -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { path = "reminders/candidates"
                , route = Route.Reminders
                , params = params model.filters
                , decoder = Api.Reminders.candidateDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model
        | list = state
        , asked =
            if List.isEmpty step.requests then
                model.asked

            else
                Just model.filters
      }
    , cmd
    , effect
    )


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    let
                        ( next, cmd, effect ) =
                            follow model step
                    in
                    case ( model.preselect, result ) of
                        ( True, Ok answer ) ->
                            let
                                ticked =
                                    ServerList.mapTable (Table.setSelectedIds Ids.int (List.map .id answer.rows)) next.list
                            in
                            ( { next | list = ticked.state, preselect = False }, Cmd.batch [ cmd, Cmd.map ListMsg ticked.cmd ], effect )

                        _ ->
                            ( next, cmd, effect )

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        GotCompany (Ok company) ->
            ( { model
                | company = Just company
                , fee = MoneyInput.setValue (Just company.reminderFee) (MoneyInput.setLimits (feeAttributes settings (Just company)) model.fee)
              }
            , Cmd.none
            , NoEffect
            )

        GotCompany (Err failure) ->
            ( model, Cmd.none, Ui.unauthorized failure )

        LevelChosen level ->
            let
                filters =
                    model.filters
            in
            ( model, Cmd.none, GoTo (address { filters | level = level }) )

        ShowAll ->
            ( model, Cmd.none, GoTo (address (Filters "" "" "")) )

        Ask ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings

                ( dialog, cmd ) =
                    ConfirmDialog.open "reminder-send" (ConfirmDialog.clearFailure model.confirm)
            in
            ( { model | confirm = dialog, keys = keys, openings = openings }, Cmd.map ConfirmMsg cmd, NoEffect )

        Cancel ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeDialog model

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( dialog, cmd ) -> ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect ))

        FeeMsg inner ->
            MoneyInput.update inner model.fee |> (\( fee, cmd ) -> ( { model | fee = fee }, Cmd.map FeeMsg cmd, NoEffect ))

        Confirm ->
            case ( ConfirmDialog.isBusy model.confirm, MoneyInput.problem (feeAttributes settings model.company) model.fee, target model ) of
                ( False, Nothing, Just wanted ) ->
                    let
                        fee =
                            MoneyInput.value model.fee |> Maybe.map Money.toMinor |> Maybe.withDefault 0

                        ( keys, send ) =
                            Ui.write (Settings.locale settings)
                                { method = "POST", url = "/api/reminders/runs", body = Just (Encode.object (( "fee", Encode.int fee ) :: wanted.body)) }
                                Api.Reminders.runDecoder
                                Sent
                                model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, send, NoEffect )

                _ ->
                    ( { model | fee = MoneyInput.touch model.fee }, Cmd.none, NoEffect )

        Sent reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok run ->
                    let
                        ( closed, closeCmd, _ ) =
                            closeDialog { model | keys = keys, run = Just run }

                        cleared =
                            ServerList.mapTable Table.clearSelection closed.list

                        ( refreshed, listCmd, effect ) =
                            follow closed (ServerList.refresh cleared.state)
                    in
                    ( refreshed, Cmd.batch [ closeCmd, Cmd.map ListMsg cleared.cmd, listCmd ], effect )

                Err failure ->
                    ( { model | confirm = ConfirmDialog.setFailed failure model.confirm, keys = keys }, Cmd.none, Ui.unauthorized failure )

        DismissRun ->
            ( { model | run = Nothing }, Cmd.none, NoEffect )

        LettersMsg inner ->
            Table.update inner model.letters |> (\( table, cmd ) -> ( { model | letters = table }, Cmd.map LettersMsg cmd, NoEffect ))


closeDialog : Model -> ( Model, Cmd Msg, Effect )
closeDialog model =
    ConfirmDialog.close model.confirm |> (\( dialog, cmd ) -> ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, NoEffect ))


address : Filters -> String
address filters =
    Route.href Route.Reminders ++ Kit.query (params filters)


{-| What a run sends, and how many reminders that is.
-}
target : Model -> Maybe { body : List ( String, Encode.Value ), count : Int }
target model =
    case ServerList.target Ids.int model.list of
        Just (ServerList.Picked picked) ->
            Just { body = [ ( "ids", Encode.list Encode.int picked ) ], count = List.length picked }

        Just (ServerList.Matching { query, except }) ->
            let
                text =
                    (params model.filters ++ [ ( "q", String.trim query.search ) ])
                        |> List.filter (\( _, v ) -> v /= "")
                        |> List.map (\( n, v ) -> Url.Builder.string n v)
                        |> Url.Builder.toQuery
                        |> String.dropLeft 1
            in
            Just
                { body = [ ( "query", Encode.string text ), ( "except", Encode.list Encode.int except ) ]
                , count = Maybe.withDefault 0 (ServerList.total model.list) - List.length except
                }

        Nothing ->
            Nothing



-- VIEW


feeAttributes : Settings -> Maybe Api.Invoices.Company -> List (MoneyInput.Attribute Msg)
feeAttributes settings company =
    [ MoneyInput.label (R.feeEach (Settings.locale settings)), MoneyInput.required, MoneyInput.settings settings ]
        ++ (case company of
                Just c ->
                    [ MoneyInput.max c.reminderFeeMax ]

                Nothing ->
                    []
           )


columns : Settings -> List (Table.Column Candidate Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "number") (Lists.number locale) .number [ Table.width 115, Table.cell (\i -> ListKit.link settings (Route.InvoiceDetail i.id) i.number) ]
    , Table.text (Table.columnId "customer") (Lists.customer locale) .customerName [ Table.minWidth 170 ]
    , Table.text (Table.columnId "dueDate") (Lists.due locale) (.dueDate >> Ui.date settings) [ Table.width 130 ]
    , Table.int (Table.columnId "late") (R.daysLate locale) .daysLate [ Table.unsortable ]
    , Table.money (Table.columnId "outstanding") (Lists.outstanding locale) .outstanding []
    , Table.badge (Table.columnId "level") (R.nextLevel locale) (\i -> ( levelTone i.level, R.levelName locale i.level )) []
    , Table.text (Table.columnId "lastReminderAt")
        (R.lastReminder locale)
        (\i ->
            if i.lastReminder == "" then
                R.never locale

            else
                Ui.date settings i.lastReminder
        )
        [ Table.width 140 ]
    ]


levelTone : Int -> Theme.Tone
levelTone level =
    case level of
        1 ->
            Theme.Info

        2 ->
            Theme.Warning

        _ ->
            Theme.Danger


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame context
        { title = R.title locale, intro = R.intro locale, actions = [] }
        (Layout.stack [ Layout.gap 4 ]
            [ Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (R.notSent locale)
            , case model.run of
                Just run ->
                    viewRun settings run model

                Nothing ->
                    Html.text ""
            , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ SegmentedControl.view
                    [ SegmentedControl.id "reminder-level"
                    , SegmentedControl.label (R.nextLevel locale)
                    , SegmentedControl.options (SegmentedControl.option "" (R.allLevels locale) :: List.map (\n -> SegmentedControl.option (String.fromInt n) (R.levelShort locale n)) [ 1, 2, 3 ])
                    , SegmentedControl.selected model.filters.level
                    , SegmentedControl.onChange LevelChosen
                    , SegmentedControl.settings settings
                    ]
                , if model.filters.ids /= "" || model.filters.customerId /= "" then
                    Button.view [ Button.id "reminder-show-all", Button.onClick ShowAll, Button.settings settings ] (R.showAll locale)

                  else
                    Html.text ""
                ]
            , if model.filters.ids /= "" then
                Alert.view [ Alert.tone Theme.Info, Alert.id "reminder-picked", Alert.settings settings ] (R.pickedNote locale)

              else
                Html.text ""
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (R.title locale)
                 , Table.settings settings
                 , Table.columns (columns settings)
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.searchPlaceholder (Lists.search locale)
                 , Table.pageSizes [ 25, 50, 100 ]
                 , Table.emptyState [ EmptyState.title (R.empty locale) ]
                 ]
                    ++ (if Context.can context "reminder.send" then
                            [ Table.selectable
                            , Table.bulkActions
                                [ Button.view [ Button.small, Button.icon Icon.send, Button.id "reminder-send", Button.onClick Ask, Button.settings settings ] (R.send locale) ]
                            ]

                        else
                            []
                       )
                )
                model.list
            ]
        )


viewRun : Settings -> Run -> Model -> Html Msg
viewRun settings run model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Alert.view
            [ Alert.tone Theme.Success
            , Alert.id "reminder-result"
            , Alert.title (R.sentTitle locale run.count (Ui.money settings run.totalFee))
            , Alert.onDismiss DismissRun
            , Alert.settings settings
            ]
            (R.skipped locale run.skipped)
        , Card.view [ Card.title (R.resultTitle locale), Card.headingLevel 2, Card.id "reminder-letters-card" ]
            [ Table.view LettersMsg
                [ Table.ariaLabel (R.resultTitle locale)
                , Table.settings settings
                , Table.columns
                    [ Table.text (Table.columnId "number") (Lists.number locale) .invoiceNumber [ Table.width 130 ]
                    , Table.text (Table.columnId "customer") (Lists.customer locale) .customerName [ Table.minWidth 200 ]
                    , Table.text (Table.columnId "level") (R.level locale) (.level >> R.levelName locale) [ Table.minWidth 160 ]
                    , Table.money (Table.columnId "outstanding") (R.toPay locale) .outstanding []
                    , Table.text (Table.columnId "print") (R.printLetter locale) (\_ -> R.printLetter locale) [ Table.unsortable, Table.minWidth 140, Table.cell (\r -> printLink settings r.id r.invoiceNumber) ]
                    ]
                , Table.rowId Ids.int .id
                , Table.remote (Remote.Loaded run.items)
                ]
                model.letters
            ]
        ]


printLink : Settings -> Int -> String -> Html msg
printLink settings id number =
    let
        label =
            R.printLetter (Settings.locale settings)
    in
    Button.view
        [ Button.small
        , Button.icon Icon.receipt
        , Button.id ("reminder-print-" ++ String.fromInt id)
        , Button.href (Link.internal (Route.href (Route.PrintReminder id)))
        , Button.newTab
        , Button.ariaLabel (label ++ " " ++ number)
        , Button.settings settings
        ]
        label


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        count =
            target model |> Maybe.map .count |> Maybe.withDefault 0

        fees =
            MoneyInput.value model.fee |> Maybe.andThen (Money.multiply count >> Result.toMaybe) |> Maybe.withDefault (Money.zero Money.nok)
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (R.confirmBody locale (Ui.money settings fees))
        , ConfirmDialog.body [ MoneyInput.view FeeMsg (feeAttributes settings model.company) model.fee ]
        , ConfirmDialog.confirmLabel (R.confirm locale)
        , ConfirmDialog.cancelLabel (Copy.cancel locale)
        , ConfirmDialog.onConfirm Confirm
        , ConfirmDialog.onCancel Cancel
        , ConfirmDialog.settings settings
        ]
        model.confirm
        (R.confirmTitle locale count)
    ]
