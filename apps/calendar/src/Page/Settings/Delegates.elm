module Page.Settings.Delegates exposing (Model, Msg, enter, init, overlays, update, view)

{-| The delegates on the settings page (E5): who keeps this calendar, one more by name, and whom the
person acts for themselves. A new one is saved at once; the end of one is asked about first.
-}

import Api
import Api.Delegates as Delegates exposing (Delegates, Person, Side(..))
import Api.EventEdit as EventEdit
import Context exposing (Context, Out(..))
import Copy.Delegates as Copy
import Dict
import Html exposing (Html)
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Queue
import Ui


type alias Model =
    { list : Remote Delegates
    , select : Select.State String
    , found : Remote (List (Select.Option String))
    , refused : Maybe String
    , busy : Bool
    , dialog : ConfirmDialog.State
    , asked : Maybe ( Side, Person )
    , keys : KlarApi.Keys
    , removing : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = Got (Result Problem Delegates)
    | SelectMsg (Select.Msg String)
    | GotFound String (Result Problem (List (Select.Option String)))
    | Add
    | Added String (KlarApi.Reply Delegates)
    | AskRemove Side Person
    | DialogMsg ConfirmDialog.Msg
    | Remove
    | Removed Side Person (KlarApi.Reply Delegates)
    | Retry
    | Focused


init : String -> Model
init seed =
    { list = Remote.NotAsked
    , select = Select.init "delegate"
    , found = Remote.NotAsked
    , refused = Nothing
    , busy = False
    , dialog = ConfirmDialog.init "delegate-remove-dialog"
    , asked = Nothing
    , keys = KlarApi.keys (seed ++ "-delegates")
    , removing = KlarApi.keys ""
    , openings = KlarApi.keys (seed ++ "-delegates-dialog")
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
            ( { model | list = Remote.settle model.list result }, Cmd.none, lost result )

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
                ( { model | found = Remote.settle model.found result }, Cmd.none, [] )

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
                        Api.write (Delegates.add email) (Added email) model.keys
                in
                ( { model | busy = True, keys = keys }, cmd, [] )

        Added email reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok list ) ->
                    let
                        name =
                            list.items |> List.filter (\p -> p.email == email) |> List.head |> Maybe.map .name |> Maybe.withDefault email
                    in
                    ( { model | list = Remote.Loaded list, busy = False, refused = Nothing, select = Select.setValue Nothing model.select, found = Remote.NotAsked, keys = keys }
                    , Cmd.none
                    , [ Notify Theme.Success (Copy.added name l) ]
                    )

                ( keys, Err failure ) ->
                    ( { model
                        | busy = False
                        , refused = Just (Dict.get "email" (KlarApi.fields failure) |> Maybe.withDefault (Api.message l failure))
                        , keys = keys
                      }
                    , Cmd.none
                    , lost (Err failure)
                    )

        AskRemove side person ->
            let
                ( openings, removing ) =
                    KlarApi.newKeys model.openings
            in
            ConfirmDialog.open (removeId side person) model.dialog
                |> (\( dialog, cmd ) -> ( { model | dialog = dialog, asked = Just ( side, person ), openings = openings, removing = removing }, Cmd.map DialogMsg cmd, [] ))

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> (\( dialog, cmd ) -> ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, [] ))

        Remove ->
            case model.asked of
                Just ( side, person ) ->
                    let
                        ( keys, cmd ) =
                            Api.write (Delegates.remove side person.email) (Removed side person) model.removing
                    in
                    ( { model | removing = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Removed side person reply ->
            case KlarApi.settle reply model.removing of
                ( keys, Ok list ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        -- Who is taken away and added again is added by a new write.
                        ( openings, adding ) =
                            KlarApi.newKeys model.openings
                    in
                    ( { model | removing = keys, openings = openings, keys = adding, list = Remote.Loaded list, dialog = dialog }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, Klar.focus (focusAfter side person model) Focused ]
                    , [ Notify Theme.Success (Copy.ended person.name l), Reload ]
                    )

                ( keys, Err failure ) ->
                    ( { model | removing = keys, dialog = ConfirmDialog.setFailed failure model.dialog }, Delegates.fetch Got, lost (Err failure) )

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
