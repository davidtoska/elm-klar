module Page.Matching exposing (Model, Msg, Out(..), decided, enter, init, target, update, view)

{-| Screen 23, Invoice matching (H20): the supplier invoices still to match as a work queue, and
beside it the purchase, the receipts and the invoice compared per line with the server's decisions.
After a decision the queue goes on to the next invoice and the focus to its first decision.
-}

import Api exposing (Failure)
import Api.Finance exposing (Invoice, QueueItem)
import Context exposing (Context)
import Copy.Finance as F
import Copy.Invoice as I
import Date.Text
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Page.InvoiceParts as Parts
import Route


type alias Model =
    { items : Remote (List QueueItem)
    , queue : WorkQueue.State
    , invoice : Remote Invoice
    , focusNext : Bool
    , held : Bool
    }


type Msg
    = QueueMsg WorkQueue.Msg
    | GotItems (Result Failure (List QueueItem))
    | GotInvoice String (Result Failure Invoice)
    | Focused


{-| `CloseForm`: another invoice is chosen, so an untouched form of the last one is closed.
-}
type Out
    = Stay
    | CloseForm
    | SignedOut Failure


type alias Scope =
    String -> String


init : Model
init =
    { items = Remote.NotAsked, queue = WorkQueue.init "matching-queue", invoice = Remote.NotAsked, focusNext = False, held = False }


enter : Scope -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | items = Remote.refresh model.items }
    , Api.get (scope Api.Finance.queuePath) Api.Finance.queueDecoder GotItems
    )


selected : Model -> Maybe String
selected model =
    WorkQueue.selected Ids.string model.queue


{-| The invoice a decision is about: its id and the revision the person sees.
-}
target : Model -> Maybe ( String, Int )
target model =
    Remote.toMaybe model.invoice
        |> Maybe.andThen
            (\invoice ->
                if Just invoice.id == selected model then
                    Just ( invoice.id, invoice.revision )

                else
                    Nothing
            )


{-| `locked`: a form with input is open, so the selection stays where it is.
-}
update : Bool -> Scope -> Msg -> Model -> ( Model, Cmd Msg, Out )
update locked scope msg model =
    case msg of
        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                next =
                    { model | queue = queue, held = False }
            in
            if selected next == selected model then
                ( { next | held = model.held }, Cmd.map QueueMsg cmd, Stay )

            else if locked then
                ( { model | held = True }, Cmd.none, Stay )

            else
                let
                    ( loading, load ) =
                        fetch scope next
                in
                ( loading, Cmd.batch [ Cmd.map QueueMsg cmd, load ], CloseForm )

        GotItems (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | items = Remote.settle model.items (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        GotItems (Ok items) ->
            let
                loaded =
                    { model | items = Remote.Loaded items }

                chosen =
                    case selected model of
                        Just _ ->
                            loaded

                        Nothing ->
                            { loaded | queue = WorkQueue.setSelected Ids.string (List.head items |> Maybe.map .id) loaded.queue }

                ( next, cmd ) =
                    fetch scope chosen
            in
            ( next, cmd, Stay )

        GotInvoice id result ->
            if Just id /= selected model then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, SignedOut failure )

                        else
                            ( { model | invoice = Remote.settle model.invoice (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

                    Ok invoice ->
                        ( { model | invoice = Remote.Loaded invoice, focusNext = False }
                        , case ( model.focusNext, List.head invoice.actions ) of
                            ( True, Just action ) ->
                                Klar.focus ("action-" ++ action.id) Focused

                            _ ->
                                Cmd.none
                        , Stay
                        )

        Focused ->
            ( model, Cmd.none, Stay )


fetch : Scope -> Model -> ( Model, Cmd Msg )
fetch scope model =
    case selected model of
        Nothing ->
            ( { model | invoice = Remote.NotAsked }, Cmd.none )

        Just id ->
            ( { model
                | invoice =
                    if (Remote.toMaybe model.invoice |> Maybe.map .id) == Just id then
                        Remote.refresh model.invoice

                    else
                        Remote.Loading
              }
            , Api.get (scope ("invoices/" ++ id)) Api.Finance.invoiceDecoder (GotInvoice id)
            )


{-| A decision on the selected invoice is saved: the next one of the list is selected (the one
before it after the last), and both the list and the invoice are asked for again.
-}
decided : Scope -> Model -> ( Model, Cmd Msg )
decided scope model =
    let
        ids =
            Remote.toMaybe model.items |> Maybe.withDefault [] |> List.map .id

        after list =
            case list of
                first :: rest ->
                    if Just first == selected model then
                        List.head rest

                    else
                        after rest

                [] ->
                    Nothing

        next =
            case after ids of
                Just id ->
                    Just id

                Nothing ->
                    List.filter (\id -> Just id /= selected model) ids |> List.head

        moved =
            { model | queue = WorkQueue.setSelected Ids.string next model.queue, focusNext = True }

        ( listed, listCmd ) =
            enter scope moved

        ( loading, loadCmd ) =
            fetch scope listed
    in
    ( loading, Cmd.batch [ listCmd, loadCmd ] )


view : Context -> (Msg -> msg) -> Parts.Config msg -> Model -> Html msg
view ctx toMsg config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (I.matching locale), PageHeader.subtitle (I.matchingIntro locale) ]
        , if Remote.toMaybe model.items == Just [] then
            Alert.view [ Alert.tone Theme.Success, Alert.id "matching-empty", Alert.settings ctx.settings ] (I.queueEmpty locale)

          else
            WorkQueue.view (QueueMsg >> toMsg)
                [ WorkQueue.searchable
                , WorkQueue.settings ctx.settings
                , WorkQueue.onRetry config.refresh
                , WorkQueue.meta
                    (\item ->
                        [ { text = Money.toString locale item.amount, tone = Nothing }
                        , { text = F.stateName locale item.status
                          , tone =
                                Just
                                    (if item.status == "disputed" then
                                        Theme.Danger

                                     else
                                        Theme.Info
                                    )
                          }
                        ]
                            ++ (if item.duplicate then
                                    [ { text = I.duplicate locale, tone = Just Theme.Warning } ]

                                else if item.variance /= "" then
                                    [ { text = I.varianceKind locale item.variance, tone = Just Theme.Warning } ]

                                else
                                    []
                               )
                    )
                ]
                { label = I.queueLabel locale
                , items = model.items
                , ids = Ids.string
                , id = .id
                , title = .number
                , summary = \item -> item.party ++ " · " ++ I.due locale ++ " " ++ Date.Text.short locale item.due
                , detail = \_ -> detail ctx config model
                }
                model.queue
        ]


detail : Context -> Parts.Config msg -> Model -> Html msg
detail ctx config model =
    Layout.stack [ Layout.gap 4 ]
        [ if model.held then
            Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "matching-held", Alert.settings ctx.settings ] (I.formOpen ctx.locale)

          else
            Html.text ""
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "matching-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ]
                model.invoice
                (\invoice ->
                    [ Layout.stack [ Layout.gap 4 ]
                        ([ Text.heading (Parts.title ctx invoice ++ " · " ++ invoice.partyTitle)
                         , Layout.row [ Layout.gap 2, Layout.wrap ]
                            (Parts.actions ctx config invoice
                                ++ [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org "invoices" invoice.id))) (I.openInvoice ctx.locale) ]
                            )
                         , config.editor
                         ]
                            ++ (invoice.match |> Maybe.map (Parts.matchPanel ctx config invoice) |> Maybe.withDefault [])
                        )
                    ]
                )
            )
        ]
