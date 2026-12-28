module Page.EmployeeDocuments exposing (Model, Msg, init, load, overlays, shows, subscriptions, update, view)

{-| The Documents tab of a record: the person's papers (the ones marked for the employee
when it is their own record, all of them with `documents.manage`), upload and, for HR, delete.
-}

import Api
import Api.Document as Document exposing (Document)
import Context exposing (Context)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Page.DocumentDialogs as Dialogs
import Ui
import Ui.Document as Texts


type alias Model =
    { list : Remote (List Document), dialogs : Dialogs.Model, said : String }


type Msg
    = Got (Result Remote.Problem (List Document))
    | Retry
    | Upload
    | Download Int
    | AskDelete Document
    | DialogMsg Dialogs.Msg
    | DismissSaid
    | NoOp


init : Context -> Model
init ctx =
    { list = Remote.NotAsked, dialogs = Dialogs.init ctx, said = "" }


shows : Context -> Int -> Bool
shows ctx employeeId =
    ctx.user.employeeId == employeeId || ctx.can "documents.manage"


mayUpload : Context -> Bool
mayUpload ctx =
    ctx.can "documents.manage" || ctx.can "profile.editOwn"


load : Context -> Int -> Model -> ( Model, Cmd Msg )
load ctx employeeId model =
    if model.list == Remote.NotAsked then
        ( { model | list = Remote.Loading }, fetch ctx employeeId )

    else
        ( model, Cmd.none )


fetch : Context -> Int -> Cmd Msg
fetch ctx employeeId =
    Api.get (Ui.lang ctx) ("/api/employees/" ++ String.fromInt employeeId ++ "/documents?pageSize=200") Document.listDecoder Got


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map DialogMsg (Dialogs.subscriptions model.dialogs)


update : Context -> Int -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx employeeId msg model =
    case msg of
        Got result ->
            ( { model | list = Remote.settle model.list result }, Cmd.none, Ui.expired result )

        Retry ->
            ( { model | list = Remote.refresh model.list }, fetch ctx employeeId, False )

        Upload ->
            Dialogs.openUpload ctx "upload-document" { employee = Just employeeId, leave = Nothing } model.dialogs |> dialog { model | said = "" }

        Download id ->
            ( model, Api.download (Document.contentPath id), False )

        AskDelete document ->
            Dialogs.askDelete ("delete-document-" ++ String.fromInt document.id) document model.dialogs |> dialog { model | said = "" }

        DialogMsg inner ->
            let
                ( dialogs, cmd, out ) =
                    Dialogs.update ctx inner model.dialogs

                next =
                    { model | dialogs = dialogs }
            in
            case out of
                Dialogs.Stay ->
                    ( next, Cmd.map DialogMsg cmd, False )

                Dialogs.Expired ->
                    ( next, Cmd.map DialogMsg cmd, True )

                Dialogs.Changed text ->
                    ( { next | said = text, list = Remote.refresh model.list }
                    , Cmd.batch
                        [ Cmd.map DialogMsg cmd
                        , fetch ctx employeeId
                        , if model.dialogs.doomed == Nothing then
                            Cmd.none

                          else
                            -- the row with the button is gone
                            Klar.focus "documents-said" NoOp
                        ]
                    , False
                    )

        DismissSaid ->
            ( { model | said = "" }, Cmd.none, False )

        NoOp ->
            ( model, Cmd.none, False )


dialog : Model -> ( Dialogs.Model, Cmd Dialogs.Msg ) -> ( Model, Cmd Msg, Bool )
dialog model ( dialogs, cmd ) =
    ( { model | dialogs = dialogs }, Cmd.map DialogMsg cmd, False )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map DialogMsg) (Dialogs.overlays ctx model.dialogs)


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        uploadButton =
            Button.view [ Button.primary, Button.id "upload-document", Button.icon Icon.upload, Button.onClick Upload, Button.settings ctx.settings ] (t "Last opp dokument" "Upload document")
    in
    Layout.stack [ Layout.gap 4 ]
        ((if model.said == "" then
            []

          else
            [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "documents-said", Alert.onDismiss DismissSaid, Alert.settings ctx.settings ] model.said ]
         )
            ++ (if mayUpload ctx then
                    [ Layout.row [] [ uploadButton ] ]

                else
                    []
               )
            ++ RemoteView.view [ RemoteView.id "employee-documents", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.list
                (\list ->
                    if List.isEmpty list then
                        [ EmptyState.view
                            [ EmptyState.icon Icon.file
                            , EmptyState.title (t "Ingen dokumenter" "No documents yet")
                            , EmptyState.description (t "Avtaler, kursbevis og andre papirer samles her." "Contracts, certificates and other papers are kept here.")
                            , EmptyState.settings ctx.settings
                            ]
                        ]

                    else
                        [ ListItem.list [ ListItem.ariaLabel (t "Dokumenter" "Documents"), ListItem.listId "employee-document-list" ] (List.map (line ctx) list) ]
                )
        )


line : Context -> Document -> Html Msg
line ctx document =
    let
        id =
            String.fromInt document.id

        t =
            Ui.pick ctx
    in
    ListItem.view
        [ ListItem.id ("document-" ++ id)
        , ListItem.icon Icon.file
        , ListItem.secondary (Texts.details ctx document)
        , ListItem.trailing
            (Button.iconOnly [ Button.secondary, Button.small, Button.id ("download-document-" ++ id), Button.onClick (Download document.id), Button.settings ctx.settings ] Icon.download (t "Last ned " "Download " ++ document.title)
                :: (if ctx.can "documents.manage" then
                        [ Button.iconOnly [ Button.ghost, Button.small, Button.id ("delete-document-" ++ id), Button.onClick (AskDelete document), Button.settings ctx.settings ] Icon.trash (t "Slett " "Delete " ++ document.title) ]

                    else
                        []
                   )
            )
        ]
        document.title
