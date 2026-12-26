module Page.MyStop.Uploads exposing (Entry, Phase(..), Unstored, cancel, dropUnstored, fromFiles, map, mapCurrent, toUpload, tracker, unstored)

{-| The files on their way to a stop: how far each has come, and the ticket that lets the page ignore the
answer of an upload that was cancelled or started again. `unstored` are the files the driver chose that
the server does not have: the page asks before a recording leaves them behind.
-}

import Api exposing (Failure)
import File exposing (File)
import Http
import Klar.UploadQueue as UploadQueue


type alias Entry =
    { id : Int, file : File, phase : Phase, ticket : Int }


type Phase
    = Waiting
    | Sending Int
    | Broken Failure
    | Dropped


{-| A file that would be lost: its name, and why it is not stored (nothing while it is on its way).
-}
type alias Unstored =
    { name : String, why : Maybe Failure }


fromFiles : Int -> List File -> List Entry
fromFiles nextId files =
    List.indexedMap (\i f -> { id = nextId + i, file = f, phase = Waiting, ticket = 0 }) files


tracker : Int -> String
tracker id =
    "stop-upload-" ++ String.fromInt id


{-| The files that a recording made now would lose. One the driver cancelled is given up already, and one the
stop holds from before is stored.
-}
unstored : List { a | phase : Phase, name : String } -> List Unstored
unstored =
    List.filterMap
        (\e ->
            case e.phase of
                Dropped ->
                    Nothing

                Broken f ->
                    if f.code == "duplicateFile" then
                        Nothing

                    else
                        Just { name = e.name, why = Just f }

                _ ->
                    Just { name = e.name, why = Nothing }
        )


{-| Give up every file that is not stored: the requests stop, and an answer on its way is ignored.
-}
dropUnstored : List Entry -> ( List Entry, Cmd msg )
dropUnstored entries =
    ( List.map cancel entries, Cmd.batch (List.map (.id >> tracker >> Http.cancel) entries) )


cancel : Entry -> Entry
cancel e =
    { e | phase = Dropped, ticket = e.ticket + 1 }


map : Int -> (Entry -> Entry) -> List Entry -> List Entry
map id change =
    changeWhere (\e -> e.id == id) change


mapCurrent : Int -> Int -> (Entry -> Entry) -> List Entry -> List Entry
mapCurrent id ticket change =
    changeWhere (\e -> e.id == id && e.ticket == ticket) change


changeWhere : (Entry -> Bool) -> (Entry -> Entry) -> List Entry -> List Entry
changeWhere chosen change =
    List.map
        (\e ->
            if chosen e then
                change e

            else
                e
        )


toUpload : Entry -> UploadQueue.Upload Int
toUpload e =
    UploadQueue.upload { id = e.id, file = { name = File.name e.file, size = File.size e.file, mime = File.mime e.file } }
        |> UploadQueue.withStatus
            (case e.phase of
                Waiting ->
                    UploadQueue.pending

                Sending sent ->
                    UploadQueue.transferring { sent = sent, total = Just (File.size e.file) }

                Broken f ->
                    UploadQueue.failed (Api.failureProblem f)

                Dropped ->
                    UploadQueue.cancelled
            )
