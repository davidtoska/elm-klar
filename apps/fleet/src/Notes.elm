module Notes exposing (Model, Msg, failure, init, open, reload, update, view)

{-| The internal notes of a record (D6), used by the exception pane and by the order's Overview:
everyone who may read the record reads them, `note.write` adds one. A note may
answer another one. A draft stays through a refresh and a refused save.
-}

import Api exposing (Failure)
import Api.Notes as Notes exposing (Note)
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Notes as Words
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Text as Text
import Ui


type alias Model =
    { entity : String
    , record : Int
    , notes : Remote (List Note)
    , thread : Thread.State
    , busy : Bool
    , problem : Maybe Failure
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = Got Int (Result Failure (List Note))
    | ThreadMsg Thread.Msg
    | Post (Thread.Submission Int)
    | Posted Int (Thread.Submission Int) (Result Failure (List Note))
    | Retry
    | Focused


{-| `init "order" seed`: no record yet, nothing asked.
-}
init : String -> String -> Model
init entity seed =
    { entity = entity
    , record = 0
    , notes = Remote.NotAsked
    , thread = Thread.init (threadId entity)
    , busy = False
    , problem = Nothing
    , attempt = Nothing
    , seed = seed
    , counter = 0
    }


threadId : String -> String
threadId entity =
    entity ++ "-notes"


{-| Show the notes of a record. Another record starts afresh; the same one keeps its draft.
-}
open : Int -> Model -> ( Model, Cmd Msg )
open id model =
    if id == model.record then
        reload model

    else
        let
            fresh =
                init model.entity model.seed
        in
        ( { fresh | record = id, notes = Remote.Loading, counter = model.counter }, load { fresh | record = id } )


reload : Model -> ( Model, Cmd Msg )
reload model =
    if model.record == 0 then
        ( model, Cmd.none )

    else
        ( { model | notes = Remote.refresh model.notes }, load model )


load : Model -> Cmd Msg
load model =
    Api.get ("/api/notes?entity=" ++ model.entity ++ "&id=" ++ String.fromInt model.record) Notes.decoder (Got model.record)


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        Posted _ _ (Err f) ->
            Just f

        _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got id result ->
            if id == model.record then
                ( { model | notes = Remote.settle model.notes (Result.mapError Api.failureProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        ThreadMsg inner ->
            Thread.update inner model.thread |> Tuple.mapBoth (\thread -> { model | thread = thread }) (Cmd.map ThreadMsg)

        Post sent ->
            let
                body =
                    E.object [ ( "entity", E.string model.entity ), ( "id", E.int model.record ), ( "body", E.string (Thread.submissionBody sent) ), ( "replyTo", Thread.submissionParent sent |> Maybe.map E.int |> Maybe.withDefault E.null ) ]

                ( key, attempt ) =
                    Ui.attemptKey (model.seed ++ "-note-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
            in
            if model.busy then
                ( model, Cmd.none )

            else
                ( { model | busy = True, problem = Nothing, counter = model.counter + 1, attempt = attempt }
                , Api.send "POST" "/api/notes" (Just key) (Just body) Notes.decoder (Posted model.record sent)
                )

        Posted id sent result ->
            if id /= model.record then
                ( model, Cmd.none )

            else
                let
                    -- the button that was pressed was disabled meanwhile and lost the focus: the field takes it, empty
                    -- for the next note, or with the note that was not saved
                    toField =
                        Klar.focus (threadId model.entity ++ "-draft") Focused
                in
                case result of
                    Ok notes ->
                        ( { model | busy = False, attempt = Ui.attemptAnswered Nothing model.attempt, notes = Remote.Loaded notes, thread = Thread.acknowledge sent model.thread }, toField )

                    Err f ->
                        ( { model | busy = False, attempt = Ui.attemptAnswered (Just f) model.attempt, problem = Just f }, toField )

        Retry ->
            reload model

        Focused ->
            ( model, Cmd.none )


view : Context -> Bool -> Model -> Html Msg
view ctx canWrite model =
    let
        thread =
            Thread.view ThreadMsg
                (List.concat
                    [ [ Thread.maxLength 2000
                      , Thread.sending model.busy
                      , Thread.errorMaybe (Maybe.map (Failure.text ctx.locale) model.problem)
                      , Thread.onRetry Retry
                      , Thread.settings ctx.settings
                      ]
                    , if canWrite then
                        [ Thread.onSubmit Post ]

                      else
                        []
                    ]
                )
                { label = Words.title ctx.locale
                , ids = Ids.int
                , comments = Remote.map (List.map comment) model.notes
                }
                model.thread
    in
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading (Words.title ctx.locale)
        , if not canWrite && Remote.toMaybe model.notes == Just [] then
            Text.muted (Words.none ctx.locale)

          else
            thread
        ]


comment : Note -> Thread.Comment Int
comment note =
    Thread.comment { id = note.id, author = note.author, body = note.body, at = note.at }
        |> (Maybe.map Thread.replyTo note.replyTo |> Maybe.withDefault identity)
