module Page.Gallery.NextComponents.Uploads exposing (Model, Msg, init, subscriptions, update, view)

{-| An explicit simulation of a transport-neutral upload workbench. Actual chosen
files are retained by the example; nothing is transmitted. The preview of a chosen image
is made by the example (File.toUrl, for images under 5 MB), never by the library.
-}

import File exposing (File)
import Html exposing (Html)
import Klar
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.UploadQueue as Upload
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options
import Task


type alias Entry =
    { id : Int, file : Upload.FileInfo, source : Maybe File, status : Upload.Status, sent : Int, active : Bool, preview : Maybe String }


type alias Model =
    { staging : Upload.State, entries : List Entry, nextId : Int, oneTap : Upload.State, oneTapEntries : List Entry }


type Msg
    = Picker Upload.Msg
    | Add (List File)
    | OneTapPicker Upload.Msg
    | OneTapAdd (List File)
    | Preview Int String
    | Start Int
    | StartAll (List Int)
    | Retry Int
    | RetryAll
    | Cancel Int
    | Remove Int
    | Advance
    | InvalidProgress
    | Reset
    | NoOp


init : ( Model, Cmd Msg )
init =
    ( { staging = Upload.init "transfer-workbench"
      , entries =
            [ { id = 1, file = { name = "warehouse-orders.csv", size = 1200000, mime = "text/csv" }, source = Nothing, status = Upload.pending, sent = 0, active = False, preview = Nothing }
            , { id = 6, file = { name = "shelf-photo.svg", size = 2400, mime = "image/svg+xml" }, source = Nothing, status = Upload.pending, sent = 0, active = False, preview = Just samplePreview }
            , { id = 2, file = { name = "product-images.zip", size = 1000000, mime = "application/zip" }, source = Nothing, status = Upload.transferring { sent = 999999, total = Just 1000000 }, sent = 999999, active = True, preview = Nothing }
            , { id = 3, file = { name = "delivery-note.pdf", size = 40000, mime = "application/pdf" }, source = Nothing, status = Upload.failed (Remote.problem Remote.network), sent = 0, active = False, preview = Nothing }
            , { id = 4, file = { name = "supplier-catalogue.pdf", size = 250000, mime = "application/pdf" }, source = Nothing, status = Upload.completed, sent = 250000, active = False, preview = Nothing }
            , { id = 5, file = { name = "customer-attachments.zip", size = 340000, mime = "application/zip" }, source = Nothing, status = Upload.cancelled, sent = 0, active = False, preview = Nothing }
            ]
      , nextId = 7
      , oneTap = Upload.init "one-tap-uploads"
      , oneTapEntries = []
      }
    , Cmd.none
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    let
        focus next =
            ( next, Klar.focus "transfer-workbench" NoOp )

        start ids =
            focus
                { model
                    | entries =
                        List.map
                            (\entry ->
                                if List.member entry.id ids then
                                    { entry | status = Upload.transferring { sent = 0, total = Just entry.file.size }, active = True, sent = 0 }

                                else
                                    entry
                            )
                            model.entries
                }
    in
    case msg of
        Picker inner ->
            let
                ( staging, cmd ) =
                    Upload.update inner model.staging
            in
            ( { model | staging = staging }, Cmd.map Picker cmd )

        Add files ->
            let
                new =
                    List.indexedMap (\index file -> { id = model.nextId + index, file = { name = File.name file, size = File.size file, mime = File.mime file }, source = Just file, status = Upload.pending, sent = 0, active = False, preview = Nothing }) files

                -- The application makes the preview URL, here with File.toUrl for the images.
                previews =
                    new
                        |> List.filter (\entry -> String.startsWith "image/" entry.file.mime && entry.file.size < 5000000)
                        |> List.filterMap (\entry -> Maybe.map (\file -> Task.perform (Preview entry.id) (File.toUrl file)) entry.source)
            in
            ( { model | entries = model.entries ++ new, nextId = model.nextId + List.length new, staging = Upload.clear model.staging }
            , Cmd.batch (Klar.focus "transfer-workbench" NoOp :: previews)
            )

        OneTapPicker inner ->
            let
                ( oneTap, cmd ) =
                    Upload.update inner model.oneTap
            in
            ( { model | oneTap = oneTap }, Cmd.map OneTapPicker cmd )

        OneTapAdd files ->
            let
                first =
                    model.nextId

                new =
                    List.indexedMap (\index file -> { id = first + index, file = { name = File.name file, size = File.size file, mime = File.mime file }, source = Just file, status = Upload.completed, sent = File.size file, active = False, preview = Nothing }) files
            in
            -- The add button is gone once the files are added: focus the file chooser.
            ( { model | oneTapEntries = model.oneTapEntries ++ new, nextId = first + List.length new, oneTap = Upload.clear model.oneTap }
            , Klar.focus "one-tap-uploads-choose" NoOp
            )

        Preview id url ->
            ( { model
                | entries =
                    List.map
                        (\entry ->
                            if entry.id == id then
                                { entry | preview = Just url }

                            else
                                entry
                        )
                        model.entries
              }
            , Cmd.none
            )

        Start id ->
            start [ id ]

        StartAll ids ->
            start ids

        Retry id ->
            start [ id ]

        RetryAll ->
            start (model.entries |> List.filter (\entry -> entry.status /= Upload.pending && not entry.active && entry.status /= Upload.completed && entry.status /= Upload.cancelled) |> List.map .id)

        Cancel id ->
            -- the row stays, and its Cancel button becomes Retry: focus that one
            ( { model
                | entries =
                    List.map
                        (\entry ->
                            if entry.id == id then
                                { entry | status = Upload.cancelled, active = False }

                            else
                                entry
                        )
                        model.entries
              }
            , Klar.focus ("transfer-workbench-" ++ String.fromInt id ++ "-retry") NoOp
            )

        Remove id ->
            ( { model | entries = List.filter (\entry -> entry.id /= id) model.entries }
            , Upload.focusNext model.staging Ids.int (toUploads model.entries) id NoOp
            )

        Advance ->
            ( { model
                | entries =
                    List.map
                        (\entry ->
                            if not entry.active then
                                entry

                            else if entry.sent >= entry.file.size then
                                { entry | status = Upload.completed, active = False }

                            else
                                let
                                    sent =
                                        min entry.file.size (entry.sent + 250000)
                                in
                                { entry | sent = sent, status = Upload.transferring { sent = sent, total = Just entry.file.size } }
                        )
                        model.entries
              }
            , Cmd.none
            )

        InvalidProgress ->
            ( { model
                | entries =
                    List.map
                        (\entry ->
                            if entry.id == 2 then
                                { entry | status = Upload.transferring { sent = entry.file.size + 1, total = Just entry.file.size }, active = False }

                            else
                                entry
                        )
                        model.entries
              }
            , Cmd.none
            )

        Reset ->
            init

        NoOp ->
            ( model, Cmd.none )


toUploads : List Entry -> List (Upload.Upload Int)
toUploads =
    List.map
        (\entry ->
            Upload.upload { id = entry.id, file = entry.file }
                |> Upload.withStatus entry.status
                |> (\item -> Maybe.map (\url -> Upload.withPreview url item) entry.preview |> Maybe.withDefault item)
        )


samplePreview : String
samplePreview =
    "data:image/svg+xml;utf8,%3Csvg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 40 40'%3E%3Crect width='40' height='40' fill='%23bfdbfe'/%3E%3Ccircle cx='28' cy='12' r='5' fill='%23fde68a'/%3E%3Cpath d='M0 40 L14 18 L26 32 L32 26 L40 40 Z' fill='%2360a5fa'/%3E%3C/svg%3E"


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none


view : Config.Config -> Settings -> Locale -> Model -> Html Msg
view playground _ locale model =
    Doc.configuredSection playground
        [ "UploadQueue" ]
        "Upload queue"
        "Choose files, inspect validation and control every transfer. The example simulates transport; no file is read or sent."
        [ Doc.configuredExample playground
            [ "UploadQueue" ]
            { title = "Validated staging and exact byte progress", description = Just "Advance the simulation once to send remaining bytes, and again to acknowledge completion. The nearly finished sample never rounds into a false completion. While transfers with known sizes are in progress, an aggregate progress bar above the list shows the bytes sent of the bytes in total.", code = Nothing }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap ]))
                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Advance) ])) "Advance simulation"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick InvalidProgress) ])) "Show inconsistent report"
                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "onClick" (Button.onClick Reset) ])) "Reset transfers"
                    ]
                , Text.secondary "Selection rules: PDF, CSV, ZIP or images; up to three files per staged batch; 10 MB per file. Remove rejected selections before adding accepted browser files."
                , Upload.view Picker
                    (Options.klarUploadQueue playground
                        (List.concat
                            [ Config.keep playground "UploadQueue" "settings" (Upload.settings (Settings.withLocale locale Settings.default))
                            , Config.keep playground "UploadQueue" "accept" (Upload.accept [ ".pdf", ".csv", ".zip", "image/*" ])
                            , Config.keep playground "UploadQueue" "maxSize" (Upload.maxSize 10000000)
                            , Config.keep playground "UploadQueue" "maxFiles" (Upload.maxFiles 3)
                            , Config.keep playground "UploadQueue" "onStart" (Upload.onStart Start)
                            , Config.keep playground "UploadQueue" "onStartAll" (Upload.onStartAll StartAll)
                            , Config.keep playground "UploadQueue" "onRetryAll" (Upload.onRetryAll RetryAll)
                            , Config.keep playground "UploadQueue" "onRetry" (Upload.onRetry Retry)
                            , Config.keep playground "UploadQueue" "onCancel" (Upload.onCancel Cancel)
                            , Config.keep playground "UploadQueue" "onRemove" (Upload.onRemove Remove)
                            ]
                        )
                    )
                    { label = "Order and product uploads"
                    , ids = Ids.int
                    , uploads = toUploads model.entries
                    , onAdd = Add
                    }
                    model.staging
                ]
            )
        , Doc.configuredExample playground
            [ "UploadQueue" ]
            { title = "One tap"
            , description = Just "With addImmediately, files that are chosen, dropped or pasted go straight to onAdd, and the add button is hidden while staging is empty. The handler adds the files, clears the staging and returns focus to the file chooser. A batch with a rejected file stays in staging with its reasons."
            , code = Nothing
            }
            (Upload.view OneTapPicker
                [ Upload.settings (Settings.withLocale locale Settings.default)
                , Upload.accept [ ".pdf", ".csv", ".zip", "image/*" ]
                , Upload.maxSize 10000000
                , Upload.maxFiles 3
                , Upload.addImmediately
                ]
                { label = "Photos and documents"
                , ids = Ids.int
                , uploads = toUploads model.oneTapEntries
                , onAdd = OneTapAdd
                }
                model.oneTap
            )
        ]
