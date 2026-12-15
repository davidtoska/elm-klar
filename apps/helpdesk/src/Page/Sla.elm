module Page.Sla exposing (Msg, Out(..), State, init, open, update, view)

{-| SLA policies (team lead): minutes to first response and to resolution per priority.
All four are saved together. Server errors are keyed `<priority>.firstResponseMinutes` and
`<priority>.resolutionMinutes` and shown beside the field.
-}

import Api
import Api.Session as Api
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type Out
    = Stay
    | Expired


type alias Row =
    { priority : String, first : String, resolution : String }


type alias State =
    { policies : Remote (List Row)
    , rows : List Row
    , errors : Dict String String
    , message : Maybe String
    , pending : Bool
    , notice : Maybe String
    , key : Maybe String
    , writes : Int
    }


type Msg
    = Got (Result Api.Failure (List Row))
    | Retry
    | First String String
    | Resolution String String
    | Save
    | Saved (Result Api.Failure (List Row))
    | DismissNotice


init : State
init =
    { policies = Remote.NotAsked, rows = [], errors = Dict.empty, message = Nothing, pending = False, notice = Nothing, key = Nothing, writes = 0 }


decoder : D.Decoder (List Row)
decoder =
    D.field "items"
        (D.list
            (D.map3 Row
                (D.field "priority" D.string)
                (D.field "firstResponseMinutes" D.int |> D.map String.fromInt)
                (D.field "resolutionMinutes" D.int |> D.map String.fromInt)
            )
        )


open : Settings -> State -> ( State, Cmd Msg, Out )
open settings state =
    ( { state | policies = Remote.refresh state.policies, notice = Nothing, errors = Dict.empty, message = Nothing }, load settings, Stay )


load : Settings -> Cmd Msg
load settings =
    Api.get (Settings.locale settings) "/api/sla" decoder Got


update : Settings -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update settings seed msg state =
    let
        l =
            Settings.locale settings
    in
    case msg of
        Got (Ok rows) ->
            ( { state | policies = Remote.settle state.policies (Ok rows), rows = rows }, Cmd.none, Stay )

        Got (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | policies = Remote.settle state.policies (Err error.problem) }, Cmd.none, Stay )

        Retry ->
            ( { state | policies = Remote.refresh state.policies }, load settings, Stay )

        First priority value ->
            ( change priority (\r -> { r | first = value }) (priority ++ ".firstResponseMinutes") state, Cmd.none, Stay )

        Resolution priority value ->
            ( change priority (\r -> { r | resolution = value }) (priority ++ ".resolutionMinutes") state, Cmd.none, Stay )

        Save ->
            if state.pending then
                ( state, Cmd.none, Stay )

            else
                let
                    writes =
                        if state.key == Nothing then
                            state.writes + 1

                        else
                            state.writes

                    key =
                        state.key |> Maybe.withDefault (seed ++ "-s" ++ String.fromInt writes)

                    minutes text =
                        String.toInt (String.trim text) |> Maybe.withDefault 0

                    body =
                        E.object
                            [ ( "items"
                              , E.list
                                    (\r ->
                                        E.object
                                            [ ( "priority", E.string r.priority )
                                            , ( "firstResponseMinutes", E.int (minutes r.first) )
                                            , ( "resolutionMinutes", E.int (minutes r.resolution) )
                                            ]
                                    )
                                    state.rows
                              )
                            ]
                in
                ( { state | pending = True, key = Just key, writes = writes, errors = Dict.empty, message = Nothing, notice = Nothing }
                , Api.write (Settings.locale settings) "PUT" key "/api/sla" body decoder Saved
                , Stay
                )

        Saved (Ok rows) ->
            ( { state
                | pending = False
                , key = Nothing
                , rows = rows
                , policies = Remote.settle state.policies (Ok rows)
                , notice = Just (Copy.p l "Målene er lagret. De gjelder saker som opprettes eller får ny prioritet fra nå." "The targets are saved. They apply to tickets created or re-prioritised from now on.")
              }
            , Cmd.none
            , Stay
            )

        Saved (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | pending = False, errors = error.fields, message = Just error.message }, Cmd.none, Stay )

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, Stay )


change : String -> (Row -> Row) -> String -> State -> State
change priority edit field state =
    { state
        | rows =
            List.map
                (\r ->
                    if r.priority == priority then
                        edit r

                    else
                        r
                )
                state.rows
        , errors = Dict.remove field state.errors
        , key = Nothing
    }


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings
    in
    if user.role == "agent" then
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view [ PageHeader.title (Copy.p l "SLA-avtaler" "SLA policies") ]
            , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Bare teamledere kan endre SLA-avtaler." "Only team leads can edit SLA policies.")
            ]

    else
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view
                [ PageHeader.title (Copy.p l "SLA-avtaler" "SLA policies")
                , PageHeader.subtitle (Copy.p l "Minutter til første svar og til løsning, per prioritet." "Minutes to first response and to resolution, per priority.")
                ]
            , state.notice
                |> Maybe.map (Alert.view [ Alert.tone Theme.Success, Alert.onDismiss DismissNotice, Alert.settings settings ])
                |> Maybe.withDefault (Html.text "")
            , state.message
                |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.p l "Målene ble ikke lagret" "The targets were not saved"), Alert.settings settings ])
                |> Maybe.withDefault (Html.text "")
            , Layout.stack [ Layout.gap 12, Layout.id "sla-body" ]
                (RemoteView.view
                    [ RemoteView.onRetry Retry, RemoteView.id "sla-region", RemoteView.loadingLabel (Copy.p l "Laster SLA-avtaler" "Loading SLA policies"), RemoteView.settings settings ]
                    state.policies
                    (\_ ->
                        List.map (card settings state) state.rows
                            ++ [ Layout.row [ Layout.gap 8 ]
                                    [ Button.view [ Button.primary, Button.id "sla-save", Button.onClick Save, Button.loading state.pending, Button.settings settings ] (Copy.p l "Lagre" "Save") ]
                               , Dict.get "items" state.errors |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
                               ]
                    )
                )
            ]


card : Settings -> State -> Row -> Html Msg
card settings state row =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.priorityName l row.priority), Card.headingLevel 2 ]
        [ Layout.grid [ Layout.minColumn 220, Layout.gap 12 ]
            [ TextInput.view
                [ TextInput.id ("sla-" ++ row.priority ++ "-first")
                , TextInput.label (Copy.p l "Første svar (minutter)" "First response (minutes)")
                , TextInput.value row.first
                , TextInput.onInput (First row.priority)
                , TextInput.inputMode "numeric"
                , TextInput.errorMaybe (Dict.get (row.priority ++ ".firstResponseMinutes") state.errors)
                , TextInput.settings settings
                ]
            , TextInput.view
                [ TextInput.id ("sla-" ++ row.priority ++ "-resolution")
                , TextInput.label (Copy.p l "Løsning (minutter)" "Resolution (minutes)")
                , TextInput.value row.resolution
                , TextInput.onInput (Resolution row.priority)
                , TextInput.inputMode "numeric"
                , TextInput.errorMaybe (Dict.get (row.priority ++ ".resolutionMinutes") state.errors)
                , TextInput.settings settings
                ]
            ]
        ]
