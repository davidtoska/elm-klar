module Page.PendingChanges exposing (Model, Msg, forget, init, load, reload, update, view)

{-| What waits for approval for one employee, on the record and beside the bank account in
the edit form (S27). The server lists only what the viewer may see; with nothing there is
no card. Whoever sent it can withdraw it.
-}

import Api
import Api.Change as Change exposing (Request)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Ui
import Ui.Change


type alias Model =
    { items : Remote (List Request), busy : Maybe Int, notice : Maybe ( Theme.Tone, String ), keys : KlarApi.Keys }


type Msg
    = Got (Result Remote.Problem (List Request))
    | Retry
    | Withdraw Int
    | Withdrawn (KlarApi.Reply ())
    | DismissNotice
    | NoOp


init : Context -> Model
init ctx =
    { items = Remote.Loading, busy = Nothing, notice = Nothing, keys = Context.keys ctx "pending" }


{-| Something was decided elsewhere: ask again and keep what is shown.
-}
forget : Model -> Model
forget model =
    { model | items = Remote.refresh model.items }


load : Context -> Int -> Cmd Msg
load ctx employee =
    Api.get (Ui.lang ctx) (Change.forEmployee employee) Change.listDecoder Got


reload : Context -> Int -> Model -> ( Model, Cmd Msg )
reload ctx employee model =
    ( forget model, load ctx employee )


update : Context -> Int -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx employee msg model =
    case msg of
        Got result ->
            ( { model | items = Remote.settle model.items result }, Cmd.none, Ui.expired result )

        Retry ->
            ( { model | items = Remote.Loading }, load ctx employee, False )

        Withdraw id ->
            if model.busy /= Nothing then
                ( model, Cmd.none, False )

            else
                let
                    -- a proposal that is withdrawn never comes back; a new one has another id
                    ( keys, cmd ) =
                        Api.write (Ui.lang ctx)
                            { method = "POST", url = "/api/change-requests/" ++ String.fromInt id ++ "/cancel", body = Just (E.object []) }
                            (D.succeed ())
                            Withdrawn
                            model.keys
                in
                ( { model | busy = Just id, keys = keys, notice = Nothing }, cmd, False )

        Withdrawn reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            ( { model
                | busy = Nothing
                , keys = keys
                , notice =
                    case result of
                        Err failure ->
                            Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure )

                        Ok () ->
                            Just ( Theme.Success, Ui.pick ctx "Endringen er trukket tilbake." "The change is withdrawn." )
                , items = Remote.refresh model.items
              }
            , Cmd.batch [ load ctx employee, Klar.focus "pending-said" NoOp ]
            , Ui.expired result
            )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        NoOp ->
            ( model, Cmd.none, False )


{-| One card for each request of the kinds wanted.
-}
view : Context -> List String -> Model -> List (Html Msg)
view ctx kinds model =
    let
        notice =
            case model.notice of
                Just ( tone, text ) ->
                    [ Ui.landing "pending-said" [ Alert.view [ Alert.tone tone, Alert.id "pending-notice", Alert.polite, Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text ] ]

                Nothing ->
                    []
    in
    notice
        ++ (case model.items of
                Remote.Loading ->
                    []

                Remote.Failed _ ->
                    RemoteView.view [ RemoteView.id "pending-changes", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.items (\_ -> [])

                _ ->
                    Remote.toMaybe model.items
                        |> Maybe.withDefault []
                        |> List.filter (\r -> List.member r.kind kinds)
                        |> List.map (card ctx model)
           )


card : Context -> Model -> Request -> Html Msg
card ctx model r =
    let
        t =
            Ui.pick ctx
    in
    Card.view
        [ Card.title
            (if r.kind == "bank" then
                t "Ny bankkonto venter på godkjenning fra Lønn" "New bank account: pending approval by Payroll"

             else
                t "Foreslått endring venter på godkjenning" "Proposed change: pending approval"
            )
        , Card.id ("pending-" ++ r.kind)
        ]
        [ Layout.stack [ Layout.gap 4 ]
            (Ui.Change.facts ctx r
                ++ (if r.canCancel then
                        [ Layout.row []
                            [ Button.view
                                [ Button.secondary
                                , Button.small
                                , Button.id ("withdraw-" ++ r.kind)
                                , Button.loading (model.busy == Just r.id)
                                , Button.onClick (Withdraw r.id)
                                , Button.settings ctx.settings
                                ]
                                (t "Trekk tilbake" "Withdraw")
                            ]
                        ]

                    else
                        []
                   )
            )
        ]
