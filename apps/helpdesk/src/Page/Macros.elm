module Page.Macros exposing (Msg, Out(..), State, init, open, update, view)

{-| Macros (team lead): a list with create, edit and delete. A macro is a canned reply with
actions; the server renders `{{customer.name}}`, `{{agent.name}}` and `{{ticket.id}}`.
Server errors are shown on the field they belong to.
-}

import Api
import Api.Session as Api
import Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme


type Out
    = Stay
    | Expired


type alias Macro =
    { id : Int
    , name : String
    , body : String
    , setStatus : String
    , setPriority : String
    , addTagId : Maybe Int
    , assignToMe : Bool
    , internal : Bool
    }


type alias Draft =
    { id : Maybe Int
    , name : String
    , body : String
    , setStatus : String
    , setPriority : String
    , addTagId : Maybe Int
    , assignToMe : Bool
    , internal : Bool
    }


type alias State =
    { macros : Remote (List Macro)
    , draft : Maybe Draft
    , errors : Dict String String
    , message : Maybe String
    , pending : Bool
    , confirming : Maybe Int
    , notice : Maybe ( Theme.Tone, String )
    , key : Maybe String
    , writes : Int
    }


type Msg
    = Got (Result Api.Failure (List Macro))
    | Retry
    | New
    | Edit Macro
    | Cancel
    | Name String
    | Body String
    | Status String
    | Priority String
    | AssignMe Bool
    | Internal Bool
    | Save
    | Saved (Result Api.Failure ())
    | AskDelete Int
    | CancelDelete
    | Delete Int
    | Deleted (Result Api.Failure ())
    | DismissNotice


init : State
init =
    { macros = Remote.NotAsked
    , draft = Nothing
    , errors = Dict.empty
    , message = Nothing
    , pending = False
    , confirming = Nothing
    , notice = Nothing
    , key = Nothing
    , writes = 0
    }


decoder : Decoder (List Macro)
decoder =
    D.field "items"
        (D.list
            (D.succeed Macro
                |> andMap (D.field "id" D.int)
                |> andMap (D.field "name" D.string)
                |> andMap (D.field "body" D.string)
                |> andMap (D.field "setStatus" D.string)
                |> andMap (D.field "setPriority" D.string)
                |> andMap (D.field "addTagId" (D.nullable D.int))
                |> andMap (D.field "assignToMe" D.bool)
                |> andMap (D.field "internal" D.bool)
            )
        )


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


open : Settings -> State -> ( State, Cmd Msg, Out )
open settings state =
    ( { state | macros = Remote.refresh state.macros, draft = Nothing, confirming = Nothing, notice = Nothing }, load settings, Stay )


load : Settings -> Cmd Msg
load settings =
    Api.get (Settings.locale settings) "/api/macros" decoder Got



-- UPDATE


update : Settings -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update settings seed msg state =
    let
        l =
            Settings.locale settings
    in
    case msg of
        Got (Ok macros) ->
            ( { state | macros = Remote.settle state.macros (Ok macros) }, Cmd.none, Stay )

        Got (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | macros = Remote.settle state.macros (Err error.problem) }, Cmd.none, Stay )

        Retry ->
            ( { state | macros = Remote.refresh state.macros }, load settings, Stay )

        New ->
            ( { state | draft = Just blank, errors = Dict.empty, message = Nothing, key = Nothing, confirming = Nothing }, Cmd.none, Stay )

        Edit macro ->
            ( { state
                | draft = Just { id = Just macro.id, name = macro.name, body = macro.body, setStatus = macro.setStatus, setPriority = macro.setPriority, addTagId = macro.addTagId, assignToMe = macro.assignToMe, internal = macro.internal }
                , errors = Dict.empty
                , message = Nothing
                , key = Nothing
                , confirming = Nothing
              }
            , Cmd.none
            , Stay
            )

        Cancel ->
            ( { state | draft = Nothing, errors = Dict.empty, message = Nothing }, Cmd.none, Stay )

        Name value ->
            ( edit "name" (\d -> { d | name = value }) state, Cmd.none, Stay )

        Body value ->
            ( edit "body" (\d -> { d | body = value }) state, Cmd.none, Stay )

        Status value ->
            ( edit "setStatus" (\d -> { d | setStatus = value }) state, Cmd.none, Stay )

        Priority value ->
            ( edit "setPriority" (\d -> { d | setPriority = value }) state, Cmd.none, Stay )

        AssignMe value ->
            ( edit "assignToMe" (\d -> { d | assignToMe = value }) state, Cmd.none, Stay )

        Internal value ->
            ( edit "internal" (\d -> { d | internal = value }) state, Cmd.none, Stay )

        Save ->
            case state.draft of
                Just draft ->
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
                                state.key |> Maybe.withDefault (seed ++ "-m" ++ String.fromInt writes)

                            ( method, path ) =
                                case draft.id of
                                    Just id ->
                                        ( "PUT", "/api/macros/" ++ String.fromInt id )

                                    Nothing ->
                                        ( "POST", "/api/macros" )
                        in
                        ( { state | pending = True, key = Just key, writes = writes, errors = Dict.empty, message = Nothing }
                        , Api.write (Settings.locale settings) method key path (encode draft) Api.empty Saved
                        , Stay
                        )

                Nothing ->
                    ( state, Cmd.none, Stay )

        Saved (Ok ()) ->
            ( { state
                | pending = False
                , draft = Nothing
                , key = Nothing
                , macros = Remote.refresh state.macros
                , notice = Just ( Theme.Success, Copy.p l "Makroen er lagret." "The macro is saved." )
              }
            , load settings
            , Stay
            )

        Saved (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | pending = False, errors = error.fields, message = Just error.message }, Cmd.none, Stay )

        AskDelete id ->
            ( { state | confirming = Just id }, Cmd.none, Stay )

        CancelDelete ->
            ( { state | confirming = Nothing }, Cmd.none, Stay )

        Delete id ->
            let
                key =
                    seed ++ "-m" ++ String.fromInt (state.writes + 1)
            in
            ( { state | writes = state.writes + 1, pending = True }
            , Api.write (Settings.locale settings) "DELETE" key ("/api/macros/" ++ String.fromInt id) E.null Api.empty Deleted
            , Stay
            )

        Deleted (Ok ()) ->
            ( { state
                | pending = False
                , confirming = Nothing
                , macros = Remote.refresh state.macros
                , notice = Just ( Theme.Success, Copy.p l "Makroen er slettet." "The macro is deleted." )
              }
            , load settings
            , Stay
            )

        Deleted (Err error) ->
            if error.status == 401 then
                ( state, Cmd.none, Expired )

            else
                ( { state | pending = False, confirming = Nothing, notice = Just ( Theme.Danger, error.message ) }, Cmd.none, Stay )

        DismissNotice ->
            ( { state | notice = Nothing }, Cmd.none, Stay )


blank : Draft
blank =
    { id = Nothing, name = "", body = "", setStatus = "", setPriority = "", addTagId = Nothing, assignToMe = False, internal = False }


{-| Any edit clears the error of its field and makes the next save a new request.
-}
edit : String -> (Draft -> Draft) -> State -> State
edit field change state =
    { state | draft = Maybe.map change state.draft, errors = Dict.remove field state.errors, key = Nothing }


encode : Draft -> E.Value
encode draft =
    E.object
        [ ( "name", E.string draft.name )
        , ( "body", E.string draft.body )
        , ( "setStatus", E.string draft.setStatus )
        , ( "setPriority", E.string draft.setPriority )
        , ( "addTagId", Maybe.map E.int draft.addTagId |> Maybe.withDefault E.null )
        , ( "assignToMe", E.bool draft.assignToMe )
        , ( "internal", E.bool draft.internal )
        ]



-- VIEW


view : Settings -> Api.User -> State -> Html Msg
view settings user state =
    let
        l =
            Settings.locale settings
    in
    if user.role == "agent" then
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view [ PageHeader.title (Copy.p l "Makroer" "Macros") ]
            , Alert.view [ Alert.tone Theme.Warning, Alert.settings settings ] (Copy.p l "Bare teamledere kan endre makroer." "Only team leads can edit macros.")
            ]

    else
        Layout.stack [ Layout.gap 16 ]
            [ PageHeader.view
                [ PageHeader.title (Copy.p l "Makroer" "Macros")
                , PageHeader.subtitle (Copy.p l "Ferdige svar med handlinger. Bruk {{customer.name}}, {{agent.name}} og {{ticket.id}}." "Canned replies with actions. Use {{customer.name}}, {{agent.name}} and {{ticket.id}}.")
                , PageHeader.actions
                    [ Button.view [ Button.primary, Button.id "macro-new", Button.icon Icon.plus, Button.onClick New, Button.settings settings ] (Copy.p l "Ny makro" "New macro") ]
                ]
            , state.notice
                |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss DismissNotice, Alert.settings settings ] text)
                |> Maybe.withDefault (Html.text "")
            , state.draft |> Maybe.map (form settings state) |> Maybe.withDefault (Html.text "")
            , Layout.stack [ Layout.gap 12, Layout.id "macros-body" ]
                (RemoteView.view
                    [ RemoteView.onRetry Retry, RemoteView.id "macros-region", RemoteView.loadingLabel (Copy.p l "Laster makroer" "Loading macros"), RemoteView.settings settings ]
                    state.macros
                    (\macros ->
                        if List.isEmpty macros then
                            [ EmptyState.view [ EmptyState.title (Copy.p l "Ingen makroer ennå" "No macros yet"), EmptyState.settings settings ] ]

                        else
                            List.map (card settings state) macros
                    )
                )
            ]


card : Settings -> State -> Macro -> Html Msg
card settings state macro =
    let
        l =
            Settings.locale settings

        id =
            String.fromInt macro.id

        actions =
            List.filterMap identity
                [ nonEmpty macro.setStatus |> Maybe.map (\s -> Badge.status Theme.Info (Copy.statusName l s))
                , nonEmpty macro.setPriority |> Maybe.map (\s -> Badge.status Theme.Neutral (Copy.priorityName l s))
                , if macro.assignToMe then
                    Just (Badge.status Theme.Neutral (Copy.p l "Tildeler til meg" "Assigns to me"))

                  else
                    Nothing
                , if macro.internal then
                    Just (Badge.status Theme.Warning (Copy.p l "Internt notat" "Internal note"))

                  else
                    Nothing
                ]
    in
    Card.view [ Card.title macro.name, Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 8 ]
            [ Text.paragraph macro.body
            , Layout.row [ Layout.gap 8, Layout.wrap ] actions
            , Layout.row [ Layout.gap 8, Layout.wrap ]
                (Button.view [ Button.secondary, Button.small, Button.id ("macro-edit-" ++ id), Button.onClick (Edit macro), Button.settings settings ] (Copy.p l "Rediger" "Edit")
                    :: (if state.confirming == Just macro.id then
                            [ Button.view [ Button.danger, Button.small, Button.id ("macro-confirm-" ++ id), Button.onClick (Delete macro.id), Button.loading state.pending, Button.settings settings ] (Copy.p l "Bekreft sletting" "Confirm delete")
                            , Button.view [ Button.secondary, Button.small, Button.id ("macro-keep-" ++ id), Button.onClick CancelDelete, Button.settings settings ] (Copy.p l "Behold" "Keep")
                            ]

                        else
                            [ Button.view [ Button.secondary, Button.small, Button.id ("macro-delete-" ++ id), Button.icon Icon.trash, Button.onClick (AskDelete macro.id), Button.settings settings ] (Copy.p l "Slett" "Delete") ]
                       )
                )
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty text then
        Nothing

    else
        Just text


form : Settings -> State -> Draft -> Html Msg
form settings state draft =
    let
        l =
            Settings.locale settings

        anyOption =
            SegmentedControl.option "" (Copy.p l "Uendret" "Unchanged")
    in
    Card.view
        [ Card.title
            (case draft.id of
                Just _ ->
                    Copy.p l "Rediger makro" "Edit macro"

                Nothing ->
                    Copy.p l "Ny makro" "New macro"
            )
        , Card.headingLevel 2
        ]
        [ Layout.stack [ Layout.gap 12 ]
            [ state.message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.p l "Makroen ble ikke lagret" "The macro was not saved"), Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
            , TextInput.view
                [ TextInput.id "macro-name"
                , TextInput.label (Copy.p l "Navn" "Name")
                , TextInput.value draft.name
                , TextInput.onInput Name
                , TextInput.required
                , TextInput.autofocus
                , TextInput.errorMaybe (Dict.get "name" state.errors)
                , TextInput.settings settings
                ]
            , TextArea.view
                [ TextArea.id "macro-body"
                , TextArea.label (Copy.p l "Svartekst" "Reply text")
                , TextArea.value draft.body
                , TextArea.onInput Body
                , TextArea.minRows 5
                , TextArea.required
                , TextArea.errorMaybe (Dict.get "body" state.errors)
                , TextArea.settings settings
                ]
            , SegmentedControl.view
                [ SegmentedControl.id "macro-status"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.p l "Sett status" "Set status")
                , SegmentedControl.options (anyOption :: List.map (\s -> SegmentedControl.option s (Copy.statusName l s)) [ "open", "pending", "solved" ])
                , SegmentedControl.selected draft.setStatus
                , SegmentedControl.onChange Status
                ]
            , fieldError settings (Dict.get "setStatus" state.errors)
            , SegmentedControl.view
                [ SegmentedControl.id "macro-priority"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.p l "Sett prioritet" "Set priority")
                , SegmentedControl.options (anyOption :: List.map (\s -> SegmentedControl.option s (Copy.priorityName l s)) [ "low", "normal", "high", "urgent" ])
                , SegmentedControl.selected draft.setPriority
                , SegmentedControl.onChange Priority
                ]
            , fieldError settings (Dict.get "setPriority" state.errors)
            , Checkbox.view [ Checkbox.id "macro-assign", Checkbox.label (Copy.p l "Tildel saken til den som bruker makroen" "Assign the ticket to whoever applies the macro"), Checkbox.checked draft.assignToMe, Checkbox.onCheck AssignMe ]
            , Checkbox.view [ Checkbox.id "macro-internal", Checkbox.label (Copy.p l "Legg inn som internt notat" "Post as an internal note"), Checkbox.checked draft.internal, Checkbox.onCheck Internal ]
            , Layout.row [ Layout.gap 8 ]
                [ Button.view [ Button.primary, Button.id "macro-save", Button.onClick Save, Button.loading state.pending, Button.settings settings ] (Copy.p l "Lagre" "Save")
                , Button.view [ Button.secondary, Button.id "macro-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                ]
            ]
        ]


fieldError : Settings -> Maybe String -> Html msg
fieldError settings error =
    case error of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] text

        Nothing ->
            Html.text ""
