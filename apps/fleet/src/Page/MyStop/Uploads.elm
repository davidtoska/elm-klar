module Page.MyStop.Uploads exposing (Entry, fromFiles, map, mapCurrent, toUpload, tracker)

{-| The files on their way to a stop: what the queue shows of them, and the ticket that lets the
page ignore the answer of an upload that was cancelled or started again.
-}

import File exposing (File)
import Klar.UploadQueue as UploadQueue


type alias Entry =
    { id : Int, file : File, status : UploadQueue.Status, ticket : Int }


fromFiles : Int -> List File -> List Entry
fromFiles nextId files =
    List.indexedMap (\i f -> { id = nextId + i, file = f, status = UploadQueue.pending, ticket = 0 }) files


tracker : Int -> String
tracker id =
    "stop-upload-" ++ String.fromInt id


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
        |> UploadQueue.withStatus e.status
