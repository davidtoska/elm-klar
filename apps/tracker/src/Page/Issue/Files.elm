module Page.Issue.Files exposing
    ( Model
    , Msg
    , init
    , load
    , overlay
    , subscriptions
    , update
    , view
    )

{-| The attachments of an issue: the files as download links, and a queue that sends new ones. A
chosen file is sent at once, with progress and cancel; a retry sends the same Idempotency-Key, so a
file whose answer was lost is stored once. The block has its own state and its own loading: a
failure here leaves the issue as it is.
-}

import Api
import Context exposing (Context, Out(..))
import Copy
import Copy.Discussion as Discussion
import Copy.Files as T
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Decode as D
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Time
import Ui


type alias Attachment =
    { id : Int, name : String, size : Int, by : String, at : Time.Posix, canDelete : Bool }


type alias Listing =
    { items : List Attachment, maxCount : Int, maxBytes : Int }


type alias Entry =
    { id : Int, file : File, key : String, status : UploadQueue.Status, ticket : Int }


type alias Model =
    { issue : Int
    , files : Remote Listing
    , queue : UploadQueue.State
    , uploads : List Entry
    , nextId : Int
    , confirm : ConfirmDialog.State
    , target : Maybe Attachment
    , keys : KlarApi.Keys
    }


type Msg
    = NoOp
    | Got Int (Result Remote.Problem Listing)
    | Reload
    | QueueMsg UploadQueue.Msg
    | Add (List File)
    | Start Int
    | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Remote.Problem Attachment)
    | Cancel Int
    | Remove Int
    | AskDelete Attachment
    | ConfirmMsg ConfirmDialog.Msg
    | Delete
    | Deleted (KlarApi.Reply ())


init : String -> Model
init prefix =
    { issue = 0
    , files = Remote.NotAsked
    , queue = UploadQueue.init queueId
    , uploads = []
    , nextId = 1
    , confirm = ConfirmDialog.init "issue-file-delete"
    , target = Nothing
    , keys = KlarApi.keys prefix
    }


queueId : String
queueId =
    "issue-files"


{-| Ask for the files of an issue; the page calls it when the issue is known.
-}
load : Int -> Model -> ( Model, Cmd Msg )
load issue model =
    ( { model | issue = issue, files = Remote.refresh model.files }
    , Api.get ("issues/" ++ String.fromInt issue ++ "/attachments") listing (Got issue)
    )


listing : D.Decoder Listing
listing =
    D.map3 Listing (D.field "items" (D.list attachment)) (D.field "maxCount" D.int) (D.field "maxBytes" D.int)


attachment : D.Decoder Attachment
attachment =
    D.map6 Attachment
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "size" D.int)
        (D.field "createdByName" D.string)
        (D.field "createdAt" Api.momentDecoder)
        (D.field "canDelete" D.bool)


tracker : Int -> String
tracker id =
    "issue-file-" ++ String.fromInt id


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch (List.map (\e -> Http.track (tracker e.id) (Progress e.id e.ticket)) model.uploads)


ended : Remote.Problem -> List Out
ended problem =
    if KlarApi.sessionEnded problem then
        [ SessionEnded ]

    else
        []


update : Msg -> Model -> ( Model, Cmd Msg, List Out )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, [] )

        Reload ->
            quiet (load model.issue model)

        Got issue result ->
            if issue == model.issue then
                ( { model | files = Remote.settle model.files result }
                , Cmd.none
                , outsOf result
                )

            else
                ( model, Cmd.none, [] )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    UploadQueue.update inner model.queue
            in
            quiet ( { model | queue = queue }, Cmd.map QueueMsg cmd )

        Add files ->
            let
                ( keys, entries ) =
                    List.foldl
                        (\file ( from, made ) ->
                            let
                                ( next, key ) =
                                    KlarApi.newKey from
                            in
                            ( next, made ++ [ { id = model.nextId + List.length made, file = file, key = key, status = UploadQueue.pending, ticket = 0 } ] )
                        )
                        ( model.keys, [] )
                        files

                added =
                    { model | uploads = model.uploads ++ entries, nextId = model.nextId + List.length files, queue = UploadQueue.clear model.queue, keys = keys }
            in
            List.foldl (\entry ( m, cmds ) -> start entry.id m |> Tuple.mapSecond (\cmd -> cmd :: cmds)) ( added, [] ) entries
                |> Tuple.mapSecond (\cmds -> Cmd.batch (Klar.focus (queueId ++ "-choose") NoOp :: cmds))
                |> quiet

        Start id ->
            start id model |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus queueId NoOp ]) |> quiet

        Progress id ticket (Http.Sending s) ->
            quiet ( mapCurrent id ticket (\e -> { e | status = UploadQueue.transferring { sent = s.sent, total = Just s.size } }) model, Cmd.none )

        Progress _ _ (Http.Receiving _) ->
            ( model, Cmd.none, [] )

        Uploaded id ticket (Ok file) ->
            if isCurrent id ticket model then
                -- The row of the queue becomes a row of the list.
                ( { model
                    | uploads = List.filter (\e -> e.id /= id) model.uploads
                    , files = Remote.map (\list -> { list | items = List.filter (\f -> f.id /= file.id) list.items ++ [ file ] }) model.files
                  }
                , Cmd.none
                , []
                )

            else
                -- Cancelled, but the server had it: show what is there.
                quiet (load model.issue model)

        Uploaded id ticket (Err problem) ->
            ( mapCurrent id ticket (\e -> { e | status = UploadQueue.failed problem }) model, Cmd.none, ended problem )

        Cancel id ->
            quiet
                ( mapEntry id (\e -> { e | status = UploadQueue.cancelled, ticket = e.ticket + 1 }) model
                , Cmd.batch [ Http.cancel (tracker id), Klar.focus queueId NoOp ]
                )

        Remove id ->
            quiet
                ( { model | uploads = List.filter (\e -> e.id /= id) model.uploads }
                , Cmd.batch
                    [ Http.cancel (tracker id)
                    , UploadQueue.focusNext model.queue Ids.int (List.map toUpload model.uploads) id NoOp
                    ]
                )

        AskDelete file ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open (deleteId file) (ConfirmDialog.clearFailure model.confirm)
            in
            quiet ( { model | target = Just file, confirm = confirm }, Cmd.map ConfirmMsg cmd )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            quiet ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd )

        Delete ->
            case model.target of
                Just file ->
                    { model | confirm = ConfirmDialog.setBusy model.confirm }
                        |> Api.write { method = "DELETE", path = "attachments/" ++ String.fromInt file.id, body = Nothing } (D.succeed ()) Deleted
                        |> quiet

                Nothing ->
                    ( model, Cmd.none, [] )

        Deleted reply ->
            case Api.settle reply model of
                ( settled, Ok () ) ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.close settled.confirm

                        ( next, request ) =
                            load settled.issue { settled | confirm = confirm, target = Nothing }
                    in
                    quiet ( next, Cmd.batch [ Cmd.map ConfirmMsg cmd, request, Klar.focus (queueId ++ "-choose") NoOp ] )

                ( settled, Err problem ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed problem settled.confirm }, Cmd.none, ended problem )


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
quiet ( model, cmd ) =
    ( model, cmd, [] )


outsOf : Result Remote.Problem a -> List Out
outsOf result =
    case result of
        Err problem ->
            ended problem

        Ok _ ->
            []


{-| Send one file. The key belongs to the entry, so a retry is the same write.
-}
start : Int -> Model -> ( Model, Cmd Msg )
start id model =
    case List.filter (\e -> e.id == id) model.uploads |> List.head of
        Just entry ->
            let
                ticket =
                    entry.ticket + 1
            in
            ( mapEntry id (\e -> { e | ticket = ticket, status = UploadQueue.transferring { sent = 0, total = Just (File.size e.file) } }) model
            , Api.upload
                { path = "issues/" ++ String.fromInt model.issue ++ "/attachments"
                , file = entry.file
                , key = entry.key
                , tracker = tracker id
                }
                attachment
                (Uploaded id ticket)
            )

        Nothing ->
            ( model, Cmd.none )


mapEntry : Int -> (Entry -> Entry) -> Model -> Model
mapEntry id change model =
    { model
        | uploads =
            List.map
                (\e ->
                    if e.id == id then
                        change e

                    else
                        e
                )
                model.uploads
    }


isCurrent : Int -> Int -> Model -> Bool
isCurrent id ticket model =
    List.any (\e -> e.id == id && e.ticket == ticket) model.uploads


mapCurrent : Int -> Int -> (Entry -> Entry) -> Model -> Model
mapCurrent id ticket change model =
    if isCurrent id ticket model then
        mapEntry id change model

    else
        model


toUpload : Entry -> UploadQueue.Upload Int
toUpload e =
    UploadQueue.upload { id = e.id, file = { name = File.name e.file, size = File.size e.file, mime = File.mime e.file } }
        |> UploadQueue.withStatus e.status



-- VIEW


deleteId : Attachment -> String
deleteId file =
    "delete-file-" ++ String.fromInt file.id


{-| The card; `writable` is false for a reader and in an archived project.
-}
view : Context -> Bool -> Model -> Html Msg
view ctx writable model =
    let
        l =
            Settings.locale ctx.settings

        loaded =
            Remote.toMaybe model.files

        count =
            loaded |> Maybe.map (.items >> List.length) |> Maybe.withDefault 0

        row file =
            Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                [ Link.view [ Link.icon Icon.download, Link.settings ctx.settings ]
                    (Link.serverFile { url = "/api/attachments/" ++ String.fromInt file.id, fileName = file.name })
                    file.name
                , Text.muted (Format.bytes l file.size)
                , Text.muted (T.addedBy l file.by (Ui.timeText ctx.settings file.at))
                , if writable && file.canDelete then
                    Button.iconOnly
                        [ Button.id (deleteId file), Button.ghost, Button.small, Button.onClick (AskDelete file), Button.settings ctx.settings ]
                        Icon.trash
                        (T.deleteFile l file.name)

                  else
                    Html.text ""
                ]
    in
    Card.view [ Card.id "issue-files-card", Card.title (T.title l count) ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Layout.stack [] <|
                RemoteView.view [ RemoteView.id "issue-files-list", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                    model.files
                    (\list ->
                        if List.isEmpty list.items then
                            [ Text.muted (T.none l) ]

                        else
                            [ Layout.stack [ Layout.gap 2 ] (List.map row list.items) ]
                    )
            , case loaded of
                Just list ->
                    if writable then
                        Layout.stack [ Layout.gap 2 ]
                            [ UploadQueue.view QueueMsg
                                [ UploadQueue.maxSize list.maxBytes
                                , UploadQueue.maxFiles list.maxCount
                                , UploadQueue.addImmediately
                                , UploadQueue.onStart Start
                                , UploadQueue.onRetry Start
                                , UploadQueue.onCancel Cancel
                                , UploadQueue.onRemove Remove
                                , UploadQueue.settings ctx.settings
                                ]
                                { label = T.choose l, ids = Ids.int, uploads = List.map toUpload model.uploads, onAdd = Add }
                                model.queue
                            ]

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""
            ]
        ]


overlay : Context -> Model -> Overlay Msg
overlay ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (T.deleteWarning l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.confirmLabel (Discussion.deleteComment l)
        , ConfirmDialog.cancelLabel (Copy.cancel l)
        , ConfirmDialog.onConfirm Delete
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (T.deleteQuestion l (model.target |> Maybe.map .name |> Maybe.withDefault ""))
