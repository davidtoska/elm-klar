module Page.Return exposing (Config, Model, Msg, Out(..), init, isDirty, update, view)

{-| Screen 48, one return (H31): how far it has come, the lines with what was decided about each, what
it is worth, and its credit note. "Inspect" opens the form per line on the page; the other decisions
are the server's actions.
-}

import Api exposing (Failure)
import Api.Quality exposing (Line, Return)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy.Quality as T
import Date.Text
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Customer
import Page.InspectForm as InspectForm
import Route
import Ui


type alias Model =
    { inspect : Maybe InspectForm.Model, opened : Int, decided : Bool }


type Msg
    = Inspect String Return
    | InspectMsg InspectForm.Msg
    | NoOp


type Out
    = Stay
    | Reload
    | SignedOut Failure


init : Model
init =
    { inspect = Nothing, opened = 0, decided = False }


isDirty : Model -> Bool
isDirty model =
    model.inspect |> Maybe.map InspectForm.isDirty |> Maybe.withDefault False


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Inspect key return ->
            ( { inspect = Just (InspectForm.init ctx.locale (key ++ "-" ++ String.fromInt model.opened) return), opened = model.opened + 1, decided = False }, Cmd.none, Stay )

        InspectMsg inner ->
            case model.inspect of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just form ->
                    let
                        ( next, cmd, exit ) =
                            InspectForm.update ctx scope inner form

                        with inspect out =
                            ( { model | inspect = inspect }, Cmd.map InspectMsg cmd, out )

                        -- The form is gone, and the focus with it: it goes to what came in its place.
                        closed decided id out =
                            ( { model | inspect = Nothing, decided = decided }, Cmd.batch [ Cmd.map InspectMsg cmd, Klar.focus id NoOp ], out )
                    in
                    case exit of
                        InspectForm.Stay ->
                            with (Just next) Stay

                        InspectForm.Done ->
                            closed True "return-decided" Reload

                        InspectForm.Cancelled ->
                            closed False "action-set-dispositions" Stay

                        InspectForm.Unauthenticated failure ->
                            with (Just next) (SignedOut failure)

        NoOp ->
            ( model, Cmd.none, Stay )


type alias Config msg =
    { toMsg : Msg -> msg, command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool }


view : Context -> Config msg -> Model -> Remote Return -> Html msg
view ctx config model remote =
    let
        return =
            Remote.toMaybe remote

        buttons r =
            if model.inspect /= Nothing then
                []

            else
                -- "inspect" is the older action with one decision for all lines; the form replaces it.
                r.actions |> List.filter (\a -> a.id /= "inspect") |> List.indexedMap (actionButton ctx config r)
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (return |> Maybe.map .title |> Maybe.withDefault (T.loading ctx.locale))
            , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "returns"), label = T.returns ctx.locale }
            , PageHeader.actions (return |> Maybe.map buttons |> Maybe.withDefault [])
            ]
        , config.editor
        , if model.decided then
            Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "return-decided", Alert.settings ctx.settings ] (T.decided ctx.locale)

          else
            Html.text ""
        , model.inspect |> Maybe.map (InspectForm.view ctx (InspectMsg >> config.toMsg)) |> Maybe.withDefault (Html.text "")
        , Layout.stack [] (RemoteView.view [ RemoteView.id "return-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config))
        ]


actionButton : Context -> Config msg -> Return -> Int -> Action -> Html msg
actionButton ctx config return index action =
    Button.view
        [ if index == 0 then
            Button.primary

          else
            Button.secondary
        , Button.id ("action-" ++ action.id)
        , Button.disabled config.blocked
        , Button.onClick
            (if action.id == "set-dispositions" then
                config.toMsg (Inspect (ctx.keySeed ++ "-inspect-" ++ return.id) return)

             else
                config.command (Command.OpenAction action)
            )
        , Button.settings ctx.settings
        ]
        action.label


body : Context -> Config msg -> Return -> List (Html msg)
body ctx config return =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    [ progress ctx return
    , Card.view [ Card.title (T.goods locale), Card.id "return-lines" ]
        [ Table.view (\_ -> config.toMsg NoOp)
            [ Table.ariaLabel (T.goods locale)
            , Table.rowId Ids.string .id
            , Table.rowLabel .title
            , Table.remote (Remote.Loaded return.lines)
            , Table.columns
                ([ Table.custom (Table.columnId "title") (T.product locale) (product ctx) [ Table.minWidth 200 ]
                 , Table.int (Table.columnId "quantity") (T.quantity locale) .quantity [ Table.alignRight, Table.width 90 ]
                 , Table.text (Table.columnId "cause") (T.reason locale) (.cause >> T.cause locale) [ Table.width 130 ]
                 , Table.text (Table.columnId "decision") (T.goodsDecision locale) (T.decision locale) [ Table.minWidth 200 ]
                 ]
                    ++ (if List.any (\l -> l.batch /= "") return.lines then
                            [ Table.custom (Table.columnId "batch") (T.batch locale) (\l -> link ctx "stock" l.batch l.batchTitle) [ Table.width 140 ] ]

                        else
                            []
                       )
                )
            , Table.sortableColumns []
            , Table.unpaged
            , Table.settings settings
            ]
            (Table.init "return-lines-table")
        ]
    , Layout.grid [ Layout.minColumn 320, Layout.gap 6 ] [ facts ctx return, said ctx return ]
    , if List.isEmpty return.history then
        Html.text ""

      else
        Card.view [ Card.id "return-history" ] [ Page.Customer.historyPanel ctx (T.history locale) return.history ]
    ]


progress : Context -> Return -> Html msg
progress ctx return =
    let
        states =
            [ "requested", "authorized", "received", "inspected", "resolved" ]

        at =
            List.indexedMap Tuple.pair states |> List.filter (\( _, s ) -> s == return.status) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0
    in
    if return.status == "rejected" then
        Layout.row [] [ Badge.status (Ui.statusTone return.status) (T.stateName ctx.locale return.status) ]

    else
        Stepper.view
            [ Stepper.current
                (if return.status == "resolved" then
                    5

                 else
                    at
                )
            , Stepper.ariaLabel (T.steps ctx.locale)
            , Stepper.settings ctx.settings
            ]
            (List.map (T.stateName ctx.locale >> Stepper.step) states)


facts : Context -> Return -> Html msg
facts ctx return =
    let
        locale =
            ctx.locale

        rows =
            List.concat
                [ if return.orderNumber == "" then
                    []

                  else
                    [ DescriptionList.html (T.order locale) (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forPerson ctx.user.actor.role ctx.user.actor.org "orders" return.order))) return.orderNumber) ]
                , [ DescriptionList.text (T.customer locale) return.party
                  , DescriptionList.text (T.requested locale) (Date.Text.short locale return.requestedAt)
                  ]
                , textRow (T.warehouse locale) return.warehouse
                , case return.amount of
                    Just amount ->
                        [ DescriptionList.text (T.worth locale) (Money.toString locale amount) ]

                    Nothing ->
                        []
                , if ctx.can "finance.read" && return.order /= "" then
                    [ if return.invoice == "" then
                        DescriptionList.text (T.invoice locale) (T.noInvoice locale)

                      else
                        DescriptionList.html (T.invoice locale) (link ctx "invoices" return.invoice return.invoiceNumber)
                    ]

                  else
                    []
                , case return.credit of
                    Just credit ->
                        [ DescriptionList.html (T.creditNote locale)
                            (Layout.row [ Layout.gap 2, Layout.wrap ]
                                [ link ctx "credits" credit.id credit.number
                                , Html.text (Money.toString locale credit.amount)
                                , Badge.status (Ui.statusTone credit.status) (T.stateName locale credit.status)
                                ]
                            )
                        ]

                    Nothing ->
                        []
                ]
    in
    Card.view [ Card.title (T.facts locale), Card.id "return-facts" ] [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ] rows ]


textRow : String -> String -> List (DescriptionList.Item msg)
textRow label value =
    if value == "" then
        []

    else
        [ DescriptionList.text label value ]


said : Context -> Return -> Html msg
said ctx return =
    let
        locale =
            ctx.locale
    in
    case List.concat [ textRow (T.notes locale) return.notes, textRow (T.authorization locale) return.authorization, textRow (T.received locale) return.received, textRow (T.inspection locale) return.inspection, textRow (T.rejection locale) return.rejection ] of
        [] ->
            Html.text ""

        rows ->
            Card.view [ Card.title (T.said locale), Card.id "return-said" ] [ DescriptionList.view [ DescriptionList.settings ctx.settings ] rows ]


product : Context -> Line -> Html msg
product ctx line =
    if ctx.user.actor.role == "customer" then
        Html.text line.title

    else
        link ctx "products" line.product (line.sku ++ " · " ++ line.title)


link : Context -> String -> String -> String -> Html msg
link ctx kind id label =
    if id == "" then
        Html.text label

    else
        Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord ctx.user.actor.org kind id))) label
