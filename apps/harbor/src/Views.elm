module Views exposing (Env, Model, Msg(..), Result_(..), attributes, body, init, received, sync)

{-| The saved views of a list, kept by the server (`P/views/{list}`): the person's own, and the ones
the whole organisation has, which are locked and named in the language of the person. A list page
calls `sync` with every step of its `ServerList` and gives the reply to `received`.
-}

import Api
import Copy.Find as T
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.Settings exposing (Settings)


{-| What a list page needs to talk to the server; `seed` starts the ids of its changes.
-}
type alias Env =
    { scope : String -> String, locale : Locale, seed : String }


{-| `locale`: the language the views were asked for in; the names of the shared ones follow it. `turn` is
the number of the latest question, read or save, and only its answer counts. `saving`: that question is a save.
-}
type alias Model =
    { locale : Maybe Locale, state : Remote (), turn : Int, saving : Bool }


type Msg
    = Loaded Int (Result Remote.Problem (List SavedView))
    | Stored Int (Result Remote.Problem (List SavedView))
    | Retry


type Result_
    = Show (List SavedView)
    | Again
    | Stay
    | SignedOut


init : Model
init =
    { locale = Nothing, state = Remote.NotAsked, turn = 0, saving = False }


{-| Stores what the step wants kept, or reads the views when this language has none yet.
`save` is `step.save` and `all` the views of the list after the step. A save replaces the whole list, so
none is sent before the views have come, and they are not read while a save is on its way.
-}
sync : Env -> String -> Maybe (List SavedView) -> List SavedView -> Model -> ( Model, Cmd Msg )
sync env list save all model =
    let
        turn =
            model.turn + 1
    in
    case ( save, Remote.toMaybe model.state ) of
        ( Just changed, Just () ) ->
            ( { model | turn = turn, saving = True }
            , Api.change (env.seed ++ "-views-" ++ list ++ "-" ++ String.fromInt turn)
                "PUT"
                (env.scope ("views/" ++ list))
                (Just (body changed all))
                (decoder env.locale)
                (Stored turn)
            )

        _ ->
            if model.locale == Just env.locale || model.saving then
                ( model, Cmd.none )

            else
                ( { model | locale = Just env.locale, state = Remote.Loading, turn = turn }
                , Api.get (env.scope ("views/" ++ list)) (decoder env.locale) (Loaded turn)
                )


{-| What is kept: the person's own views (a step gives the locked ones too), and which of them all is the default.
-}
body : List SavedView -> List SavedView -> E.Value
body changed all =
    E.object
        [ ( "views", E.list SavedViews.encode (List.filter (not << .isLocked) changed) )
        , ( "default", E.string (defaultOf all) )
        ]


{-| `Show`: give the views to the list. `Again`: run `sync` once more. After a save that was refused or not
answered the list keeps what the person made, and says that it may not be what is kept: Retry reads the stored views
again, and the next save sends them all.
-}
received : Msg -> Model -> ( Model, Result_ )
received msg model =
    case msg of
        Retry ->
            ( { model | locale = Nothing }, Again )

        Loaded turn result ->
            answered turn result Show model

        Stored turn result ->
            -- The language may have changed while the save was on its way.
            answered turn result (\_ -> Again) model


answered : Int -> Result Remote.Problem (List SavedView) -> (List SavedView -> Result_) -> Model -> ( Model, Result_ )
answered turn result good model =
    case result of
        Ok views ->
            if turn == model.turn then
                ( { model | state = Remote.Loaded (), saving = False }, good views )

            else
                ( model, Stay )

        Err failure ->
            if turn == model.turn || Api.endsSession failure then
                failed failure { model | saving = False }

            else
                ( model, Stay )


failed : Remote.Problem -> Model -> ( Model, Result_ )
failed failure model =
    if Api.endsSession failure then
        -- The one who signs in reads them again.
        ( { model | locale = Nothing, state = Remote.NotAsked }, SignedOut )

    else
        ( { model | state = Remote.settle model.state (Err failure) }, Stay )


attributes : Settings -> (Msg -> msg) -> Model -> List (SavedViews.Attribute msg)
attributes settings toMsg model =
    [ SavedViews.settings settings, SavedViews.remote model.state, SavedViews.onRetry (toMsg Retry) ]


{-| The default view: the key of a shared one, the name of an own one.
-}
defaultOf : List SavedView -> String
defaultOf views =
    views
        |> List.filter .isDefault
        |> List.head
        |> Maybe.map (\view -> Maybe.withDefault view.name view.key)
        |> Maybe.withDefault ""


decoder : Locale -> Decoder (List SavedView)
decoder locale =
    D.map3 (\shared own default -> List.map (\view -> { view | isDefault = default /= "" && Maybe.withDefault view.name view.key == default }) (shared ++ own))
        (D.field "shared" (D.list (sharedDecoder locale)))
        (D.field "views" (D.list SavedViews.decoder))
        (D.field "default" D.string)


sharedDecoder : Locale -> Decoder SavedView
sharedDecoder locale =
    D.map4
        (\key en nb params ->
            SavedViews.savedView (Locale.pick locale { en = en, nb = nb }) Rule.emptyGroup
                |> SavedViews.withParams params
                |> SavedViews.withKey ("shared:" ++ key)
                |> SavedViews.withNote (T.sharedView locale)
                |> SavedViews.asShared
                |> SavedViews.asLocked
        )
        (D.field "key" D.string)
        (D.field "en" D.string)
        (D.field "nb" D.string)
        (D.field "params" (D.keyValuePairs D.string))
