module Page.Admin.Tags exposing (Msg, State, init, open, overlays, update, view)

{-| The tags (screen 31): every tag with its colour and how many tickets carry it. "New tag"
and "Edit" use one dialog (name and colour). "Archive" takes a tag out of the lists the
agents choose from; the tickets that carry it keep it, and "Restore" offers it again.
-}

import Api
import Api.Admin as Admin
import Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Color as Color
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , color : Form.Field (Maybe String)
    }


type alias Values =
    { name : String, color : String }


colors : List String
colors =
    [ "neutral", "info", "success", "warning", "danger" ]


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "tag" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 30 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Farge" "Colour") |> Spec.required |> Spec.initial (Just "neutral") |> Spec.serverKey "color")
        |> Spec.build


type alias State =
    { table : Table.State Int
    , tags : Remote (List Admin.Tag)
    , modal : Modal.State
    , form : Form.State ()
    , editing : Maybe Admin.Tag
    , notice : Maybe String
    , failure : Maybe String
    , writes : Int
    }


type Msg
    = TableMsg Table.Msg
    | GotTags (Result Api.Failure (List Admin.Tag))
    | OpenNew
    | Edit Admin.Tag
    | ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Admin.Tag)
    | SetArchived Admin.Tag Bool
    | Archived (Result Api.Failure Admin.Tag)
    | Cancel
    | DismissNotice
    | Retry


init : Locale -> State
init l =
    { table = Table.init "tags"
    , tags = Remote.NotAsked
    , modal = Modal.init "tag-dialog"
    , form = Form.init (form l)
    , editing = Nothing
    , notice = Nothing
    , failure = Nothing
    , writes = 0
    }


open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state | tags = Remote.refresh state.tags, notice = Nothing, failure = Nothing }
    , Api.get l "/api/tags?all=1" Admin.tagList GotTags
    )


tone : String -> Theme.Tone
tone color =
    case color of
        "info" ->
            Theme.Info

        "success" ->
            Theme.Success

        "warning" ->
            Theme.Warning

        "danger" ->
            Theme.Danger

        _ ->
            Theme.Neutral


colorName : Locale -> String -> String
colorName l color =
    case color of
        "info" ->
            Copy.p l "Blå" "Blue"

        "success" ->
            Copy.p l "Grønn" "Green"

        "warning" ->
            Copy.p l "Gul" "Amber"

        "danger" ->
            Copy.p l "Rød" "Red"

        _ ->
            Copy.p l "Grå" "Grey"


colorHex : String -> String
colorHex color =
    case color of
        "info" ->
            "#2563eb"

        "success" ->
            "#16a34a"

        "warning" ->
            "#d97706"

        "danger" ->
            "#dc2626"

        _ ->
            "#6b7280"


colorOption : Locale -> String -> Select.Option String
colorOption l color =
    Select.option color (colorName l color)
        |> (\option -> Color.hex (colorHex color) |> Maybe.map (\c -> Select.withColor c option) |> Maybe.withDefault option)


{-| The third part is `True` when the session ended.
-}
update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Bool )
update l seed msg state =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state | table = table }, Cmd.map TableMsg cmd, False )

        GotTags (Ok tags) ->
            ( { state | tags = Remote.settle state.tags (Ok tags) }, Cmd.none, False )

        GotTags (Err error) ->
            ( { state | tags = Remote.settle state.tags (Err error.problem) }, Cmd.none, Api.expired error )

        OpenNew ->
            let
                ( modal, cmd ) =
                    Modal.open "tag-new" state.modal
            in
            ( { state | modal = modal, form = Form.init (form l), editing = Nothing, notice = Nothing }, Cmd.map ModalMsg cmd, False )

        Edit tag ->
            let
                ( modal, cmd ) =
                    Modal.open ("tag-edit-" ++ String.fromInt tag.id) state.modal

                f =
                    Form.fields (form l)

                fresh =
                    Form.init (form l)
                        |> Form.set f.name tag.name
                        |> Form.set f.color (Just tag.color)
                        |> Form.markClean
            in
            ( { state | modal = modal, form = fresh, editing = Just tag, notice = Nothing }, Cmd.map ModalMsg cmd, False )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next }, Cmd.map FormMsg cmd, False )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

                Just request ->
                    let
                        v =
                            request.values

                        key =
                            seed ++ "-tag-" ++ String.fromInt (state.writes + 1)

                        send =
                            case state.editing of
                                Just tag ->
                                    Api.write l "PUT" key ("/api/tags/" ++ String.fromInt tag.id) (encode v tag.archived tag.version) Admin.tag

                                Nothing ->
                                    Api.write l "POST" key "/api/tags" (E.object [ ( "name", E.string v.name ), ( "color", E.string v.color ) ]) Admin.tag
                    in
                    ( { state | form = attempt.state, writes = state.writes + 1 }
                    , Cmd.batch [ Cmd.map FormMsg attempt.cmd, send (Saved request.ticket) ]
                    , False
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.p l "Merket er lagret." "Tag saved.") |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok tag ->
                    let
                        ( closed, closeCmd ) =
                            Modal.close state.modal
                    in
                    ( { state
                        | form = Form.markClean next
                        , modal = closed
                        , tags = Remote.map (upsert tag) state.tags
                        , notice = Just (Copy.p l (tag.name ++ " er lagret.") (tag.name ++ " was saved."))
                      }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg closeCmd ]
                    , False
                    )

                Err error ->
                    ( { state | form = next }, Cmd.map FormMsg cmd, Api.expired error )

        SetArchived tag archived ->
            ( { state | notice = Nothing, failure = Nothing, writes = state.writes + 1 }
            , Api.write l
                "PUT"
                (seed ++ "-tag-" ++ String.fromInt (state.writes + 1))
                ("/api/tags/" ++ String.fromInt tag.id)
                (encode { name = tag.name, color = tag.color } archived tag.version)
                Admin.tag
                Archived
            , False
            )

        Archived (Ok tag) ->
            ( { state
                | tags = Remote.map (upsert tag) state.tags
                , notice =
                    Just
                        (if tag.archived then
                            Copy.p l (tag.name ++ " er arkivert. Sakene beholder merket.") (tag.name ++ " was archived. Its tickets keep it.")

                         else
                            Copy.p l (tag.name ++ " kan brukes igjen.") (tag.name ++ " can be used again.")
                        )
              }
            , Cmd.none
            , False
            )

        Archived (Err error) ->
            ( { state | failure = Just error.message }, Cmd.none, Api.expired error )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, False )

        DismissNotice ->
            ( { state | notice = Nothing, failure = Nothing }, Cmd.none, False )

        Retry ->
            let
                ( next, cmd ) =
                    open l state
            in
            ( next, cmd, False )


encode : Values -> Bool -> Int -> E.Value
encode v archived version =
    E.object
        [ ( "name", E.string v.name )
        , ( "color", E.string v.color )
        , ( "archived", E.bool archived )
        , ( "version", E.int version )
        ]


upsert : Admin.Tag -> List Admin.Tag -> List Admin.Tag
upsert tag tags =
    if List.any (\t -> t.id == tag.id) tags then
        List.map
            (\t ->
                if t.id == tag.id then
                    tag

                else
                    t
            )
            tags

    else
        tag :: tags


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Merker" "Tags")
            , PageHeader.subtitle (Copy.p l "Farge, navn og bruk. Arkiverte merker tilbys ikke på nye saker." "Colour, name and use. Archived tags are not offered on new tickets.")
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.small, Button.id "tag-new", Button.icon Icon.plus, Button.onClick OpenNew, Button.settings settings ] (Copy.p l "Nytt merke" "New tag") ]
            ]
        , case ( state.failure, state.notice ) of
            ( Just text, _ ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "tag-notice", Alert.onDismiss DismissNotice, Alert.settings settings ] text

            ( Nothing, Just text ) ->
                Alert.view [ Alert.tone Theme.Success, Alert.id "tag-notice", Alert.onDismiss DismissNotice, Alert.settings settings ] text

            _ ->
                Html.text ""
        , Table.view TableMsg
            [ Table.columns (columns settings)
            , Table.remote state.tags
            , Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.searchable
            , Table.searchPlaceholder (Copy.p l "Søk i merker" "Search tags")
            , Table.ariaLabel (Copy.p l "Merker" "Tags")
            , Table.onRetry Retry
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen merker ennå" "No tags yet"), EmptyState.settings settings ]
            ]
            state.table
        ]


columns : Settings -> List (Table.Column Admin.Tag Msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "name") (Copy.p l "Merke" "Tag") (\t -> Tag.view [ Tag.tone (tone t.color), Tag.settings settings ] t.name) [ Table.minWidth 180, Table.sortText .name ]
    , Table.text (id "color") (Copy.p l "Farge" "Colour") (.color >> colorName l) []
    , Table.int (id "uses") (Copy.p l "Brukt på saker" "Used on tickets") .uses []
    , Table.custom (id "status")
        (Copy.p l "Status" "Status")
        (\t ->
            if t.archived then
                Badge.status Theme.Neutral (Copy.p l "Arkivert" "Archived")

            else
                Badge.status Theme.Success (Copy.p l "Aktiv" "Active")
        )
        [ Table.sortWith (\a b -> compare (boolInt a.archived) (boolInt b.archived)) ]
    , Table.actions (id "row")
        (Copy.p l "Handlinger" "Actions")
        (\t ->
            [ Button.view
                [ Button.secondary, Button.small, Button.id ("tag-edit-" ++ String.fromInt t.id), Button.icon Icon.edit, Button.onClick (Edit t), Button.settings settings ]
                (Copy.p l "Rediger" "Edit")
            , if t.archived then
                Button.view
                    [ Button.secondary, Button.small, Button.id ("tag-restore-" ++ String.fromInt t.id), Button.onClick (SetArchived t False), Button.settings settings ]
                    (Copy.p l "Gjenopprett" "Restore")

              else
                Button.view
                    [ Button.secondary, Button.small, Button.id ("tag-archive-" ++ String.fromInt t.id), Button.onClick (SetArchived t True), Button.settings settings ]
                    (Copy.p l "Arkiver" "Archive")
            ]
        )
        []
    ]


boolInt : Bool -> Int
boolInt b =
    if b then
        1

    else
        0


overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        title =
            case state.editing of
                Just _ ->
                    Copy.p l "Rediger merke" "Edit tag"

                Nothing ->
                    Copy.p l "Nytt merke" "New tag"
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.settings settings ]
        state.modal
        title
        [ FormLayout.view [ FormLayout.id "tag-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel title ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.select bound f.color (Remote.Loaded (List.map (colorOption l) colors)) [ Select.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "tag-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "tag-save", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre" "Save")
                ]
            ]
        ]
    ]
