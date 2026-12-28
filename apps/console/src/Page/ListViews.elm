module Page.ListViews exposing (Model, Msg(..), Source, init, keep, open, update, view)

{-| The saved views of a list page, kept on the server per person (`Klar.Api.views` and `saveViews`).
A save writes the whole list, so this module follows the rules of `Klar.Api`: nothing is saved
before the views have come, they are not read while a save is on its way or has failed, and only
the answer to the latest question counts.
-}

import Copy.Tenants as Words
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.ErrorState as ErrorState
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Transport


{-| The name of the list on the server, and the views everybody has.
-}
type alias Source =
    { list : String
    , builtIn : Locale -> List SavedView
    }


{-| `saving` is the latest save (`Loaded ()` from the start), `turn` the number of the latest question
and `locale` the language the names of the built-in views are in.
-}
type alias Model =
    { stored : Remote (List SavedView)
    , saving : Remote ()
    , turn : Int
    , readLater : Bool
    , locale : Locale
    , keys : KlarApi.Keys
    }


type Msg
    = Read
    | Got Int (Result Remote.Problem (List SavedView))
    | SaveAgain
    | Saved Int (KlarApi.Reply ())


init : Model
init =
    { stored = Remote.NotAsked
    , saving = Remote.Loaded ()
    , turn = 0
    , readLater = False
    , locale = Locale.default
    , keys = KlarApi.keys ""
    }


{-| The page was opened. The views are read the first time, after a failure, and again when the built-in
ones have other names in the language of now. The seed is the page's.
-}
open : Source -> Settings -> String -> Model -> ( Model, Cmd Msg )
open source settings seed model =
    let
        locale =
            Settings.locale settings

        names language =
            List.map .name (source.builtIn language)
    in
    case model.stored of
        Remote.NotAsked ->
            read source { model | locale = locale, keys = KlarApi.keys (seed ++ "-views") }

        Remote.Failed _ ->
            read source { model | locale = locale }

        _ ->
            if names locale == names model.locale then
                ( { model | locale = locale }, Cmd.none )

            else
                read source { model | locale = locale }


read : Source -> Model -> ( Model, Cmd Msg )
read source model =
    let
        turn =
            model.turn + 1
    in
    case model.saving of
        Remote.Loaded () ->
            ( { model | stored = Remote.Loading, turn = turn, readLater = False }
            , Transport.send model.locale (KlarApi.views source.list (source.builtIn model.locale)) (Got turn)
            )

        _ ->
            ( { model | readLater = True }, Cmd.none )


{-| The `save` of a step of the list, when it has one.
-}
keep : Source -> Maybe (List SavedView) -> Model -> ( Model, Cmd Msg )
keep source changed model =
    case ( changed, model.stored ) of
        ( Just all, Remote.Loaded _ ) ->
            let
                turn =
                    model.turn + 1

                ( keys, request ) =
                    KlarApi.saveViews source.list all model.keys
            in
            ( { model | keys = keys, saving = Remote.Loading, turn = turn }
            , Transport.send model.locale request (Saved turn)
            )

        _ ->
            ( model, Cmd.none )


{-| `step` is what the answer does to the list, for the page's own `follow`; `ended` says that the
session is over.
-}
update : Source -> Msg -> ServerList.State id row -> Model -> { views : Model, cmd : Cmd Msg, step : ServerList.Step id row, ended : Bool }
update source msg list model =
    let
        same =
            { state = list, cmd = Cmd.none, requests = [], save = Nothing }

        only ( views, cmd ) =
            { views = views, cmd = cmd, step = same, ended = False }
    in
    case msg of
        Read ->
            only (read source model)

        Got turn result ->
            if turn /= model.turn then
                only ( model, Cmd.none )

            else
                { views = { model | stored = Remote.settle model.stored result }
                , cmd = Cmd.none
                , step = result |> Result.map (\views -> ServerList.setViews views list) |> Result.withDefault same
                , ended = hasEnded result
                }

        SaveAgain ->
            only (keep source (Just (ServerList.savedViews list)) model)

        Saved turn reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }

                saved =
                    { settled | saving = Remote.settle Remote.Loading result }

                ( next, cmd ) =
                    if turn /= model.turn then
                        ( settled, Cmd.none )

                    else if model.readLater && not (Remote.isFailed saved.saving) then
                        read source saved

                    else
                        ( saved, Cmd.none )
            in
            { views = next, cmd = cmd, step = same, ended = hasEnded result }


hasEnded : Result Remote.Problem a -> Bool
hasEnded result =
    case result of
        Err problem ->
            KlarApi.sessionEnded problem

        Ok _ ->
            False


{-| The button with the views, called what the page calls it and at the end of the page's header, and, while
the last save has failed, what happened and a retry.
-}
view : { label : Locale -> String, list : ServerList.Msg row -> msg, views : Msg -> msg } -> Settings -> Model -> ServerList.State id row -> Html msg
view config settings model list =
    let
        locale =
            Settings.locale settings
    in
    Html.div []
        [ ServerList.viewSavedViews config.list
            [ SavedViews.label (config.label locale)
            , SavedViews.remote model.stored
            , SavedViews.onRetry (config.views Read)
            , SavedViews.alignEnd
            , SavedViews.settings settings
            ]
            list
        , case model.saving of
            Remote.Failed problem ->
                ErrorState.view
                    [ ErrorState.compact, ErrorState.onRetry (config.views SaveAgain), ErrorState.settings settings ]
                    (Remote.withTitle (Words.viewsNotSaved locale) problem)

            _ ->
                Html.text ""
        ]
