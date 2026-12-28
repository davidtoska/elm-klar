module Page.ListViews exposing (Model, Msg(..), Source, init, keep, open, update, view)

{-| The saved views of a list page, kept on the server per person (`Klar.Api.views` and `saveViews`).
A save writes the whole list, so this module follows the rules of `Klar.Api`: nothing is saved
before the views have come, they are not read while a save is on its way or has failed, and only
the answer to the latest question counts.
-}

import Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.ErrorState as ErrorState
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Rule)
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Settings as Settings exposing (Settings)
import Transport


{-| The name of the list on the server, the views a person starts with, and the views the person can use: one that
asks for what their role may not read is not shown. It is saved with the rest all the same.
-}
type alias Source =
    { list : String
    , builtIn : Locale -> List SavedView
    , usable : SavedView -> Bool
    }


{-| `shown` is the button and its list, `hidden` the views the person has and cannot use. `saving` is the latest save
(`Loaded ()` from the start), `turn` the number of the latest question and `locale` the language the names of the
built-in views are in.
-}
type alias Model =
    { shown : SavedViews.State
    , hidden : List SavedView
    , stored : Remote ()
    , saving : Remote ()
    , turn : Int
    , readLater : Bool
    , locale : Locale
    , keys : KlarApi.Keys
    }


type Msg
    = Read
    | Got Int (Result Remote.Problem (List SavedView))
    | ViewsMsg SavedViews.Msg
    | SaveAgain
    | Saved Int (KlarApi.Reply ())


{-| The id of the button; the ids inside start with it.
-}
init : String -> Model
init id =
    { shown = SavedViews.init id
    , hidden = []
    , stored = Remote.NotAsked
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


{-| Saves what is in the list now, when the views have come.
-}
keep : Source -> Model -> ( Model, Cmd Msg )
keep source model =
    case model.stored of
        Remote.Loaded () ->
            let
                turn =
                    model.turn + 1

                ( keys, request ) =
                    KlarApi.saveViews source.list (everyView model) model.keys
            in
            ( { model | keys = keys, saving = Remote.Loading, turn = turn }
            , Transport.send model.locale request (Saved turn)
            )

        _ ->
            ( model, Cmd.none )


{-| The list as the server has it: the views on the screen, and the hidden ones after them. A name or a default the
person gives now wins over that of a view they cannot see.
-}
everyView : Model -> List SavedView
everyView model =
    let
        shown =
            SavedViews.views model.shown

        taken =
            List.map (.name >> nameKey) shown

        hidden =
            model.hidden |> List.filter (\saved -> not (List.member (nameKey saved.name) taken))
    in
    shown
        ++ (if List.any .isDefault shown then
                List.map (\saved -> { saved | isDefault = False }) hidden

            else
                hidden
           )


nameKey : String -> String
nameKey name =
    String.toLower (String.trim name)


{-| `applied` is the rule of the view the person picked, or an empty rule after "Reset"; `ended` says that the
session is over.
-}
update : Source -> Msg -> Model -> { views : Model, cmd : Cmd Msg, applied : Maybe Rule, ended : Bool }
update source msg model =
    let
        only ( views, cmd ) =
            { views = views, cmd = cmd, applied = Nothing, ended = False }
    in
    case msg of
        Read ->
            only (read source model)

        Got turn result ->
            if turn /= model.turn then
                only ( model, Cmd.none )

            else
                let
                    settled =
                        { model | stored = Remote.settle model.stored (Result.map (\_ -> ()) result) }
                in
                { views =
                    case result of
                        Ok views ->
                            let
                                ( usable, hidden ) =
                                    List.partition source.usable views
                            in
                            { settled | shown = SavedViews.setViews usable model.shown, hidden = hidden }

                        Err _ ->
                            settled
                , cmd = Cmd.none
                , applied = Nothing
                , ended = hasEnded result
                }

        ViewsMsg inner ->
            let
                ( shown, cmd ) =
                    SavedViews.update inner model.shown

                moved =
                    { model | shown = shown }

                ( next, saveCmd ) =
                    if SavedViews.views shown == SavedViews.views model.shown then
                        ( moved, Cmd.none )

                    else
                        keep source moved
            in
            { views = next
            , cmd = Cmd.batch [ Cmd.map ViewsMsg cmd, saveCmd ]
            , applied =
                if SavedViews.revision shown == SavedViews.revision model.shown then
                    Nothing

                else
                    SavedViews.active shown |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup |> Just
            , ended = False
            }

        SaveAgain ->
            only (keep source model)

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
            { views = next, cmd = cmd, applied = Nothing, ended = hasEnded result }


hasEnded : Result Remote.Problem a -> Bool
hasEnded result =
    case result of
        Err problem ->
            KlarApi.sessionEnded problem

        Ok _ ->
            False


{-| The button with the views and, while the last save has failed, what happened and a retry. `rule` is what the
filters on the screen say now.
-}
view : (Msg -> msg) -> { label : String, rule : Rule } -> Settings -> Model -> Html msg
view toMsg config settings model =
    Html.div []
        [ SavedViews.view (ViewsMsg >> toMsg)
            [ SavedViews.currentRule config.rule
            , SavedViews.label config.label
            , SavedViews.remote model.stored
            , SavedViews.onRetry (toMsg Read)
            , SavedViews.settings settings
            ]
            model.shown
        , case model.saving of
            Remote.Failed problem ->
                ErrorState.view
                    [ ErrorState.compact, ErrorState.onRetry (toMsg SaveAgain), ErrorState.settings settings ]
                    (Remote.withTitle (Copy.viewsNotSaved (Settings.locale settings)) problem)

            _ ->
                Html.text ""
        ]
