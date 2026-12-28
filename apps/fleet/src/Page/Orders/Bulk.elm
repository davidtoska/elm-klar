module Page.Orders.Bulk exposing (Model, Msg(..), buttons, envFor, init, notice, overlays, update)

{-| The bulk actions of the orders list: set the due date, set the priority, put on hold, cancel.
The selection is read from the list with `ServerList.target`, so it can be the rows picked or
everything that matches. Each action asks first (`ConfirmDialog`: the count, what happens, a
typed count above 50), sends one `POST /api/orders/bulk` and shows what changed and what was
skipped, with the reason of each.
-}

import Api
import Context exposing (Context)
import Copy
import Copy.Bulk as Words
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Orders.Action as Action exposing (Action(..))
import StatusRule
import Ui
import Ui.Refused as Refused


type alias Pending =
    { action : Action, target : ServerList.Target Int, count : Int }


type alias Skip =
    { id : Int, number : String, reason : String }


type alias Outcome =
    { action : Action, changed : Int, skipped : List Skip }


type alias Model =
    { dialog : ConfirmDialog.State
    , pending : Maybe Pending
    , dueOn : DatePicker.State
    , priority : Select.State String
    , openings : KlarApi.Keys
    , keys : KlarApi.Keys
    , outcome : Maybe Outcome
    , fields : Dict String String
    }


type Msg
    = Ask Action
    | DialogMsg ConfirmDialog.Msg
    | CancelDialog
    | Confirm
    | Done Action (KlarApi.Reply Outcome)
    | DueOnMsg DatePicker.Msg
    | PriorityMsg (Select.Msg String)
    | Dismiss
    | Focused


{-| What the module needs from Main: the context, and the list whose selection is the target.
-}
type alias Env =
    { context : Context, list : ServerList.State Int Api.Order, total : Int }


envFor : Context -> ServerList.State Int Api.Order -> Env
envFor context list =
    { context = context, list = list, total = ServerList.total list |> Maybe.withDefault 0 }


{-| The seed is of the keys of its writes.
-}
init : String -> Model
init seed =
    { dialog = ConfirmDialog.init "orders-bulk-dialog"
    , pending = Nothing
    , dueOn = DatePicker.init "orders-bulk-day"
    , priority = Select.init "orders-bulk-priority"
    , openings = KlarApi.keys seed
    , keys = KlarApi.keys seed
    , outcome = Nothing
    , fields = Dict.empty
    }


{-| The answer to the list: `True` when the list should clear its selection and ask again.
-}
update : Env -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update env msg model =
    case msg of
        Ask action ->
            case ServerList.target Ids.int env.list of
                Nothing ->
                    ( model, Cmd.none, False )

                Just target ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.open (openerId action) model.dialog

                        -- the same orders may be put on hold, released and put on hold again
                        ( openings, keys ) =
                            KlarApi.newKeys model.openings
                    in
                    ( { model
                        | openings = openings
                        , keys = keys
                        , dialog = dialog
                        , pending = Just { action = action, target = target, count = countOf env target }
                        , fields = Dict.empty
                        , outcome = Nothing
                      }
                    , Cmd.map DialogMsg cmd
                    , False
                    )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, False )

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, False )

            else
                closed model

        DueOnMsg inner ->
            DatePicker.update inner model.dueOn |> (\( s, cmd ) -> ( { model | dueOn = s, fields = Refused.settled DatePicker.value model.dueOn s [ "value" ] model.fields }, Cmd.map DueOnMsg cmd, False ))

        PriorityMsg inner ->
            Select.update inner model.priority |> (\( s, cmd ) -> ( { model | priority = s, fields = Refused.settled Select.value model.priority s [ "value" ] model.fields }, Cmd.map PriorityMsg cmd, False ))

        Focused ->
            ( model, Cmd.none, False )

        Dismiss ->
            ( { model | outcome = Nothing }, Klar.focus "orders-search" Focused, False )

        Confirm ->
            case model.pending of
                Just pending ->
                    if ConfirmDialog.isBusy model.dialog then
                        ( model, Cmd.none, False )

                    else
                        send env pending model

                Nothing ->
                    ( model, Cmd.none, False )

        Done action reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                answered =
                    { model | keys = keys }
            in
            case result of
                Ok outcome ->
                    let
                        ( next, cmd, _ ) =
                            closed answered
                    in
                    ( { next | outcome = Just { outcome | action = action } }, cmd, True )

                Err failure ->
                    ( { answered
                        | dialog = ConfirmDialog.setFailed failure answered.dialog
                        , fields = KlarApi.fields failure
                      }
                    , Refused.focus
                        [ ( "value"
                          , if action == SetDueOn then
                                "orders-bulk-day"

                            else
                                "orders-bulk-priority"
                          )
                        ]
                        Focused
                        failure
                    , False
                    )


closed : Model -> ( Model, Cmd Msg, Bool )
closed model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, pending = Nothing }, Cmd.map DialogMsg cmd, False )


countOf : Env -> ServerList.Target Int -> Int
countOf env target =
    case target of
        ServerList.Picked ids ->
            List.length ids

        ServerList.Matching { except } ->
            max 0 (env.total - List.length except)


openerId : Action -> String
openerId action =
    "bulk-" ++ Action.verb action


{-| The body: the target as the server reads it, the action, and its value.
-}
send : Env -> Pending -> Model -> ( Model, Cmd Msg, Bool )
send env pending model =
    let
        value =
            case pending.action of
                SetDueOn ->
                    DatePicker.value model.dueOn |> Maybe.map Date.toIso |> Maybe.withDefault ""

                SetPriority ->
                    Select.value model.priority |> Maybe.withDefault ""

                _ ->
                    ""

        body =
            E.object
                [ ( "target", encodeTarget env pending.target )
                , ( "action", E.string (Action.verb pending.action) )
                , ( "value", E.string value )
                ]

        ( keys, cmd ) =
            Api.write env.context.locale { method = "POST", url = "/api/orders/bulk", body = Just body } outcomeDecoder (Done pending.action) model.keys
    in
    ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, False )


encodeTarget : Env -> ServerList.Target Int -> E.Value
encodeTarget env target =
    case target of
        ServerList.Picked ids ->
            E.object [ ( "ids", E.list E.int ids ) ]

        ServerList.Matching { query, rule, except } ->
            E.object
                [ ( "filter"
                  , E.object
                        (List.map (\( name, text ) -> ( name, E.string text ))
                            (searchParam query ++ ServerList.params env.list ++ StatusRule.params rule)
                        )
                  )
                , ( "except", E.list E.int except )
                ]


searchParam : Table.Query -> List ( String, String )
searchParam query =
    if String.isEmpty (String.trim query.search) then
        []

    else
        [ ( "q", String.trim query.search ) ]


outcomeDecoder : D.Decoder Outcome
outcomeDecoder =
    D.map2 (\changed skipped -> { action = Hold, changed = changed, skipped = skipped })
        (D.field "changed" D.int)
        (D.field "skipped" (D.list (D.map3 Skip (D.field "id" D.int) (D.field "number" D.string) (D.field "reason" D.string))))



-- VIEW


{-| The buttons in the table's bulk bar.
-}
buttons : Context -> Bool -> (Msg -> msg) -> List (Html msg)
buttons ctx canCancel toMsg =
    Action.all
        |> List.filter (\action -> action /= Cancel || canCancel)
        |> List.map
            (\action ->
                Button.view
                    [ Button.small
                    , Button.secondary
                    , Button.id ("bulk-" ++ Action.verb action)
                    , if action == Cancel then
                        Button.icon Icon.ban

                      else
                        Button.icon Icon.edit
                    , Button.onClick (toMsg (Ask action))
                    , Button.settings ctx.settings
                    ]
                    (Words.actionLabel ctx.locale action)
            )


{-| What the last bulk action did, until the person dismisses it.
-}
notice : Context -> (Msg -> msg) -> Model -> Html msg
notice ctx toMsg model =
    case model.outcome of
        Nothing ->
            Layout.stack [] []

        Just outcome ->
            Alert.viewWith
                [ Alert.id "orders-bulk-result"
                , Alert.tone
                    (if List.isEmpty outcome.skipped then
                        Theme.Success

                     else
                        Theme.Warning
                    )
                , Alert.title (Words.resultSummary ctx.locale outcome.action outcome.changed (List.length outcome.skipped))
                , Alert.onDismiss (toMsg Dismiss)
                , Alert.polite
                ]
                [ Layout.stack [ Layout.gap 1 ]
                    (List.map (\skip -> Text.caption (Words.skippedLine ctx.locale skip.number skip.reason)) (List.take 20 outcome.skipped)
                        ++ (if List.length outcome.skipped > 20 then
                                [ Text.caption ("+" ++ String.fromInt (List.length outcome.skipped - 20)) ]

                            else
                                []
                           )
                    )
                ]


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    case model.pending of
        Nothing ->
            [ ConfirmDialog.view DialogMsg [ ConfirmDialog.onCancel CancelDialog, ConfirmDialog.settings ctx.settings ] model.dialog "" ]

        Just { action, count } ->
            [ ConfirmDialog.view DialogMsg
                ([ ConfirmDialog.message (Words.message ctx.locale action count)
                 , ConfirmDialog.consequences (Words.consequences ctx.locale action count)
                 , ConfirmDialog.confirmLabel (Words.confirmLabel ctx.locale action)
                 , ConfirmDialog.confirmDisabled (not (ready model action))
                 , ConfirmDialog.onConfirm Confirm
                 , ConfirmDialog.onCancel CancelDialog
                 , ConfirmDialog.settings ctx.settings
                 ]
                    ++ (if action == Cancel then
                            [ ConfirmDialog.tone Theme.Danger ]

                        else
                            []
                       )
                    ++ (if count > 50 then
                            [ ConfirmDialog.typeToConfirm (String.fromInt count) ]

                        else
                            []
                       )
                    ++ dialogBody ctx model action
                )
                model.dialog
                (Words.title ctx.locale action)
            ]


ready : Model -> Action -> Bool
ready model action =
    case action of
        SetDueOn ->
            DatePicker.value model.dueOn /= Nothing

        SetPriority ->
            Select.value model.priority /= Nothing

        _ ->
            True


dialogBody : Context -> Model -> Action -> List (ConfirmDialog.Attribute Msg)
dialogBody ctx model action =
    case action of
        SetDueOn ->
            [ ConfirmDialog.body
                [ DatePicker.view DueOnMsg
                    [ DatePicker.label (Words.actionLabel ctx.locale SetDueOn)
                    , DatePicker.required
                    , DatePicker.min (Date.fromPosix (Settings.zone ctx.settings) ctx.now)
                    , DatePicker.settings ctx.settings
                    , DatePicker.errorMaybe (Dict.get "value" model.fields)
                    ]
                    model.dueOn
                ]
            ]

        SetPriority ->
            [ ConfirmDialog.body
                [ Select.view PriorityMsg
                    [ Select.label (Words.priorityLabel ctx.locale)
                    , Select.required
                    , Select.options (List.map (\p -> Select.option p (Copy.priority ctx.locale p)) [ "normal", "express", "critical" ])
                    , Select.errorMaybe (Dict.get "value" model.fields)
                    , Select.settings ctx.settings
                    ]
                    model.priority
                ]
            ]

        _ ->
            []
