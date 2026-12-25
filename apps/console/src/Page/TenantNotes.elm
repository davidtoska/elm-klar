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
import Klar.CommentThread as Thread
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Ui


type alias Model =
    { tenantId : Int
    , notes : Remote (List Note)
    , thread : Thread.State
    , sending : Bool
    , problem : Maybe String
    , keys : Api.Keys
    }


type Msg
    = Got Int (Result Api.Failure (List Note))
    | Retry
    | ThreadMsg Thread.Msg
    | Post (Thread.Submission Int)
    | Posted (Thread.Submission Int) (Result Api.Failure (List Note))
    | Resolve Int Bool
    | Resolved (Result Api.Failure (List Note))


init : Model
init =
    { tenantId = 0
    , notes = Remote.NotAsked
    , thread = Thread.init "tenant-notes"
    , sending = False
    , problem = Nothing
    , keys = Api.initKeys
    }


path : Int -> String
path id =
    "/api/tenants/" ++ String.fromInt id ++ "/notes"


fetch : Context -> Int -> Cmd Msg
fetch context id =
    Api.request
        { locale = Settings.locale context.settings
        , method = "GET"
        , path = path id
        , key = ""
        , body = Nothing
        , decoder = Admin.notesDecoder
        , toMsg = Got id
        }


enter : Context -> Int -> Model -> ( Model, Cmd Msg, List Out )
enter context id model =
    let
        next =
            if model.tenantId == id then
                { model | notes = Remote.refresh model.notes }

            else
                { init | tenantId = id, notes = Remote.Loading, keys = Api.initKeys }
    in
    ( next, fetch context id, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    let
        locale =
            Settings.locale context.settings

        failure f =
            if f.status == 401 then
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
                        ( { model | notes = Remote.settle model.notes (Err (Api.toProblem f)) }, Cmd.none, failure f )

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
                    ( key, keys ) =
                        Api.takeKey context.keySeed model.keys
                in
                ( { model | sending = True, problem = Nothing, keys = keys }
                , Api.request
                    { locale = locale
                    , method = "POST"
                    , path = path model.tenantId
                    , key = key
                    , body =
                        Just
                            (Encode.object
                                [ ( "body", Encode.string (Thread.submissionBody submission) )
                                , ( "parentId", Encode.int (Thread.submissionParent submission |> Maybe.withDefault 0) )
                                ]
                            )
                    , decoder = Admin.notesDecoder
                    , toMsg = Posted submission
                    }
                , []
                )

        Posted submission result ->
            let
                settled =
                    { model | sending = False, keys = Api.settleKey result model.keys }
            in
            case result of
                Ok notes ->
                    ( { settled | notes = Remote.Loaded notes, thread = Thread.acknowledge submission settled.thread }
                    , Cmd.none
                    , [ Notify Theme.Success (Texts.noteAdd locale), writeOn ]
                    )

                Err f ->
                    ( { settled | problem = Just f.message }, Cmd.none, writeOn :: failure f )

        Resolve id flag ->
            let
                ( key, keys ) =
                    Api.takeKey context.keySeed model.keys
            in
            ( { model | keys = keys }
            , Api.request
                { locale = locale
                , method = "POST"
                , path = path model.tenantId ++ "/resolve"
                , key = key
                , body = Just (Encode.object [ ( "noteId", Encode.int id ), ( "resolved", Encode.bool flag ) ])
                , decoder = Admin.notesDecoder
                , toMsg = Resolved
                }
            , []
            )

        Resolved result ->
            let
                settled =
                    { model | keys = Api.settleKey result model.keys }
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
