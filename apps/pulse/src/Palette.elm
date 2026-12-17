module Palette exposing (Model, Msg(..), init, open, update)

{-| The command palette's state and what `/api/search` finds while the person types (services, incidents, rules).
-}

import Api exposing (Failure)
import Api.Search as Search exposing (Answer)
import Context exposing (Out(..))
import Klar.CommandPalette as CommandPalette
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)


type alias Model =
    { state : CommandPalette.State
    , hits : Remote Answer
    }


type Msg
    = Inner CommandPalette.Msg
    | GotHits String (Result Failure Answer)


init : Model
init =
    { state = CommandPalette.init "palette", hits = Remote.NotAsked }


open : Model -> ( Model, Cmd Msg )
open model =
    let
        ( state, cmd ) =
            CommandPalette.open "" model.state
    in
    ( { state = state, hits = Remote.NotAsked }, Cmd.map Inner cmd )


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update locale msg model =
    case msg of
        Inner inner ->
            let
                ( state, cmd ) =
                    CommandPalette.update inner model.state

                text =
                    String.trim (CommandPalette.query state)
            in
            if CommandPalette.query state == CommandPalette.query model.state then
                ( { model | state = state }, Cmd.map Inner cmd, [] )

            else if String.isEmpty text then
                ( { state = state, hits = Remote.NotAsked }, Cmd.map Inner cmd, [] )

            else
                ( { state = state, hits = Remote.Loading }
                , Cmd.batch [ Cmd.map Inner cmd, Search.request locale text (GotHits (CommandPalette.query state)) ]
                , []
                )

        GotHits asked result ->
            if asked /= CommandPalette.query model.state then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | hits = Remote.Loaded answer }, Cmd.none, [] )

                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | hits = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )
