module Page.Account exposing
    ( Model
    , Msg
    , init
    , isDirty
    , typed
    , update
    , view
    )

{-| The account tabs of Settings: Profile (name, title, colour; saved with the version that was read),
Notifications (a switch for each kind, saved at once) and Shortcuts (the one list of keys with `Kbd`).
-}

import Api exposing (Failure)
import Api.Live as Wire exposing (Profile)
import Context exposing (Context, Out(..))
import Copy
import Copy.Failure
import Copy.IssueForm as CopyForm
import Copy.Live as Text
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Kbd as Kbd
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Settings as PageSettings
import Route exposing (SettingsTab(..))
import Shortcuts


type alias Model =
    { profile : Remote Profile
    , name : String
    , title : String
    , color : String
    , busy : Bool
    , errors : Dict String String
    , conflict : Bool
    , problem : Maybe Failure
    , draft : Maybe E.Value
    , restored : Bool
    , kinds : Remote (Dict String Bool)
    , switching : List String
    , keys : Api.KeyBook
    }


type Msg
    = ProfileGot (Result Failure Profile)
    | KindsGot (Result Failure (Dict String Bool))
    | Name String
    | Title String
    | Color String
    | Save
    | Saved (Result Failure Profile)
    | Switched String Bool
    | SwitchAnswered String (Result Failure (Dict String Bool))
    | Reload
    | Focused


init : String -> Maybe E.Value -> ( Model, Cmd Msg )
init prefix draft =
    ( { profile = Remote.Loading
      , name = ""
      , title = ""
      , color = ""
      , busy = False
      , errors = Dict.empty
      , conflict = False
      , problem = Nothing
      , draft = draft
      , restored = False
      , kinds = Remote.Loading
      , switching = []
      , keys = Api.newKeyBook prefix
      }
    , load
    )


load : Cmd Msg
load =
    Cmd.batch
        [ Api.get "profile" Wire.profileDecoder ProfileGot
        , Api.get "notification-settings" Wire.settingsDecoder KindsGot
        ]


{-| The name, the title or the colour is not what the server holds, for Main's `LeaveGuard`.
-}
isDirty : Model -> Bool
isDirty model =
    case Remote.toMaybe model.profile of
        Just p ->
            model.name /= p.name || model.title /= p.title || model.color /= p.color

        Nothing ->
            False


expired : Result Failure a -> List Out
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionEnded ]

            else
                []

        Ok _ ->
            []


withProfile : Profile -> Model -> Model
withProfile p model =
    { model | profile = Remote.Loaded p, name = p.name, title = p.title, color = p.color }


{-| What the boxes hold and is not saved, kept across a lost session (Main gives it back at the same address).
-}
typed : Model -> Maybe E.Value
typed model =
    if isDirty model then
        Just (E.object [ ( "version", E.int (Remote.toMaybe model.profile |> Maybe.map .version |> Maybe.withDefault 0) ), ( "name", E.string model.name ), ( "title", E.string model.title ), ( "color", E.string model.color ) ])

    else
        model.draft


{-| The server's copy arrives: a draft that came back over a sign-in is laid over it, once. It is saved from the
version it was made from, so a change by an administrator meanwhile is a conflict and not lost.
-}
arrived : Profile -> Model -> Model
arrived p model =
    case model.draft of
        Just saved ->
            let
                text key fallback =
                    D.decodeValue (D.field key D.string) saved |> Result.withDefault fallback
            in
            { model | profile = Remote.Loaded { p | version = D.decodeValue (D.field "version" D.int) saved |> Result.withDefault p.version }, name = text "name" p.name, title = text "title" p.title, color = text "color" p.color, draft = Nothing, restored = True }

        Nothing ->
            withProfile p model


{-| A save that did not go through: a lost session ends the page, anything else says why under the form.
-}
failed : Failure -> Model -> ( Model, List Out )
failed failure model =
    if failure.status == 401 then
        ( { model | busy = False }, [ SessionEnded ] )

    else if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        ( { model | busy = False, errors = failure.fields }, [] )

    else
        ( { model | busy = False, problem = Just failure }, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ProfileGot (Ok p) ->
            ( arrived p model, Cmd.none, [] )

        ProfileGot (Err failure) ->
            ( { model | profile = Remote.settle model.profile (Err (Api.failureProblem failure)) }, Cmd.none, expired (Err failure) )

        KindsGot result ->
            ( { model | kinds = Remote.settle model.kinds (Result.mapError Api.failureProblem result) }, Cmd.none, expired result )

        Name text ->
            ( { model | name = text, errors = Dict.remove "name" model.errors }, Cmd.none, [] )

        Title text ->
            ( { model | title = text, errors = Dict.remove "title" model.errors }, Cmd.none, [] )

        Color text ->
            ( { model | color = text, errors = Dict.remove "color" model.errors }, Cmd.none, [] )

        Save ->
            case ( model.busy, model.profile ) of
                ( False, Remote.Loaded p ) ->
                    let
                        body =
                            Wire.profileEncoder { name = model.name, title = model.title, color = model.color, version = p.version }

                        ( key, keys ) =
                            Api.keyFor body model.keys
                    in
                    ( { model | busy = True, errors = Dict.empty, conflict = False, problem = Nothing, restored = False, keys = keys }
                    , Api.send { method = "PUT", path = "profile", body = Just body, key = Just key } Wire.profileDecoder Saved
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        Saved (Ok p) ->
            ( withProfile p { model | busy = False, keys = Api.keyDone model.keys }, Cmd.none, [ Notify (Text.profileSaved l) ] )

        Saved (Err failure) ->
            if failure.status == 409 then
                -- The server's copy is read again; what was typed stays in the boxes beside it.
                ( { model | busy = False, conflict = True }, Api.get "profile" Wire.profileDecoder ProfileGot, [] )

            else
                let
                    ( next, outs ) =
                        failed failure model

                    -- The first field with a fault takes the focus.
                    first =
                        List.filter (\field -> Dict.member field next.errors) [ "name", "title", "color" ] |> List.head
                in
                ( next, first |> Maybe.map (\field -> Klar.focus ("profile-" ++ field) Focused) |> Maybe.withDefault Cmd.none, outs )

        Focused ->
            ( model, Cmd.none, [] )

        Switched kind on ->
            let
                body =
                    E.object [ ( kind, E.bool on ) ]

                ( key, keys ) =
                    Api.keyFor body model.keys
            in
            ( { model | switching = kind :: model.switching, keys = keys }
            , Api.send { method = "PUT", path = "notification-settings", body = Just body, key = Just key } Wire.settingsDecoder (SwitchAnswered kind)
            , []
            )

        SwitchAnswered kind result ->
            ( { model
                | switching = List.filter ((/=) kind) model.switching
                , kinds = Result.map Remote.Loaded result |> Result.withDefault model.kinds
                , keys = Api.keyDone model.keys
              }
            , Cmd.none
            , expired result
            )

        Reload ->
            ( { model | profile = Remote.refresh model.profile, kinds = Remote.refresh model.kinds }, load, [] )


view : Context -> SettingsTab -> Model -> Html Msg
view ctx tab model =
    PageSettings.frame ctx.settings
        tab
        (case tab of
            SettingsProfile ->
                profileView ctx model

            SettingsNotifications ->
                notificationsView ctx model

            _ ->
                shortcutsView ctx
        )


profileView : Context -> Model -> Html Msg
profileView ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        field name =
            Dict.get name model.errors

        dirty =
            isDirty model
    in
    Card.view [ Card.title (Text.tabProfile l) ]
        (RemoteView.view [ RemoteView.id "profile", RemoteView.onRetry Reload, RemoteView.settings settings ]
            model.profile
            (\_ ->
                [ Layout.stack [ Layout.gap 4 ]
                    [ Html.p [] [ Html.text (Text.profileHint l) ]
                    , if model.conflict then
                        Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings settings ] (Text.profileConflict l)

                      else
                        Html.text ""
                    , if model.restored then
                        Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings settings ] (CopyForm.draftBack l)

                      else
                        Html.text ""
                    , case model.problem of
                        Just failure ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.id "profile-problem", Alert.settings settings ] (Copy.Failure.inForm l failure)

                        Nothing ->
                            Html.text ""
                    , TextInput.view [ TextInput.id "profile-name", TextInput.label (Text.yourName l), TextInput.value model.name, TextInput.onInput Name, TextInput.onEnter Save, TextInput.errorMaybe (field "name"), TextInput.settings settings ]
                    , TextInput.view [ TextInput.id "profile-title", TextInput.label (Copy.title l), TextInput.value model.title, TextInput.onInput Title, TextInput.onEnter Save, TextInput.errorMaybe (field "title"), TextInput.settings settings ]
                    , TextInput.view [ TextInput.id "profile-color", TextInput.label (Text.colour l), TextInput.hint (Text.colourHint l), TextInput.value model.color, TextInput.onInput Color, TextInput.onEnter Save, TextInput.errorMaybe (field "color"), TextInput.settings settings ]
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view [ Button.id "profile-save", Button.primary, Button.onClick Save, Button.loading model.busy, Button.disabled (not dirty), Button.settings settings ] (Text.saveProfile l)
                        , if model.problem /= Nothing then
                            Button.view [ Button.id "profile-retry", Button.secondary, Button.onClick Save, Button.settings settings ] (Copy.retry l)

                          else
                            Html.text ""
                        ]
                    ]
                ]
            )
        )


notificationsView : Context -> Model -> Html Msg
notificationsView ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        kinds =
            [ "assigned", "mention", "comment", "change", "blocker", "sprint" ]
    in
    Card.view [ Card.title (Text.tabNotifications l) ]
        (RemoteView.view [ RemoteView.id "notification-settings", RemoteView.onRetry Reload, RemoteView.settings settings ]
            model.kinds
            (\values ->
                [ Layout.stack [ Layout.gap 4 ]
                    (Html.p [] [ Html.text (Text.notificationsHint l) ]
                        :: List.map
                            (\kind ->
                                Switch.view
                                    [ Switch.id ("kind-" ++ kind)
                                    , Switch.label (Text.kindLabel l kind)
                                    , Switch.hint (Text.kindHint l kind)
                                    , Switch.checked (Dict.get kind values |> Maybe.withDefault True)
                                    , Switch.onCheck (Switched kind)
                                    , Switch.loading (List.member kind model.switching)
                                    , Switch.settings settings
                                    ]
                            )
                            kinds
                    )
                ]
            )
        )


shortcutsView : Context -> Html Msg
shortcutsView ctx =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        all =
            Shortcuts.all ctx.can l { palette = (), help = (), create = (), search = (), undo = (), go = \_ -> () }

        groups =
            List.foldr
                (\s acc ->
                    if List.member (Shortcut.groupOf s) acc then
                        acc

                    else
                        Shortcut.groupOf s :: acc
                )
                []
                all
    in
    Layout.stack [ Layout.gap 4 ]
        (Html.p [] [ Html.text (Text.shortcutsHint l) ]
            :: List.map
                (\group ->
                    Card.view [ Card.title group ]
                        [ DescriptionList.view [ DescriptionList.settings settings ]
                            (List.filter (\s -> Shortcut.groupOf s == group) all
                                |> List.map (\s -> DescriptionList.html (Shortcut.labelOf s) (Kbd.view [ Kbd.settings settings ] (Shortcut.keysOf s)))
                            )
                        ]
                )
                groups
        )
