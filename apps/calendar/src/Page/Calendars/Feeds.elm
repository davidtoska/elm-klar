module Page.Calendars.Feeds exposing (Model, Msg, again, enter, init, overlays, update, view)

{-| "Subscribe from other programs" on the page of an own calendar (E6): the addresses there are, a new
one that is shown once, and taking one away.
-}

import Api
import Api.Feeds as Feeds exposing (Detail(..), Feed, Made)
import Context exposing (Context, Out(..))
import Copy.Feeds as Copy
import Dict
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form.Layout as FormLayout
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Time


{-| `made` is the program and the path of the newest address, until the page is left.
-}
type alias Model =
    { calendar : String
    , list : Remote (List Feed)
    , name : String
    , detail : Detail
    , refused : Maybe String
    , busy : Bool
    , made : Maybe { program : String, path : String }
    , dialog : ConfirmDialog.State
    , asked : Maybe Feed
    , keys : KlarApi.Keys
    , removing : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = Got String (Result Problem (List Feed))
    | NameTyped String
    | DetailChosen Detail
    | Add
    | Added String String (KlarApi.Reply Made)
    | AskRemove Feed
    | DialogMsg ConfirmDialog.Msg
    | Remove
    | Removed String (KlarApi.Reply (List Feed))
    | Retry
    | NoOp


init : String -> Model
init seed =
    { calendar = ""
    , list = Remote.NotAsked
    , name = ""
    , detail = Full
    , refused = Nothing
    , busy = False
    , made = Nothing
    , dialog = ConfirmDialog.init "feed-remove-dialog"
    , asked = Nothing
    , keys = KlarApi.keys (seed ++ "-feeds")
    , removing = KlarApi.keys (seed ++ "-feeds-remove")
    , openings = KlarApi.keys (seed ++ "-feeds-dialog")
    }


{-| No calendar is open; the keys of the writes go on.
-}
again : Model -> Model
again model =
    let
        fresh =
            init ""
    in
    { fresh | keys = model.keys, removing = model.removing, openings = model.openings }


{-| Another calendar begins again; the one that is open keeps what is typed and the new address.
-}
enter : String -> Model -> ( Model, Cmd Msg )
enter calendar model =
    let
        blank =
            again model

        kept =
            if model.calendar == calendar then
                model

            else
                { blank | calendar = calendar }
    in
    ( { kept | list = Remote.refresh kept.list }, Feeds.fetch calendar (Got calendar) )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        Got calendar result ->
            if calendar == model.calendar then
                ( { model | list = Remote.settle model.list result }, Cmd.none, lost result )

            else
                ( model, Cmd.none, [] )

        NameTyped text ->
            ( { model | name = text, refused = Nothing }, Cmd.none, [] )

        DetailChosen detail ->
            ( { model | detail = detail }, Cmd.none, [] )

        Add ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    program =
                        String.trim model.name

                    ( keys, cmd ) =
                        Api.write (Feeds.add model.calendar { name = program, detail = model.detail }) (Added model.calendar program) model.keys
                in
                ( { model | busy = True, keys = keys }, cmd, [] )

        Added calendar program reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            if calendar /= model.calendar then
                ( { model | busy = False, keys = keys }, Cmd.none, [] )

            else
                case result of
                    Ok made ->
                        ( { model
                            | busy = False
                            , list = Remote.Loaded made.items
                            , name = ""
                            , refused = Nothing
                            , made = Just { program = program, path = made.path }
                            , keys = keys
                          }
                        , Cmd.none
                        , []
                        )

                    Err failure ->
                        -- The key stays: pressed again after a lost answer, the server makes no second address.
                        ( { model | busy = False, keys = keys, refused = Just (Dict.get "name" (KlarApi.fields failure) |> Maybe.withDefault (Api.message l failure)) }
                        , Cmd.none
                        , lost result
                        )

        AskRemove feed ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open (removeId feed) model.dialog

                ( openings, removing ) =
                    KlarApi.newKeys model.openings
            in
            ( { model | dialog = dialog, openings = openings, removing = removing, asked = Just feed }, Cmd.map DialogMsg cmd, [] )

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        Remove ->
            case model.asked of
                Just feed ->
                    let
                        ( keys, cmd ) =
                            Api.write (Feeds.remove model.calendar feed.id) (Removed feed.name) model.removing
                    in
                    ( { model | removing = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Removed program reply ->
            case KlarApi.settle reply model.removing of
                ( removing, Ok list ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        -- An address for the same program is a new one from here on, also when the answer to the first was lost.
                        ( openings, keys ) =
                            KlarApi.newKeys model.openings
                    in
                    ( { model | list = Remote.Loaded list, dialog = dialog, asked = Nothing, made = Nothing, removing = removing, openings = openings, keys = keys }
                    , Cmd.map DialogMsg cmd
                    , [ Notify Theme.Success (Copy.removed program l) ]
                    )

                ( removing, Err failure ) ->
                    ( { model | dialog = ConfirmDialog.setFailed failure model.dialog, removing = removing }, Cmd.none, lost (Err failure) )

        Retry ->
            enter model.calendar model |> (\( next, cmd ) -> ( next, cmd, [] ))

        NoOp ->
            ( model, Cmd.none, [] )


lost : Result Problem a -> List Out
lost result =
    case result of
        Err failure ->
            if KlarApi.sessionEnded failure then
                [ SessionLost ]

            else
                []

        Ok _ ->
            []


removeId : Feed -> String
removeId feed =
    "feed-remove-" ++ feed.id



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.title l), Card.subtitle (Copy.help l), Card.headingLevel 2 ]
        (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings, RemoteView.id "feeds-read" ]
            model.list
            (\list ->
                [ Layout.stack [ Layout.gap 5 ]
                    [ if List.isEmpty list then
                        Text.muted (Copy.none l)

                      else
                        ListItem.list [ ListItem.ariaLabel (Copy.listLabel l), ListItem.bordered, ListItem.settings ctx.settings ] (List.map (row ctx l) list)
                    , case model.made of
                        Just made ->
                            newest ctx l made

                        Nothing ->
                            Html.text ""
                    , adder ctx l model
                    ]
                ]
            )
        )


row : Context -> Locale -> Feed -> Html Msg
row ctx l feed =
    ListItem.view
        [ ListItem.id ("feed-row-" ++ feed.id)
        , ListItem.secondary
            (detailName l feed.detail
                ++ " · "
                ++ (if feed.readMs == 0 then
                        Copy.neverRead l

                    else
                        Copy.readAt (Format.dateTime l ctx.zone (Time.millisToPosix feed.readMs)) l
                   )
            )
        , ListItem.trailing
            [ Button.iconOnly
                [ Button.small, Button.ghost, Button.id (removeId feed), Button.onClick (AskRemove feed), Button.settings ctx.settings ]
                Icon.trash
                (Copy.remove feed.name l)
            ]
        ]
        feed.name


detailName : Locale -> Detail -> String
detailName l detail =
    case detail of
        Full ->
            Copy.full l

        Busy ->
            Copy.busy l


{-| The address is there to be marked and copied: the app has no port for the clipboard.
-}
newest : Context -> Locale -> { program : String, path : String } -> Html Msg
newest ctx l made =
    if made.path == "" then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "feed-made", Alert.settings ctx.settings ] (Copy.addressLost l)

    else
        Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Success, Alert.id "feed-made", Alert.settings ctx.settings ] (Copy.made made.program l)
            , TextInput.view
                [ TextInput.id "feed-address"
                , TextInput.label (Copy.address l)
                , TextInput.hint (Copy.addressHelp l)
                , TextInput.value (folder ctx.address ++ made.path)
                , TextInput.onInput (\_ -> NoOp)
                , TextInput.readOnly True
                , TextInput.verbatim
                , TextInput.settings ctx.settings
                ]
            ]


{-| The address up to its last slash: the app may be opened as ".../index.html".
-}
folder : String -> String
folder address =
    case List.reverse (String.split "/" address) of
        _ :: rest ->
            String.join "/" (List.reverse rest) ++ "/"

        [] ->
            address


adder : Context -> Locale -> Model -> Html Msg
adder ctx l model =
    FormLayout.view [ FormLayout.id "feed-form", FormLayout.onSubmit Add, FormLayout.settings ctx.settings ]
        [ TextInput.view
            [ TextInput.id "feed-name"
            , TextInput.label (Copy.name l)
            , TextInput.hint (Copy.nameHelp l)
            , TextInput.value model.name
            , TextInput.onInput NameTyped
            , TextInput.maxLength 60
            , TextInput.errorMaybe model.refused
            , TextInput.settings ctx.settings
            ]
        , SegmentedControl.view
            [ SegmentedControl.id "feed-detail"
            , SegmentedControl.label (Copy.detail l)
            , SegmentedControl.options [ SegmentedControl.option Full (Copy.full l), SegmentedControl.option Busy (Copy.busy l) ]
            , SegmentedControl.selected model.detail
            , SegmentedControl.onChange DetailChosen
            , SegmentedControl.settings ctx.settings
            ]
        , FormLayout.actions [ Button.view [ Button.submit, Button.id "feed-add", Button.icon Icon.plus, Button.loading model.busy, Button.settings ctx.settings ] (Copy.add l) ]
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Copy.removeAsk l)
        , ConfirmDialog.confirmLabel (Copy.removeConfirm l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm Remove
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Copy.removeTitle (model.asked |> Maybe.map .name |> Maybe.withDefault "") l)
    ]
