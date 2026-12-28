module Attach exposing (Msg, State, after, blocker, clear, hasFiles, ids, init, isOpen, load, show, subscriptions, update, view)

{-| The files that wait to be sent with a reply or a new ticket (S41), around
`Klar.UploadQueue` (RECIPES recipe 9). A chosen file is uploaded at once and gets the
server's id; the form that owns this state sends the ids with its own save. A file the server
refused, or one whose upload was cancelled, stays as a row with Retry and Remove.

`owner` names the form ("t12" for ticket 12, "new" for the new-ticket form). It travels with
every request, so an answer that arrives after the person moved to another ticket changes
nothing there; the file is then an unsent file of the first ticket and comes back with it.

-}

import Api
import Api.Attachments as Attachments exposing (Attachment)
import Copy.Attach as Copy
import File exposing (File)
import Html exposing (Html)
import Http
import Klar
import Klar.Api as KlarApi
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.UploadQueue as UploadQueue


type alias State =
    { keys : KlarApi.Keys
    , owner : String
    , ticket : Maybe Int
    , queue : UploadQueue.State
    , entries : List Entry
    , next : Int
    , open : Bool
    }


{-| One row. `file` is Nothing for a file that came back from the server with the draft.
`attempt` counts the uploads of the row: an answer to an older attempt is dropped.
-}
type alias Entry =
    { id : Int
    , info : UploadQueue.FileInfo
    , file : Maybe File
    , key : String
    , attempt : Int
    , stored : Maybe Int
    , failed : Bool
    , status : UploadQueue.Status
    }


type Msg
    = QueueMsg UploadQueue.Msg
    | Add (List File)
    | Retry Int
    | Progress Int Int Http.Progress
    | Uploaded String Int Int (Result Remote.Problem Attachment)
    | Cancel Int
    | Remove Int
    | Removed (KlarApi.Reply ())
    | NoOp


init : KlarApi.Keys -> String -> Maybe Int -> State
init keys owner ticket =
    { keys = keys
    , owner = owner
    , ticket = ticket
    , queue = UploadQueue.init (queueId owner)
    , entries = []
    , next = 1
    , open = False
    }


{-| The DOM id of the queue, also where focus goes when a row's button disappears.
-}
queueId : String -> String
queueId owner =
    if owner == "new" then
        "new-ticket-files"

    else
        "reply-files"


{-| My unsent files of the ticket, as the ticket answer lists them.
-}
load : List Attachment -> State -> State
load unsent state =
    let
        entry i file =
            { id = state.next + i
            , info = { name = file.name, size = file.size, mime = file.mime }
            , file = Nothing
            , key = ""
            , attempt = 0
            , stored = Just file.id
            , failed = False
            , status = UploadQueue.completed
            }
    in
    { state | entries = List.indexedMap entry unsent, next = state.next + List.length unsent, open = not (List.isEmpty unsent) }


{-| The queue goes on from an earlier one: with its keys, and with row numbers that no answer to a row of
the earlier one can be taken for.
-}
after : State -> State -> State
after earlier state =
    { state | keys = earlier.keys, next = max state.next earlier.next }


{-| After the files were sent.
-}
clear : State -> State
clear state =
    { state | entries = [], queue = UploadQueue.clear state.queue, open = False }


show : State -> ( State, Cmd Msg )
show state =
    ( { state | open = True }, Klar.focus (queueId state.owner ++ "-choose") NoOp )


isOpen : State -> Bool
isOpen state =
    state.open


hasFiles : State -> Bool
hasFiles state =
    not (List.isEmpty state.entries && List.isEmpty (UploadQueue.files state.queue))


{-| The server's ids of the uploaded files, in the order they were added.
-}
ids : State -> List Int
ids state =
    List.filterMap .stored state.entries


{-| Why the form cannot be sent yet: a file on its way, one that failed, or one that was chosen
together with a refused file and still waits for the person to add it.
-}
blocker : Locale -> State -> Maybe String
blocker l state =
    if List.any .failed state.entries then
        Just (Copy.stillFailed l)

    else if List.any (\e -> e.stored == Nothing) state.entries then
        Just (Copy.stillUploading l)

    else if not (List.isEmpty (UploadQueue.files state.queue)) then
        Just (Copy.notAdded l { waiting = List.map .name (UploadQueue.files state.queue), refused = List.map (Tuple.first >> .name) (UploadQueue.rejected state.queue) })

    else
        Nothing


subscriptions : State -> Sub Msg
subscriptions state =
    state.entries
        |> List.filter (\e -> e.stored == Nothing && not e.failed)
        |> List.map (\e -> Http.track (tracker state e) (Progress e.id e.attempt))
        |> Sub.batch


tracker : State -> Entry -> String
tracker state entry =
    "file-" ++ state.owner ++ "-" ++ String.fromInt entry.id ++ "-" ++ String.fromInt entry.attempt


{-| The `Bool` says the session has ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    let
        focusQueue =
            Klar.focus (queueId state.owner) NoOp
    in
    case msg of
        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    UploadQueue.update inner state.queue
            in
            ( { state | queue = queue }, Cmd.map QueueMsg cmd, False )

        Add files ->
            let
                -- Every file gets its own key, and keeps it for the retries.
                add file ( before, added ) =
                    let
                        ( next, key ) =
                            KlarApi.newKey before
                    in
                    ( next
                    , { id = state.next + List.length added
                      , info = { name = File.name file, size = File.size file, mime = File.mime file }
                      , file = Just file
                      , key = key
                      , attempt = 0
                      , stored = Nothing
                      , failed = False
                      , status = UploadQueue.pending
                      }
                        :: added
                    )

                ( keys, reversed ) =
                    List.foldl add ( state.keys, [] ) files

                ( started, cmds ) =
                    List.reverse reversed |> List.map (start l state) |> List.unzip
            in
            ( { state
                | keys = keys
                , entries = state.entries ++ started
                , next = state.next + List.length files
                , queue = UploadQueue.clear state.queue
              }
            , Cmd.batch (Klar.focus (queueId state.owner ++ "-choose") NoOp :: cmds)
            , False
            )

        Retry id ->
            case List.filter (\e -> e.id == id) state.entries of
                entry :: _ ->
                    let
                        ( started, cmd ) =
                            start l state entry
                    in
                    ( mapEntry id (\_ -> started) state, Cmd.batch [ cmd, focusQueue ], False )

                [] ->
                    ( state, Cmd.none, False )

        Progress id attempt progress ->
            case progress of
                Http.Sending { sent, size } ->
                    ( mapEntry id
                        (\e ->
                            if e.attempt == attempt && e.stored == Nothing && not e.failed then
                                { e | status = UploadQueue.transferring { sent = sent, total = Just size } }

                            else
                                e
                        )
                        state
                    , Cmd.none
                    , False
                    )

                Http.Receiving _ ->
                    ( state, Cmd.none, False )

        Uploaded owner id attempt result ->
            if owner /= state.owner then
                ( state, Cmd.none, False )

            else
                ( mapEntry id
                    (\e ->
                        if e.attempt /= attempt then
                            e

                        else
                            case result of
                                Ok file ->
                                    { e
                                        | stored = Just file.id
                                        , status = UploadQueue.completed
                                        , info = { name = file.name, size = file.size, mime = file.mime }
                                    }

                                Err error ->
                                    { e | failed = True, status = UploadQueue.failed error }
                    )
                    state
                , Cmd.none
                , case result of
                    Err error ->
                        KlarApi.sessionEnded error

                    Ok _ ->
                        False
                )

        Cancel id ->
            ( mapEntry id (\e -> { e | attempt = e.attempt + 1, failed = True, status = UploadQueue.cancelled }) state
            , Cmd.batch [ stop id state, focusQueue ]
            , False
            )

        Remove id ->
            let
                ( next, removing ) =
                    case List.filter (\e -> e.id == id) state.entries |> List.filterMap .stored of
                        stored :: _ ->
                            Attachments.remove l stored Removed state

                        [] ->
                            ( state, Cmd.none )
            in
            ( { next | entries = List.filter (\e -> e.id /= id) state.entries }
            , Cmd.batch
                [ stop id state
                , removing
                , UploadQueue.focusNext state.queue Ids.int (List.map toUpload state.entries) id NoOp
                ]
            , False
            )

        Removed reply ->
            -- The row is gone either way: an unsent file nobody sends is deleted by the server
            -- later, and one that is already gone needs nothing.
            let
                ( next, result ) =
                    Api.settle reply state
            in
            ( next
            , Cmd.none
            , case result of
                Err error ->
                    KlarApi.sessionEnded error

                Ok () ->
                    False
            )

        NoOp ->
            ( state, Cmd.none, False )


{-| Start (or start again) the upload of a row, with the row's own key.
-}
start : Locale -> State -> Entry -> ( Entry, Cmd Msg )
start l state entry =
    case entry.file of
        Nothing ->
            ( entry, Cmd.none )

        Just file ->
            let
                next =
                    { entry | attempt = entry.attempt + 1, failed = False, status = UploadQueue.transferring { sent = 0, total = Just entry.info.size } }
            in
            ( next
            , Attachments.upload l
                { key = entry.key, tracker = tracker state next, ticket = state.ticket, file = file }
                (Uploaded state.owner next.id next.attempt)
            )


stop : Int -> State -> Cmd Msg
stop id state =
    state.entries
        |> List.filter (\e -> e.id == id && e.stored == Nothing)
        |> List.map (\e -> Http.cancel (tracker state e))
        |> Cmd.batch


mapEntry : Int -> (Entry -> Entry) -> State -> State
mapEntry id change state =
    { state
        | entries =
            List.map
                (\e ->
                    if e.id == id then
                        change e

                    else
                        e
                )
                state.entries
    }


toUpload : Entry -> UploadQueue.Upload Int
toUpload entry =
    UploadQueue.upload { id = entry.id, file = entry.info } |> UploadQueue.withStatus entry.status


view : Settings -> Bool -> State -> Html Msg
view settings disabled state =
    let
        l =
            Settings.locale settings
    in
    UploadQueue.view QueueMsg
        [ UploadQueue.accept [ ".png", ".jpg", ".jpeg", ".gif", ".webp", ".pdf", ".txt", ".log", ".csv" ]
        , UploadQueue.maxSize 2000000
        , UploadQueue.maxFiles 10
        , UploadQueue.addImmediately
        , UploadQueue.disabled disabled
        , UploadQueue.onRetry Retry
        , UploadQueue.onCancel Cancel
        , UploadQueue.onRemove Remove
        , UploadQueue.settings settings
        ]
        { label = Copy.label l, ids = Ids.int, uploads = List.map toUpload state.entries, onAdd = Add }
        state.queue
