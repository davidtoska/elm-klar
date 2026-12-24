module Page.Settings.Delegates exposing (Model, Msg, enter, init, update, view)

{-| The delegates on the settings page (E5): who keeps this calendar, one more by name, and whom the
person acts for themselves. A change is saved at once.
-}

import Api exposing (Failure)
import Api.Delegates as Delegates exposing (Delegates, Person)
import Api.EventEdit as EventEdit
import Api.Write as Write
import Context exposing (Context, Out(..))
import Copy.Delegates as Copy
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Ui
import WriteKey


type alias Model =
    { list : Remote Delegates
    , select : Select.State String
    , found : Remote (List (Select.Option String))
    , refused : Maybe String
    , busy : Maybe String
    , keys : WriteKey.State
    }


type Msg
    = Got (Result Failure Delegates)
    | SelectMsg (Select.Msg String)
    | GotFound String (Result Failure (List (Select.Option String)))
    | Add
    | Added String (Result Failure Delegates)
    | Remove Person
    | Removed Person (Result Failure Delegates)
    | Retry


init : Model
init =
    { list = Remote.NotAsked
    , select = Select.init "delegate"
    , found = Remote.NotAsked
    , refused = Nothing
    , busy = Nothing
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
            if model.busy /= Nothing then
                ( model, Cmd.none, [] )

            else
                let
                    email =
                        Select.value model.select |> Maybe.withDefault ""

                    ( keys, cmd ) =
                        Write.send ctx.now (Added email) (Delegates.add email) model.keys
                in
                ( { model | busy = Just "", keys = keys }, cmd, [] )

        Added email (Ok list) ->
            let
                name =
                    list.items |> List.filter (\p -> p.email == email) |> List.head |> Maybe.map .name |> Maybe.withDefault email
            in
            ( { model | list = Remote.Loaded list, busy = Nothing, refused = Nothing, select = Select.setValue Nothing model.select, found = Remote.NotAsked, keys = WriteKey.confirm model.keys }
            , Cmd.none
            , [ Notify Theme.Success (Copy.added name l) ]
            )

        Added _ (Err failure) ->
            ( { model
                | busy = Nothing
                , refused = Just (Dict.get "email" failure.fields |> Maybe.withDefault (Api.message l (Api.toProblem failure)))
                , keys = WriteKey.confirm model.keys
              }
            , Cmd.none
            , lost (Err failure)
            )

        Remove person ->
            if model.busy /= Nothing then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, cmd ) =
                        Write.send ctx.now (Removed person) (Delegates.remove person.email) model.keys
                in
                ( { model | busy = Just person.email, keys = keys }, cmd, [] )

        Removed person (Ok list) ->
            ( { model | list = Remote.Loaded list, busy = Nothing, keys = WriteKey.confirm model.keys }, Cmd.none, [ Notify Theme.Success (Copy.ended person.name l), Reload ] )

        Removed _ (Err failure) ->
            ( { model | busy = Nothing, keys = WriteKey.confirm model.keys }, Delegates.fetch Got, Notify Theme.Danger (Api.message l (Api.toProblem failure)) :: lost (Err failure) )

        Retry ->
            enter model |> (\( next, cmd ) -> ( next, cmd, [] ))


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
                        people ctx model (Copy.listLabel l) (\p -> Copy.remove p.name l) list.items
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
                            , people ctx model (Copy.actFor l) (\p -> Copy.stepDown p.name l) list.actsFor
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
        , Button.view [ Button.id "delegate-add", Button.icon Icon.plus, Button.onClick Add, Button.loading (model.busy == Just ""), Button.settings ctx.settings ] (Copy.add l)
        ]


people : Context -> Model -> String -> (Person -> String) -> List Person -> Html Msg
people ctx model label action list =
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
                    , ListItem.id ("delegate-row-" ++ Ui.domId p.email)
                    , ListItem.trailing
                        (if List.member "calendar.write" ctx.permissions then
                            [ Button.iconOnly
                                [ Button.small
                                , Button.ghost
                                , Button.id ("delegate-remove-" ++ Ui.domId p.email)
                                , Button.onClick (Remove p)
                                , Button.loading (model.busy == Just p.email)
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
