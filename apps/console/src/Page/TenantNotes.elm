module Page.TenantNotes exposing (Model, Msg, enter, init, update, view)

{-| The internal notes of one organisation (the Notes tab of screen 7): a `CommentThread` that
only Fjordbase staff see. A failed post keeps the draft; a topic can be resolved.
-}

import Api
import Api.Admin as Admin exposing (Note)
import Context exposing (Context, Out(..))
import Copy.Admin as Texts
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Transport
import Ui


type alias Model =
    { tenantId : Int
    , notes : Remote (List Note)
    , thread : Thread.State
    , sending : Bool
    , problem : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int (Result Remote.Problem (List Note))
    | Retry
    | ThreadMsg Thread.Msg
    | Post (Thread.Submission Int)
    | Posted (Thread.Submission Int) (KlarApi.Reply (List Note))
    | Resolve Int Bool
    | Resolved (KlarApi.Reply (List Note))


init : Model
init =
    { tenantId = 0
    , notes = Remote.NotAsked
    , thread = Thread.init "tenant-notes"
    , sending = False
    , problem = Nothing
    , keys = KlarApi.keys ""
    }


path : Int -> String
path id =
    "/api/tenants/" ++ String.fromInt id ++ "/notes"


fetch : Context -> Int -> Cmd Msg
fetch context id =
    Transport.send (Settings.locale context.settings) (KlarApi.get (path id) Admin.notesDecoder) (Got id)


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        next =
            if model.tenantId == id then
                { model | notes = Remote.refresh model.notes }

            else
                { init | tenantId = id, notes = Remote.Loading, keys = KlarApi.keys "" }
    in
    ( next, fetch context id, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        failure f =
            if KlarApi.sessionEnded f then
                [ SessionEnded ]

            else
                []

        -- the button that posts is disabled while it does, and the focus went with it
        writeOn =
            FocusOn "tenant-notes-draft"
    in
    case msg of
        Got id result ->
            if id /= model.tenantId then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok notes ->
                        ( { model | notes = Remote.settle model.notes (Ok notes) }, Cmd.none, [] )

                    Err f ->
                        ( { model | notes = Remote.settle model.notes (Err f) }, Cmd.none, failure f )

        Retry ->
            ( { model | notes = Remote.refresh model.notes }, fetch context model.tenantId, [] )

        ThreadMsg inner ->
            let
                ( thread, cmd ) =
                    Thread.update inner model.thread
            in
            ( { model | thread = thread }, Cmd.map ThreadMsg cmd, [] )

        Post submission ->
            if model.sending then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, request ) =
                        Context.write context
                            { method = "POST"
                            , url = path model.tenantId
                            , body =
                                Just
                                    (Encode.object
                                        [ ( "body", Encode.string (Thread.submissionBody submission) )
                                        , ( "parentId", Encode.int (Thread.submissionParent submission |> Maybe.withDefault 0) )
                                        ]
                                    )
                            }
                            Admin.notesDecoder
                            model.keys
                in
                ( { model | sending = True, problem = Nothing, keys = keys }
                , Transport.send locale request (Posted submission)
                , []
                )

        Posted submission reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | sending = False, keys = keys }
            in
            case result of
                Ok notes ->
                    ( { settled | notes = Remote.Loaded notes, thread = Thread.acknowledge submission settled.thread }
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.noteAdd locale), writeOn ]
                    )

                Err f ->
                    ( { settled | problem = Just (Api.message locale f) }, Cmd.none, writeOn :: failure f )

        Resolve id flag ->
            let
                ( keys, request ) =
                    Context.writeAnew context
                        { method = "POST"
                        , url = path model.tenantId ++ "/resolve"
                        , body = Just (Encode.object [ ( "noteId", Encode.int id ), ( "resolved", Encode.bool flag ) ])
                        }
                        Admin.notesDecoder
                        model.keys
            in
            ( { model | keys = keys }, Transport.send locale request Resolved, [] )

        Resolved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok notes ->
                    ( { settled | notes = Remote.Loaded notes }, Cmd.none, [] )

                Err f ->
                    ( settled, Cmd.none, failure f )


comment : Note -> Thread.Comment Int
comment note =
    let
        base =
            Thread.comment { id = note.id, author = note.authorName, body = note.body, at = note.at }
                |> Thread.resolved note.resolved
                |> Thread.internal True

        threaded =
            if note.parentId == 0 then
                base

            else
                Thread.replyTo note.parentId base
    in
    case note.editedAt of
        Just at ->
            if note.parentId == 0 then
                threaded

            else
                Thread.edited at threaded

        Nothing ->
            threaded


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        canWrite =
            Context.can context "tenant.update"

        writing =
            if canWrite then
                [ Thread.onSubmit Post, Thread.sending model.sending, Thread.errorMaybe model.problem, Thread.onResolve Resolve ]

            else
                []
    in
    { header = Ui.pageHeader { title = Texts.notesTitle locale, subtitle = Texts.notesIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ Thread.view ThreadMsg
                ([ Thread.onRetry Retry, Thread.settings context.settings ] ++ writing)
                { label = Texts.noteLabel locale
                , ids = Ids.int
                , comments = Remote.map (List.map comment) model.notes
                }
                model.thread
            ]
    }
