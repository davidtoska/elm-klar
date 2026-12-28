module Page.DocumentDialogs exposing (Model, Msg, Out(..), Target, askDelete, init, openUpload, overlays, subscriptions, update)

{-| The two dialogs of the document screens: upload and delete. The Documents page, the
Documents tab of a record and the certificate card of a leave request each hold one model.

  - Upload: files go to an `UploadQueue`; "Upload" sends each one as a request of its own with
    its progress, so one refused file leaves the others alone. An empty file is marked when it is
    chosen and never sent. The fields hold for every file
    of the queue. When all files are in, the dialog closes and the page asks again (`Changed`).
  - `Target` fixes the person (a record, a leave request) or leaves the choice to a person
    field, and names the sick leave a certificate belongs to.

-}

import Api
import Api.Document as Document exposing (Document)
import Api.Employee exposing (EmployeeOption)
import Context exposing (Context)
import Dict exposing (Dict)
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form.Layout as FormLayout
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Ui
import Ui.Document as Texts
import Url.Builder


type alias Target =
    { employee : Maybe Int, leave : Maybe Int }


{-| Every file has its own `keys`: several of them are on their way to one address at once.
-}
type alias Entry =
    { id : Int, file : File, status : UploadQueue.Status, sending : Bool, done : Bool, ticket : Int, keys : KlarApi.Keys }


type alias Model =
    { modal : Modal.State
    , target : Target
    , person : Select.State String
    , people : Remote (List (Select.Option String))
    , category : Select.State String
    , title : String
    , expires : DatePicker.State
    , visible : Bool
    , queue : UploadQueue.State
    , entries : List Entry
    , nextId : Int
    , sent : Bool
    , errors : Dict String String
    , confirm : ConfirmDialog.State
    , doomed : Maybe Document
    , keys : KlarApi.Keys
    }


type Msg
    = ModalMsg Modal.Msg
    | Close
    | PersonMsg (Select.Msg String)
    | GotPeople String (Result Remote.Problem (List EmployeeOption))
    | CategoryMsg (Select.Msg String)
    | TitleChanged String
    | ExpiresMsg DatePicker.Msg
    | VisibleChanged Bool
    | QueueMsg UploadQueue.Msg
    | Added (List File)
    | UploadAll
    | Retry Int
    | Cancel Int
    | Remove Int
    | Progress Int Int Http.Progress
    | Uploaded Int Int (KlarApi.Reply Document)
    | ConfirmMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CloseDelete
    | Deleted (KlarApi.Reply ())
    | NoOp


{-| `Changed` carries what to say: the page asks the server again.
-}
type Out
    = Stay
    | Changed String
    | Expired


queueId : String
queueId =
    "document-files"


maxBytes : Int
maxBytes =
    5242880


init : Context -> Model
init ctx =
    { modal = Modal.init "document-upload"
    , target = { employee = Nothing, leave = Nothing }
    , person = Select.init "document-person"
    , people = Remote.NotAsked
    , category = Select.init "document-category"
    , title = ""
    , expires = DatePicker.init "document-expires"
    , visible = True
    , queue = UploadQueue.init queueId
    , entries = []
    , nextId = 1
    , sent = False
    , errors = Dict.empty
    , confirm = ConfirmDialog.init "document-delete"
    , doomed = Nothing
    , keys = Context.keys ctx "document"
    }


openUpload : Context -> String -> Target -> Model -> ( Model, Cmd Msg )
openUpload ctx opener target model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal

        empty =
            init ctx

        -- the numbers of the files go on, and with them the names of their keys
        fresh =
            { empty | nextId = model.nextId, keys = model.keys }

        category =
            if target.leave == Nothing then
                Nothing

            else
                Just "medical"
    in
    ( { fresh | modal = modal, target = target, category = Select.setValue category fresh.category }
    , Cmd.batch
        [ Cmd.map ModalMsg cmd
        , if target.employee == Nothing then
            searchPeople ctx ""

          else
            Cmd.none
        ]
    )


askDelete : String -> Document -> Model -> ( Model, Cmd Msg )
askDelete opener document model =
    let
        ( confirm, cmd ) =
            ConfirmDialog.open opener model.confirm
    in
    ( { model | confirm = confirm, doomed = Just document }, Cmd.map ConfirmMsg cmd )


searchPeople : Context -> String -> Cmd Msg
searchPeople ctx text =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "q" text ])
        Api.Employee.employeeOptionsDecoder
        (GotPeople text)


tracker : Int -> String
tracker id =
    "document-" ++ String.fromInt id


subscriptions : Model -> Sub Msg
subscriptions model =
    model.entries
        |> List.filter .sending
        |> List.map (\e -> Http.track (tracker e.id) (Progress e.id e.ticket))
        |> Sub.batch


stay : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
stay ( model, cmd ) =
    ( model, cmd, Stay )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\m -> { model | modal = m }) (Cmd.map ModalMsg) |> closed model

        Close ->
            Modal.close model.modal |> Tuple.mapBoth (\m -> { model | modal = m }) (Cmd.map ModalMsg) |> closed model

        PersonMsg inner ->
            let
                ( person, cmd ) =
                    Select.update inner model.person
            in
            stay
                ( { model | person = person, errors = Dict.remove "person" model.errors }
                , Cmd.batch
                    [ Cmd.map PersonMsg cmd
                    , if Select.query person /= Select.query model.person then
                        searchPeople ctx (Select.query person)

                      else
                        Cmd.none
                    ]
                )

        GotPeople text result ->
            if text == Select.query model.person then
                ( { model | people = Remote.settle model.people (Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result) }
                , Cmd.none
                , outOf result
                )

            else
                stay ( model, Cmd.none )

        CategoryMsg inner ->
            Select.update inner model.category |> Tuple.mapBoth (\c -> { model | category = c, errors = Dict.remove "category" model.errors }) (Cmd.map CategoryMsg) |> stay

        TitleChanged text ->
            stay ( { model | title = text, errors = Dict.remove "title" model.errors }, Cmd.none )

        ExpiresMsg inner ->
            DatePicker.update inner model.expires |> Tuple.mapBoth (\e -> { model | expires = e, errors = Dict.remove "expiresOn" model.errors }) (Cmd.map ExpiresMsg) |> stay

        VisibleChanged on ->
            stay ( { model | visible = on }, Cmd.none )

        QueueMsg inner ->
            UploadQueue.update inner model.queue |> Tuple.mapBoth (\q -> { model | queue = q }) (Cmd.map QueueMsg) |> stay

        Added files ->
            stay
                ( { model
                    | entries = model.entries ++ List.indexedMap (\i file -> entryOf ctx (model.nextId + i) file) files
                    , nextId = model.nextId + List.length files
                    , queue = UploadQueue.clear model.queue
                    , errors = Dict.remove "file" model.errors
                  }
                , Klar.focus (queueId ++ "-choose") NoOp
                )

        UploadAll ->
            sendAll ctx (\e -> not e.sending && not e.done && not (isEmpty e.file)) model

        Retry id ->
            sendAll ctx (\e -> e.id == id) model

        Cancel id ->
            -- the file may have arrived all the same: sent again, it is the same write
            stay
                ( mapEntry id (\e -> { e | status = UploadQueue.cancelled, sending = False, ticket = e.ticket + 1 }) model
                , Cmd.batch [ Http.cancel (tracker id), Klar.focus queueId NoOp ]
                )

        Remove id ->
            stay
                ( { model | entries = List.filter (\e -> e.id /= id) model.entries }
                , Cmd.batch [ Http.cancel (tracker id), UploadQueue.focusNext model.queue Ids.int (List.map row model.entries) id NoOp ]
                )

        Progress id ticket progress ->
            case progress of
                Http.Sending s ->
                    stay ( current id ticket (\e -> { e | status = UploadQueue.transferring { sent = s.sent, total = Just s.size } }) model, Cmd.none )

                Http.Receiving _ ->
                    stay ( model, Cmd.none )

        Uploaded id ticket reply ->
            uploaded ctx id ticket (KlarApi.result reply) (mapEntry id (\e -> { e | keys = Tuple.first (KlarApi.settle reply e.keys) }) model)

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> Tuple.mapBoth (\c -> { model | confirm = c }) (Cmd.map ConfirmMsg) |> stay

        CloseDelete ->
            if ConfirmDialog.isBusy model.confirm then
                stay ( model, Cmd.none )

            else
                ConfirmDialog.close model.confirm |> Tuple.mapBoth (\c -> { model | confirm = c }) (Cmd.map ConfirmMsg) |> stay

        ConfirmDelete ->
            case model.doomed of
                Just document ->
                    let
                        -- one that is deleted never comes back; a new one has another id
                        ( keys, cmd ) =
                            Api.write (Ui.lang ctx)
                                { method = "DELETE", url = "/api/documents/" ++ String.fromInt document.id, body = Nothing }
                                (D.succeed ())
                                Deleted
                                model.keys
                    in
                    stay ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd )

                Nothing ->
                    stay ( model, Cmd.none )

        Deleted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok () ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.close model.confirm
                    in
                    ( { settled | confirm = confirm, doomed = Nothing }, Cmd.map ConfirmMsg cmd, Changed (Ui.pick ctx "Dokumentet er slettet." "The document is deleted.") )

                Err failure ->
                    ( { settled | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, outOf result )

        NoOp ->
            stay ( model, Cmd.none )


{-| The dialog may close with files that got through while another was refused: the page asks
again. Transfers that still run are stopped.
-}
closed : Model -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Out )
closed before ( model, cmd ) =
    if Modal.isOpen before.modal && not (Modal.isOpen model.modal) then
        ( { model | entries = [], sent = False }
        , Cmd.batch (cmd :: List.map (\e -> Http.cancel (tracker e.id)) (List.filter .sending model.entries))
        , if model.sent then
            Changed ""

          else
            Stay
        )

    else
        ( model, cmd, Stay )


outOf : Result Remote.Problem a -> Out
outOf result =
    if Ui.expired result then
        Expired

    else
        Stay


mapEntry : Int -> (Entry -> Entry) -> Model -> Model
mapEntry id change model =
    { model
        | entries =
            List.map
                (\e ->
                    if e.id == id then
                        change e

                    else
                        e
                )
                model.entries
    }


{-| Changes an entry only while the ticket is the one the transfer started with.
-}
current : Int -> Int -> (Entry -> Entry) -> Model -> Model
current id ticket change =
    mapEntry id
        (\e ->
            if e.ticket == ticket then
                change e

            else
                e
        )


entryOf : Context -> Int -> File -> Entry
entryOf ctx id file =
    { id = id
    , file = file
    , status = statusOf ctx file
    , sending = False
    , done = False
    , ticket = 0
    , keys = Context.keys ctx ("document-file-" ++ String.fromInt id)
    }


isEmpty : File -> Bool
isEmpty file =
    File.size file == 0


statusOf : Context -> File -> UploadQueue.Status
statusOf ctx file =
    if isEmpty file then
        UploadQueue.failed (Remote.problem Remote.validation |> Remote.withTitle (Ui.pick ctx "Filen er tom" "The file is empty") |> Remote.withDetail "")

    else
        UploadQueue.pending


personOf : Model -> Maybe Int
personOf model =
    case model.target.employee of
        Just id ->
            Just id

        Nothing ->
            Select.value model.person |> Maybe.andThen String.toInt


sendAll : Context -> (Entry -> Bool) -> Model -> ( Model, Cmd Msg, Out )
sendAll ctx wanted model =
    let
        t =
            Ui.pick ctx

        missing =
            [ ( "person", personOf model == Nothing, t "Velg en ansatt." "Choose a person." )
            , ( "category", Select.value model.category == Nothing, t "Velg en kategori." "Choose a category." )
            , ( "expiresOn", not (DatePicker.isValid model.expires), t "Skriv inn en gyldig dato." "Enter a valid date." )
            , ( "file", List.isEmpty model.entries, t "Velg en fil først." "Choose a file first." )
            , ( "file"
              , not (List.isEmpty model.entries) && List.all (\e -> e.done || isEmpty e.file) model.entries
              , t "Filen er tom. Velg en annen." "The file is empty. Choose another one."
              )
            ]
                |> List.filter (\( _, wrong, _ ) -> wrong)
                |> List.map (\( field, _, text ) -> ( field, text ))
    in
    case ( missing, personOf model, Select.value model.category ) of
        ( [], Just person, Just category ) ->
            let
                fields =
                    [ ( "category", category )
                    , ( "title", String.trim model.title )
                    , ( "expiresOn", DatePicker.value model.expires |> Maybe.map Date.toIso |> Maybe.withDefault "" )
                    , ( "forEmployee"
                      , if model.visible then
                            "true"

                        else
                            "false"
                      )
                    , ( "leaveRequestId", model.target.leave |> Maybe.map String.fromInt |> Maybe.withDefault "" )
                    ]

                path =
                    "/api/employees/" ++ String.fromInt person ++ "/documents"

                begin entry =
                    let
                        ticket =
                            entry.ticket + 1

                        ( keys, cmd ) =
                            Api.upload (Ui.lang ctx)
                                { url = path
                                , about = E.object (List.map (Tuple.mapSecond E.string) fields)
                                , tracker = tracker entry.id
                                , parts = Http.filePart "file" entry.file :: List.map (\( name, value ) -> Http.stringPart name value) fields
                                }
                                Document.decoder
                                (Uploaded entry.id ticket)
                                entry.keys
                    in
                    ( { entry | keys = keys, ticket = ticket, sending = True, status = UploadQueue.transferring { sent = 0, total = Just (File.size entry.file) } }
                    , cmd
                    )

                steps =
                    List.map
                        (\e ->
                            if wanted e then
                                begin e

                            else
                                ( e, Cmd.none )
                        )
                        model.entries
            in
            ( { model | entries = List.map Tuple.first steps, errors = Dict.empty }
            , Cmd.batch (Klar.focus queueId NoOp :: List.map Tuple.second steps)
            , Stay
            )

        _ ->
            let
                errors =
                    Dict.fromList missing
            in
            ( { model | errors = errors }, toField errors, Stay )


{-| To the first field that is wrong, in the order of the dialog.
-}
toField : Dict String String -> Cmd Msg
toField =
    Ui.focusFirst NoOp
        [ ( "person", "document-person" )
        , ( "category", "document-category" )
        , ( "expiresOn", "document-expires" )
        , ( "title", "document-title" )
        , ( "file", queueId ++ "-choose" )
        ]


uploaded : Context -> Int -> Int -> Result Remote.Problem Document -> Model -> ( Model, Cmd Msg, Out )
uploaded ctx id ticket result model =
    case result of
        Ok _ ->
            let
                next =
                    current id ticket (\e -> { e | status = UploadQueue.completed, sending = False, done = True }) { model | sent = True }
            in
            if List.all .done next.entries then
                let
                    ( modal, cmd ) =
                        Modal.close next.modal
                in
                ( { next | modal = modal, sent = False }
                , Cmd.map ModalMsg cmd
                , Changed
                    (if List.length next.entries == 1 then
                        Ui.pick ctx "Dokumentet er lastet opp." "The document is uploaded."

                     else
                        String.fromInt (List.length next.entries) ++ Ui.pick ctx " dokumenter er lastet opp." " documents are uploaded."
                    )
                )

            else
                ( next, Cmd.none, Stay )

        Err failure ->
            let
                fields =
                    KlarApi.fields failure

                reason =
                    Dict.get "file" fields |> Maybe.withDefault (Ui.explain (Ui.lang ctx) failure)

                errors =
                    Dict.remove "file" fields
            in
            ( current id
                ticket
                (\e -> { e | status = UploadQueue.failed (Remote.withDetail reason failure), sending = False })
                { model | errors = errors }
            , if Dict.isEmpty model.errors then
                toField errors

              else
                -- every file is refused for the same field: the first answer moved the focus
                Cmd.none
            , outOf result
            )


row : Entry -> UploadQueue.Upload Int
row entry =
    UploadQueue.upload { id = entry.id, file = { name = File.name entry.file, size = File.size entry.file, mime = File.mime entry.file } }
        |> UploadQueue.withStatus entry.status



-- View


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx
    in
    [ Modal.view ModalMsg
        [ Modal.medium
        , Modal.settings ctx.settings
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "document-upload-cancel", Button.onClick Close, Button.settings ctx.settings ] (t "Avbryt" "Cancel")
            , Button.view
                [ Button.primary
                , Button.id "document-upload-send"
                , Button.icon Icon.upload
                , Button.loading (List.any .sending model.entries)
                , Button.onClick UploadAll
                , Button.settings ctx.settings
                ]
                (t "Last opp" "Upload")
            ]
        ]
        model.modal
        (if model.target.leave == Nothing then
            t "Last opp dokument" "Upload document"

         else
            t "Legg ved sykmelding" "Attach certificate"
        )
        [ formView ctx model ]
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (model.doomed |> Maybe.map (\d -> d.title ++ ", " ++ d.employeeName) |> Maybe.withDefault "")
        , ConfirmDialog.consequences [ t "Dokumentet blir borte for alle." "The document is gone for everyone." ]
        , ConfirmDialog.confirmLabel (t "Slett dokumentet" "Delete the document")
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel CloseDelete
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (t "Slette dokumentet?" "Delete the document?")
    ]


formView : Context -> Model -> Html Msg
formView ctx model =
    let
        t =
            Ui.pick ctx

        error name =
            Dict.get name model.errors

        only condition html =
            if condition then
                [ html ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        (only (model.target.employee == Nothing)
            (Select.view PersonMsg
                [ Select.label (t "Ansatt" "Person")
                , Select.required
                , Select.remote model.people
                , Select.serverSearch
                , Select.searchPlaceholder (t "Søk etter navn eller nummer" "Search by name or number")
                , Select.errorMaybe (error "person")
                , Select.settings ctx.settings
                ]
                model.person
            )
            ++ [ FormLayout.grid 2
                    (only (model.target.leave == Nothing)
                        (Select.view CategoryMsg
                            [ Select.label (t "Kategori" "Category")
                            , Select.required
                            , Select.options (List.map (\c -> Select.option c (Texts.categoryLabel (Ui.lang ctx) c)) Texts.categories)
                            , Select.errorMaybe (error "category")
                            , Select.settings ctx.settings
                            ]
                            model.category
                        )
                        ++ [ DatePicker.view ExpiresMsg
                                [ DatePicker.label (t "Utløper" "Expires")
                                , DatePicker.optionalText (t "valgfritt" "optional")
                                , DatePicker.errorMaybe (error "expiresOn")
                                , DatePicker.settings ctx.settings
                                ]
                                model.expires
                           ]
                    )
               , TextInput.view
                    [ TextInput.label (t "Tittel" "Title")
                    , TextInput.id "document-title"
                    , TextInput.value model.title
                    , TextInput.onInput TitleChanged
                    , TextInput.maxLength 120
                    , TextInput.hint (t "Tomt felt bruker filnavnet." "Leave empty to use the file name.")
                    , TextInput.errorMaybe (error "title")
                    , TextInput.settings ctx.settings
                    ]
               ]
            ++ only (ctx.can "documents.manage" && model.target.leave == Nothing)
                (Checkbox.view
                    [ Checkbox.label (t "Synlig for den ansatte" "Visible to the employee")
                    , Checkbox.id "document-visible"
                    , Checkbox.checked model.visible
                    , Checkbox.onCheck VisibleChanged
                    ]
                )
            ++ [ UploadQueue.view QueueMsg
                    [ UploadQueue.accept [ ".pdf", ".png", ".jpg", ".jpeg", ".txt" ]
                    , UploadQueue.maxSize maxBytes
                    , UploadQueue.maxFiles 10
                    , UploadQueue.addImmediately
                    , UploadQueue.onRetry Retry
                    , UploadQueue.onCancel Cancel
                    , UploadQueue.onRemove Remove
                    , UploadQueue.settings ctx.settings
                    ]
                    { label = t "Filer" "Files"
                    , ids = Ids.int
                    , uploads = List.map row model.entries
                    , onAdd = Added
                    }
                    model.queue
               ]
            ++ (case error "file" of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.compact, Alert.id "document-file-error", Alert.settings ctx.settings ] text ]

                    Nothing ->
                        []
               )
        )
