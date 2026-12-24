module Views exposing (Env, Model, Msg, Result_(..), attributes, init, received, sync)

{-| The saved views of a list, kept by the server (`P/views/{list}`): the person's own, and the ones
the whole organisation has, which are locked and named in the language of the person. A list page
calls `sync` with every step of its `ServerList` and gives the reply to `received`.
-}

import Api exposing (Failure)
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


{-| `locale`: the language the views were asked for in; the names of the shared ones follow it.
-}
type alias Model =
    { locale : Maybe Locale, state : Remote (), sequence : Int }


type Msg
    = Loaded (Result Failure (List SavedView))
    | Stored (Result Failure (List SavedView))
    | Retry


type Result_
    = Show (List SavedView)
    | Again
    | Stay
    | SignedOut


init : Model
init =
    { locale = Nothing, state = Remote.NotAsked, sequence = 0 }


{-| Stores what the step wants kept, or reads the views when this language has none yet.
`save` is `step.save` and `all` the views of the list after the step.
-}
sync : Env -> String -> Maybe (List SavedView) -> List SavedView -> Model -> ( Model, Cmd Msg )
sync env list save all model =
    case save of
        Just own ->
            ( { model | sequence = model.sequence + 1 }
            , Api.change (env.seed ++ "-views-" ++ list ++ "-" ++ String.fromInt (model.sequence + 1))
                "PUT"
                (env.scope ("views/" ++ list))
                (Just (E.object [ ( "views", E.list SavedViews.encode own ), ( "default", E.string (defaultOf all) ) ]))
                (decoder env.locale)
                Stored
            )

        Nothing ->
            if model.locale == Just env.locale then
                ( model, Cmd.none )

            else
                ( { model | locale = Just env.locale, state = Remote.refresh model.state }
                , Api.get (env.scope ("views/" ++ list)) (decoder env.locale) Loaded
                )


{-| `Show`: give the views to the list. `Again`: run `sync` once more. A change the server refused is
read back, so that the list never shows a view that is not kept.
-}
received : Msg -> Model -> ( Model, Result_ )
received msg model =
    case msg of
        Loaded (Ok views) ->
            ( { model | state = Remote.Loaded () }, Show views )

        Stored (Ok _) ->
            ( { model | state = Remote.Loaded () }, Stay )

        Retry ->
            ( { model | locale = Nothing }, Again )

        Loaded (Err failure) ->
            failed failure model

        Stored (Err failure) ->
            failed failure model


failed : Failure -> Model -> ( Model, Result_ )
failed failure model =
    if failure.status == 401 then
        ( model, SignedOut )

    else
        ( { model | state = Remote.settle model.state (Err (Api.failureProblem failure)) }, Stay )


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
