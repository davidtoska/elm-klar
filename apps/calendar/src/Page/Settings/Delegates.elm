module Page.Settings.Delegates exposing (Model, Msg, enter, init, overlays, update, view)

{-| The delegates on the settings page (E5): who keeps this calendar, one more by name, and whom the
person acts for themselves. A new one is saved at once; the end of one is asked about first.
-}

import Api exposing (Failure)
import Api.Delegates as Delegates exposing (Delegates, Person, Side(..))
import Api.EventEdit as EventEdit
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Delegates as Copy
import Dict
import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Queue
import Ui
import WriteKey


type alias Model =
    { list : Remote Delegates
    , select : Select.State String
    , found : Remote (List (Select.Option String))
    , refused : Maybe String
    , busy : Bool
    , dialog : ConfirmDialog.State
    , asked : Maybe ( Side, Person )
    , keys : WriteKey.State
    }


type Msg
    = Got (Result Failure Delegates)
    | SelectMsg (Select.Msg String)
    | GotFound String (Result Failure (List (Select.Option String)))
    | Add
    | Added String (Result Failure Delegates)
    | AskRemove Side Person
    | DialogMsg ConfirmDialog.Msg
    | Remove
    | Removed Side Person (Result Failure Delegates)
    | Retry
    | Focused


init : Model
init =
    { list = Remote.NotAsked
    , select = Select.init "delegate"
    , found = Remote.NotAsked
    , refused = Nothing
    , busy = False
    , dialog = ConfirmDialog.init "delegate-remove-dialog"
    , asked = Nothing
    , keys = WriteKey.init "delegates"
    }


enter : Model -> ( Model, Cmd Msg )
enter model =
    ( { model | list = Remote.refresh model.list }, Delegates.fetch Got )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        Got result ->
            ( { model | list = Remote.settle model.list (Result.mapError Api.toProblem result) }, Cmd.none, lost result )

        SelectMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select

                text =
                    Select.query select

                next =
                    { model
                        | select = select
                        , refused =
                            if Select.value select == Select.value model.select then
                                model.refused

                            else
                                Nothing
                    }
            in
            if text == Select.query model.select then
                ( next, Cmd.map SelectMsg cmd, [] )

            else if String.length text < 2 then
                ( { next | found = Remote.NotAsked }, Cmd.map SelectMsg cmd, [] )

            else
                ( { next | found = Remote.refresh model.found }, Cmd.batch [ Cmd.map SelectMsg cmd, EventEdit.colleagues text (GotFound text) ], [] )

        GotFound text result ->
            if text == Select.query model.select then
                ( { model | found = Remote.settle model.found (Result.mapError Api.toProblem result) }, Cmd.none, [] )

            else
                ( model, Cmd.none, [] )

        Add ->
            if model.busy then
                ( model, Cmd.none, [] )

            else
                let
                    email =
                        Select.value model.select |> Maybe.withDefault ""

                    ( keys, cmd ) =
                        Write.send ctx.now (Added email) (Delegates.add email) model.keys
                in
                ( { model | busy = True, keys = keys }, cmd, [] )

        Added email (Ok list) ->
            let
                name =
                    list.items |> List.filter (\p -> p.email == email) |> List.head |> Maybe.map .name |> Maybe.withDefault email
            in
            ( { model | list = Remote.Loaded list, busy = False, refused = Nothing, select = Select.setValue Nothing model.select, found = Remote.NotAsked, keys = WriteKey.confirm model.keys }
            , Cmd.none
            , [ Notify Theme.Success (Copy.added name l) ]
            )

        Added _ (Err failure) ->
            ( { model
                | busy = False
                , refused = Just (Dict.get "email" failure.fields |> Maybe.withDefault (Api.message l (Api.toProblem failure)))
                , keys = WriteKey.confirm model.keys
              }
            , Cmd.none
            , lost (Err failure)
            )

        AskRemove side person ->
            ConfirmDialog.open (removeId side person) model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, asked = Just ( side, person ) }, Cmd.map DialogMsg cmd, [] ))

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        Remove ->
            case model.asked of
                Just ( side, person ) ->
                    let
                        ( keys, cmd ) =
                            Write.send ctx.now (Removed side person) (Delegates.remove side person.email) model.keys
                    in
                    ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Removed side person (Ok list) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | list = Remote.Loaded list, dialog = dialog, keys = WriteKey.confirm model.keys }
            , Cmd.batch [ Cmd.map DialogMsg cmd, Klar.focus (focusAfter side person model) Focused ]
            , [ Notify Theme.Success (Copy.ended person.name l), Reload ]
            )

        Removed _ _ (Err failure) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog, keys = WriteKey.confirm model.keys }, Delegates.fetch Got, lost (Err failure) )

        Focused ->
            ( model, Cmd.none, [] )

        Retry ->
            enter model |> (\( next, cmd ) -> ( next, cmd, [] ))


{-| The button that was pressed goes with its row: the focus goes to the next one of the list, or else to
the field for a new delegate.
-}
focusAfter : Side -> Person -> Model -> String
focusAfter side person model =
    let
        rows =
            Remote.toMaybe model.list
                |> Maybe.map
                    (case side of
                        Own ->
                            .items

                        Others ->
                            .actsFor
                    )
                |> Maybe.withDefault []
    in
    Queue.onward .email { open = Nothing, answered = [ person.email ] } (\p -> p.email /= person.email) rows
        |> Maybe.andThen (\email -> List.filter (\p -> p.email == email) rows |> List.head)
        |> Maybe.map (removeId side)
        |> Maybe.withDefault "delegate"


removeId : Side -> Person -> String
removeId side person =
    case side of
        Own ->
            "delegate-remove-" ++ Ui.domId person.email

        Others ->
            "delegate-leave-" ++ Ui.domId person.email


lost : Result Failure a -> List Out
lost result =
    case result of
        Err failure ->
            if failure.status == 401 then
                [ SessionLost ]

            else
                []

        Ok _ ->
            []


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.title l), Card.subtitle (Copy.help l), Card.headingLevel 2 ]
        (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings, RemoteView.id "delegates-read" ]
            model.list
            (\list ->
                [ Layout.stack [ Layout.gap 5 ]
                    [ if List.isEmpty list.items then
                        Text.muted (Copy.none l)

                      else
                        people ctx Own (Copy.listLabel l) (\p -> Copy.remove p.name l) list.items
                    , if List.member "calendar.write" ctx.permissions then
                        adder ctx l model

                      else
                        Html.text ""
                    , if List.isEmpty list.actsFor then
                        Html.text ""

                      else
                        Layout.stack [ Layout.gap 2 ]
                            [ Text.heading (Copy.actFor l)
                            , Text.muted (Copy.actForHelp l)
                            , people ctx Others (Copy.actFor l) (\p -> Copy.stepDown p.name l) list.actsFor
                            ]
                    ]
                ]
            )
        )


adder : Context -> Locale -> Model -> Html Msg
adder ctx l model =
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
        [ Select.view SelectMsg
            [ Select.label (Copy.person l)
            , Select.placeholder (Copy.choose l)
            , Select.searchPlaceholder (Copy.choose l)
            , Select.serverSearch
            , Select.remote model.found
            , Select.clearable
            , Select.errorMaybe model.refused
            , Select.settings ctx.settings
            ]
            model.select
        , Button.view [ Button.id "delegate-add", Button.icon Icon.plus, Button.onClick Add, Button.loading model.busy, Button.settings ctx.settings ] (Copy.add l)
        ]


people : Context -> Side -> String -> (Person -> String) -> List Person -> Html Msg
people ctx side label action list =
    ListItem.list [ ListItem.ariaLabel label, ListItem.bordered, ListItem.settings ctx.settings ]
        (List.map
            (\p ->
                ListItem.view
                    [ ListItem.secondary
                        (if p.title == "" then
                            p.email

                         else
                            p.title ++ " · " ++ p.email
                        )
                    , ListItem.id
                        (case side of
                            Own ->
                                "delegate-row-" ++ Ui.domId p.email

                            Others ->
                                "delegate-for-" ++ Ui.domId p.email
                        )
                    , ListItem.trailing
                        (if List.member "calendar.write" ctx.permissions then
                            [ Button.iconOnly
                                [ Button.small
                                , Button.ghost
                                , Button.id (removeId side p)
                                , Button.onClick (AskRemove side p)
                                , Button.settings ctx.settings
                                ]
                                Icon.trash
                                (action p)
                            ]

                         else
                            []
                        )
                    ]
                    p.name
            )
            list
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx

        ( title, message, confirm ) =
            case model.asked of
                Just ( Own, person ) ->
                    ( Copy.endTitle person.name l, Copy.endHelp person.name l, Copy.endConfirm l )

                Just ( Others, person ) ->
                    ( Copy.stepDownTitle person.name l, Copy.stepDownHelp person.name l, Copy.stepDownConfirm l )

                Nothing ->
                    ( "", "", Copy.endConfirm l )
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message message
        , ConfirmDialog.confirmLabel confirm
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm Remove
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        title
    ]
