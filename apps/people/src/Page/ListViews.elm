module Page.ListViews exposing (Model, Msg(..), init, keep, update, view)

{-| The saved views of a list page. They are the application's own: the server knows the views
HR shares with everybody, so they do not use `Klar.Api.views`. A save writes the person's whole
list, so this module follows the same rules: nothing is saved before the views have come, they are
not read while a save is on its way or has failed, and only the answer to the latest question
counts.
-}

import Api
import Api.Leave as Leave
import Context exposing (Context)
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.ErrorState as ErrorState
import Klar.Remote as Remote exposing (Remote)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Ui


{-| `list` is the name of the list on the server, `saving` the latest save (`Loaded ()` from the
start) and `turn` the number of the latest question.
-}
type alias Model =
    { list : String
    , stored : Remote (List SavedView)
    , saving : Remote ()
    , turn : Int
    , keys : KlarApi.Keys
    }


type Msg
    = Read
    | Got Int (Result Remote.Problem (List SavedView))
    | SaveAgain
    | Saved Int (KlarApi.Reply (List SavedView))


{-| What the updates need of the `Context`, which a test cannot build.
-}
type alias Here a =
    { a | settings : Settings, keySeed : String }


{-| The page was opened: the views are read.
-}
init : Here a -> String -> ( Model, Cmd Msg )
init ctx list =
    read ctx
        { list = list
        , stored = Remote.NotAsked
        , saving = Remote.Loaded ()
        , turn = 0
        , keys = Context.keys ctx "views"
        }


address : Model -> String
address model =
    "/api/saved-views?list=" ++ model.list


read : Here a -> Model -> ( Model, Cmd Msg )
read ctx model =
    case model.saving of
        Remote.Loaded () ->
            let
                turn =
                    model.turn + 1
            in
            ( { model | stored = Remote.Loading, turn = turn }
            , Api.get (Settings.locale ctx.settings) (address model) Leave.viewsDecoder (Got turn)
            )

        _ ->
            -- the answer of the save has the list
            ( model, Cmd.none )


{-| The `save` of a step of the list, when it has one. The locked views go along: which of them is
the person's default is part of what is saved.
-}
keep : Here a -> Maybe (List SavedView) -> Model -> ( Model, Cmd Msg )
keep ctx changed model =
    case ( changed, model.stored ) of
        ( Just all, Remote.Loaded _ ) ->
            let
                turn =
                    model.turn + 1

                -- the whole list is put in place: twice is as once, and a second press really runs
                ( keys, cmd ) =
                    Api.writeAnew (Settings.locale ctx.settings)
                        { method = "PUT", url = address model, body = Just (E.list SavedViews.encode all) }
                        Leave.viewsDecoder
                        (Saved turn)
                        model.keys
            in
            ( { model | keys = keys, saving = Remote.Loading, turn = turn }, cmd )

        _ ->
            ( model, Cmd.none )


{-| `step` is what the answer does to the list, for the page's own `follow`; its `save` is always
`Nothing`, since the views came from the server. `ended` says that the session is over.
-}
update : Here a -> Msg -> ServerList.State id row -> Model -> { views : Model, cmd : Cmd Msg, step : ServerList.Step id row, ended : Bool }
update ctx msg list model =
    let
        same =
            { state = list, cmd = Cmd.none, requests = [], save = Nothing }

        only ( views, cmd ) =
            { views = views, cmd = cmd, step = same, ended = False }

        stepOf result =
            case result of
                Ok views ->
                    let
                        step =
                            ServerList.setViews views list
                    in
                    { step | save = Nothing }

                Err _ ->
                    same
    in
    case msg of
        Read ->
            only (read ctx model)

        Got turn result ->
            if turn /= model.turn then
                only ( model, Cmd.none )

            else
                { views = { model | stored = Remote.settle model.stored result }
                , cmd = Cmd.none
                , step = stepOf result
                , ended = Ui.expired result
                }

        SaveAgain ->
            only (keep ctx (Just (ServerList.savedViews list)) model)

        Saved turn reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            if turn == model.turn then
                { views =
                    { settled
                        | saving = Remote.settle Remote.Loading (Result.map (\_ -> ()) result)
                        , stored = result |> Result.map Remote.Loaded |> Result.withDefault model.stored
                    }
                , cmd = Cmd.none
                , step = stepOf result
                , ended = Ui.expired result
                }

            else if model.saving == Remote.Loaded () then
                -- a save from before the views were read, the last visit's say: they may be without it
                let
                    ( again, cmd ) =
                        read ctx settled
                in
                { views = again, cmd = cmd, step = same, ended = Ui.expired result }

            else
                { views = settled, cmd = Cmd.none, step = same, ended = Ui.expired result }


{-| The button with the views and, while the last save has failed, what happened and a retry.
-}
view : Context -> { list : ServerList.Msg row -> msg, views : Msg -> msg } -> Model -> ServerList.State id row -> Html msg
view ctx toMsg model list =
    Html.div []
        [ ServerList.viewSavedViews toMsg.list
            [ SavedViews.label (Ui.pick ctx "Visninger" "Views")
            , SavedViews.remote model.stored
            , SavedViews.onRetry (toMsg.views Read)
            , SavedViews.settings ctx.settings
            ]
            list
        , case model.saving of
            Remote.Failed problem ->
                ErrorState.view
                    [ ErrorState.compact, ErrorState.onRetry (toMsg.views SaveAgain), ErrorState.settings ctx.settings ]
                    (Remote.withTitle (Ui.pick ctx "Visningene ble ikke lagret" "The views were not saved") problem)

            _ ->
                Html.text ""
        ]
