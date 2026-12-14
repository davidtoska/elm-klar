module Palette exposing (Model, Msg(..), init, open, update)

{-| The command palette's state and the services it finds while the person types.
-}

import Api exposing (Failure)
import Api.Catalogue as Catalogue exposing (ServiceRow)
import Context exposing (Out(..))
import Json.Decode as D
import Klar.CommandPalette as CommandPalette
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Url.Builder


type alias Model =
    { state : CommandPalette.State
    , hits : Remote (List ServiceRow)
    }


type Msg
    = Inner CommandPalette.Msg
    | GotHits String (Result Failure (List ServiceRow))


init : Model
init =
    { state = CommandPalette.init "palette", hits = Remote.NotAsked }


open : Model -> ( Model, Cmd Msg )
open model =
    let
        -- klar-lint: verified the palette opens from the shell's search field and a shortcut; "" returns focus to the element that had it (Klar.CommandPalette docs)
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
                    CommandPalette.query state
            in
            if text == CommandPalette.query model.state then
                ( { model | state = state }, Cmd.map Inner cmd, [] )

            else if String.isEmpty text then
                ( { state = state, hits = Remote.NotAsked }, Cmd.map Inner cmd, [] )

            else
                ( { state = state, hits = Remote.Loading }
                , Cmd.batch
                    [ Cmd.map Inner cmd
                    , Api.get locale
                        ("/services" ++ Url.Builder.toQuery [ Url.Builder.string "q" text, Url.Builder.int "pageSize" 8 ])
                        (D.field "items" (D.list Catalogue.serviceRowDecoder))
                        (GotHits text)
                    ]
                , []
                )

        GotHits asked result ->
            if asked /= CommandPalette.query model.state then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok rows ->
                        ( { model | hits = Remote.Loaded rows }, Cmd.none, [] )

                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | hits = Remote.Failed (Api.toProblem failure) }, Cmd.none, [] )
