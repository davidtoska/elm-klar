module Page.Notices exposing (Model, Msg, init, isOpen, overlays, update, view)

{-| Screen 16, absence notices: the list (student, days, reason, source, who recorded it), the
drawer that records or changes one, and the sentence before saving ("3 marks already taken will
change to excused"), which the server's preview answers. The same drawer opens at once on
`/attendance/notices/new`, which is what the palette's "Record absence notice" goes to.
-}

import Api
import Api.Json
import Api.Notices as Notices exposing (Notice)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DateRangePicker as DateRangePicker
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.NoticeSpec as Spec
import Route
import RouteTitle
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Notice
    , drawer : Drawer.State
    , form : Form.State ()
    , editing : Maybe Notice
    , theirs : Maybe Notice
    , found : Remote (List (Select.Option Int))
    , searched : String
    , preview : Remote Int
    , previewed : String
    , dialog : ConfirmDialog.State
    , deleting : Maybe Notice
    , keys : KlarApi.Keys

    -- new at every opening of the drawer: the same notice twice is two notices, not a retry
    , formKeys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Notice)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Notice))
    | OpenNew
    | OpenEdit Notice
    | CloseDrawer
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Notices.Saved)
    | LoadAgain
    | Focused
    | GotFound String (Result Remote.Problem (List (Select.Option Int)))
    | RetryStudents
    | GotPreview String (Result Remote.Problem Int)
    | Ask Notice
    | DialogMsg ConfirmDialog.Msg
    | ConfirmDelete
    | CancelDelete
    | Deleted (KlarApi.Reply Notices.Saved)


{-| The page of the route; `opened` is the `/new` route, which starts with the drawer open.
-}
init : Context -> String -> String -> Bool -> ( Model, Cmd Msg )
init context nonce query opened =
    let
        ( state, cmd, _ ) =
            send context (ServerList.fromQueryString query (ServerList.init "notices" []).state)

        model =
            { list = state
            , drawer = Drawer.init "notice-drawer"
            , form = Form.init Spec.form |> Form.markClean
            , editing = Nothing
            , theirs = Nothing
            , found = Remote.NotAsked
            , searched = ""
            , preview = Remote.NotAsked
            , previewed = ""
            , dialog = ConfirmDialog.init "notice-delete-dialog"
            , deleting = Nothing
            , keys = KlarApi.keys nonce
            , formKeys = KlarApi.keys (nonce ++ "-form")
            }
    in
    if opened && Context.can context "attendance.amend" then
        let
            ( next, openCmd ) =
                openNew context { model | list = state }
        in
        ( next, Cmd.batch [ cmd, openCmd ] )

    else
        ( { model | list = state }, cmd )


send : Context -> ServerList.Step Int Notice -> ( ServerList.State Int Notice, Cmd Msg, Effect )
send context step =
    ListKit.follow
        { language = Context.language context.settings
        , path = "absence-notices"
        , route = Route.Notices
        , params = []
        , decoder = Notices.noticeDecoder
        , toList = ListMsg
        , toAnswer = Answered
        }
        step


{-| The form of a notice is open: the address `/attendance/notices/new` says so only while it is.
-}
isOpen : Model -> Bool
isOpen model =
    Drawer.isOpen model.drawer


openNew : Context -> Model -> ( Model, Cmd Msg )
openNew context model =
    let
        ( drawer, cmd ) =
            Drawer.open "notice-new" (Drawer.setInitialFocus [ Form.domId Spec.fields.student ] model.drawer)

        ( keys, formKeys ) =
            KlarApi.newKeys model.keys
    in
    ( { model
        | drawer = drawer
        , keys = keys
        , formKeys = formKeys
        , form = Form.init Spec.form |> Form.markClean
        , editing = Nothing
        , theirs = Nothing
        , found = Remote.Loading
        , searched = ""
        , preview = Remote.NotAsked
        , previewed = ""
      }
    , Cmd.batch [ Cmd.map DrawerMsg cmd, searchStudents context "" ]
    )


{-| The form on a notice as it is now.
-}
edit : Notice -> Model -> Model
edit notice model =
    { model
        | form = Form.init Spec.form |> Spec.fill notice |> Form.markClean
        , editing = Just notice
        , theirs = Nothing
        , preview = Remote.NotAsked
        , previewed = ""
    }


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            listStep context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    listStep context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        OpenNew ->
            let
                ( next, cmd ) =
                    openNew context model
            in
            ( next, cmd, NoEffect )

        OpenEdit notice ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("notice-edit-" ++ String.fromInt notice.id) (Drawer.setInitialFocus [ Form.domId Spec.fields.period ] model.drawer)
            in
            previewIfChanged context (edit notice { model | drawer = drawer })
                |> (\( next, previewCmd ) -> ( next, Cmd.batch [ Cmd.map DrawerMsg cmd, previewCmd ], NoEffect ))

        LoadAgain ->
            previewIfChanged context (model.theirs |> Maybe.map (\notice -> edit notice model) |> Maybe.withDefault model)
                |> (\( next, previewCmd ) -> ( next, Cmd.batch [ Klar.focus (Form.domId Spec.fields.text) Focused, previewCmd ], NoEffect ))

        Focused ->
            ( model, Cmd.none, NoEffect )

        CloseDrawer ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( drawer, cmd ) =
                        Drawer.close model.drawer
                in
                ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update Spec.form inner model.form

                typed =
                    Form.query Spec.fields.student form

                ( found, asked ) =
                    if typed /= Form.query Spec.fields.student model.form then
                        ( Remote.refresh model.found, searchStudents context typed )

                    else
                        ( model.found, Cmd.none )

                ( next, previewCmd ) =
                    previewIfChanged context { model | form = form, found = found }
            in
            ( { next | searched = typed }, Cmd.batch [ Cmd.map FormMsg cmd, asked, previewCmd ], NoEffect )

        GotFound typed result ->
            if typed /= model.searched then
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.found result |> (\( found, effect ) -> ( { model | found = found }, Cmd.none, effect ))

        RetryStudents ->
            ( { model | found = Remote.refresh model.found }, searchStudents context model.searched, NoEffect )

        GotPreview key result ->
            if key /= model.previewed then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( preview, effect ) =
                        Ui.settle model.preview result
                in
                ( { model | preview = preview }, Cmd.none, effect )

        Save ->
            let
                attempt =
                    Form.submit (Settings.locale context.settings) Spec.form model.form

                ( method, path, version ) =
                    case model.editing of
                        Just n ->
                            ( "PUT", "/api/absence-notices/" ++ String.fromInt n.id, n.version )

                        Nothing ->
                            ( "POST", "/api/absence-notices", 0 )

                ( formKeys, sending ) =
                    Api.whenValid attempt.request
                        (\r ->
                            { language = Context.language context.settings
                            , method = method
                            , path = path
                            , body = Just (Spec.encode version r.values)
                            , decoder = Notices.savedDecoder
                            , toMsg = Saved r.ticket
                            }
                        )
                        model.formKeys
            in
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | form = attempt.state, formKeys = formKeys }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sending ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError KlarApi.submissionError) Spec.form model.form

                settled =
                    { model | form = state, formKeys = formKeys }
            in
            case result of
                Ok saved ->
                    let
                        ( drawer, closeCmd ) =
                            Drawer.close model.drawer

                        ( list, listCmd, _ ) =
                            send context (ServerList.refresh model.list)
                    in
                    ( { settled | form = Form.markClean state, drawer = drawer, editing = Nothing, list = list }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map DrawerMsg closeCmd, listCmd ]
                    , Ui.Notice (text (Settings.locale context.settings) "Fraværsmeldingen er lagret" "Absence notice saved") (marksSentence (Settings.locale context.settings) saved.marksChanged)
                    )

                Err failure ->
                    let
                        ( list, listCmd ) =
                            readAgain context failure model.list
                    in
                    ( { settled | theirs = Api.current Notices.noticeDecoder failure, list = list }
                    , Cmd.batch [ Cmd.map FormMsg cmd, listCmd ]
                    , Ui.ended result
                    )

        Ask notice ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open ("notice-delete-" ++ String.fromInt notice.id) model.dialog
            in
            ( { model | dialog = dialog, deleting = Just notice }, Cmd.map DialogMsg cmd, NoEffect )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, NoEffect )

        CancelDelete ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.dialog
                in
                ( { model | dialog = dialog, deleting = Nothing }, Cmd.map DialogMsg cmd, NoEffect )

        ConfirmDelete ->
            case model.deleting of
                Just n ->
                    let
                        ( keys, sending ) =
                            Api.write
                                { language = Context.language context.settings
                                , method = "DELETE"
                                , path = "/api/absence-notices/" ++ String.fromInt n.id
                                , body = Just (Encode.object [])
                                , decoder = Notices.savedDecoder
                                , toMsg = Deleted
                                }
                                model.keys
                    in
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog, keys = keys }, sending, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Deleted reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok saved ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        ( list, listCmd, _ ) =
                            send context (ServerList.refresh model.list)
                    in
                    ( { settled | dialog = dialog, deleting = Nothing, list = list }
                    , Cmd.batch [ Cmd.map DialogMsg cmd, listCmd ]
                    , Ui.Notice (text (Settings.locale context.settings) "Fraværsmeldingen er slettet" "Absence notice deleted") (marksSentence (Settings.locale context.settings) saved.marksChanged)
                    )

                Err failure ->
                    let
                        ( list, listCmd ) =
                            readAgain context failure model.list
                    in
                    ( { settled | dialog = ConfirmDialog.setFailed failure model.dialog, list = list }
                    , listCmd
                    , Ui.ended result
                    )


{-| The list again when somebody else changed or deleted the notice first: it shows the old one too.
-}
readAgain : Context -> Remote.Problem -> ServerList.State Int Notice -> ( ServerList.State Int Notice, Cmd Msg )
readAgain context failure list =
    if Remote.kind failure == Remote.conflict || Remote.kind failure == Remote.notFound then
        send context (ServerList.refresh list) |> (\( next, cmd, _ ) -> ( next, cmd ))

    else
        ( list, Cmd.none )


listStep : Context -> Model -> ServerList.Step Int Notice -> ( Model, Cmd Msg, Effect )
listStep context model step =
    let
        ( state, cmd, effect ) =
            send context step
    in
    ( { model | list = state }, cmd, effect )


searchStudents : Context -> String -> Cmd Msg
searchStudents context typed =
    Ui.get context.settings
        (Url.Builder.absolute [ "api", "students" ] [ Url.Builder.int "pageSize" 8, Url.Builder.string "q" typed ])
        (Api.Json.listDecoder
            (Decode.map3 (\id name number -> Select.option id (name ++ " " ++ number))
                (Decode.field "id" Decode.int)
                (Decode.map2 (\f l -> f ++ " " ++ l) (Decode.field "firstName" Decode.string) (Decode.field "lastName" Decode.string))
                (Decode.field "number" Decode.string)
            )
        )
        (GotFound typed)


{-| Ask the server what the draft would change, when the student or the days changed.
-}
previewIfChanged : Context -> Model -> ( Model, Cmd Msg )
previewIfChanged context model =
    case Form.toValues (Settings.locale context.settings) Spec.form model.form of
        Ok values ->
            let
                key =
                    Spec.valuesKey values
            in
            if key == model.previewed then
                ( model, Cmd.none )

            else
                ( { model | previewed = key, preview = Remote.refresh Remote.Loading }
                , Api.query
                    { language = Context.language context.settings
                    , path = "/api/absence-notices/preview"
                    , body = previewBody model values
                    , decoder = Notices.previewDecoder
                    , toMsg = GotPreview key
                    }
                )

        Err _ ->
            ( model, Cmd.none )


previewBody : Model -> Spec.Values -> Encode.Value
previewBody model values =
    Encode.object
        (( "id", Encode.int (model.editing |> Maybe.map .id |> Maybe.withDefault 0) )
            :: Spec.pairs 0 values
        )


marksSentence : Locale -> Int -> String
marksSentence locale n =
    case n of
        0 ->
            text locale "Ingen førte lister ble endret." "No registers already taken were changed."

        1 ->
            text locale "1 fravær i en ført liste ble endret." "1 mark in a register already taken changed."

        _ ->
            text locale (String.fromInt n ++ " fravær i førte lister ble endret.") (String.fromInt n ++ " marks in registers already taken changed.")


previewSentence : Locale -> Int -> String
previewSentence locale n =
    case n of
        0 ->
            text locale "Ingen førte lister blir endret." "No registers already taken will change."

        1 ->
            text locale "1 fravær i en ført liste blir endret." "1 mark in a register already taken will change."

        _ ->
            text locale (String.fromInt n ++ " fravær i førte lister blir endret.") (String.fromInt n ++ " marks in registers already taken will change.")


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


reasonName : Locale -> String -> String
reasonName locale reason =
    case reason of
        "illness" ->
            text locale "Sykdom" "Illness"

        "appointment" ->
            text locale "Avtale" "Appointment"

        "family" ->
            text locale "Familie" "Family"

        _ ->
            text locale "Annet" "Other"


sourceName : Locale -> String -> String
sourceName locale source =
    if source == "guardian" then
        text locale "Foresatt" "Guardian"

    else
        text locale "Kontoret" "Office"



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        amend =
            Context.can context "attendance.amend"
    in
    ListKit.frame
        { title = RouteTitle.title locale Route.Notices
        , intro = text locale "Fraværsmeldinger fra kontoret og de foresatte. En melding gjør udokumentert fravær i førte lister om til dokumentert fravær." "Absence notices from the office and the guardians. A notice turns undocumented absence in registers already taken into documented absence."
        , actions =
            if amend then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.id "notice-new"
                    , Button.onClick OpenNew
                    , Button.settings settings
                    ]
                    (text locale "Registrer melding" "Record notice")
                ]

            else
                []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Fraværsmeldinger" "Absence notices")
            , Table.settings settings
            , Table.columns (columns settings amend)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter elev" "Search by student")
            , Table.pageSizes [ 25, 50 ]
            , Table.sortableColumns (List.map Table.columnId [ "from", "student" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen fraværsmeldinger" "No absence notices") ]
            ]
            model.list
        )


columns : Settings.Settings -> Bool -> List (Table.Column Notice Msg)
columns settings amend =
    let
        locale =
            Settings.locale settings

        actions n =
            if amend then
                Layout.row [ Layout.gap 2 ]
                    [ Button.view
                        [ Button.small
                        , Button.secondary
                        , Button.id ("notice-edit-" ++ String.fromInt n.id)
                        , Button.onClick (OpenEdit n)
                        , Button.title (text locale "Endre meldingen for " "Change the notice of " ++ n.student)
                        , Button.settings settings
                        ]
                        (text locale "Endre" "Change")
                    , Button.view
                        [ Button.small
                        , Button.secondary
                        , Button.id ("notice-delete-" ++ String.fromInt n.id)
                        , Button.onClick (Ask n)
                        , Button.title (text locale "Slett meldingen for " "Delete the notice of " ++ n.student)
                        , Button.settings settings
                        ]
                        (text locale "Slett" "Delete")
                    ]

            else
                Html.text ""
    in
    [ Table.text (Table.columnId "student")
        (text locale "Elev" "Student")
        .student
        [ Table.minWidth 200, Table.cell (\n -> ListKit.link settings (Route.StudentDetail n.studentId) n.student) ]
    , Table.text (Table.columnId "from")
        (text locale "Dager" "Days")
        (\n -> Ui.date settings n.from ++ " – " ++ Ui.date settings n.to)
        [ Table.minWidth 200 ]
    , Table.text (Table.columnId "reason") (text locale "Grunn" "Reason") (.reason >> reasonName locale) [ Table.width 120, Table.unsortable ]
    , Table.text (Table.columnId "source") (text locale "Kilde" "Source") (.source >> sourceName locale) [ Table.width 110, Table.unsortable ]
    , Table.text (Table.columnId "recordedBy") (text locale "Registrert av" "Recorded by") .recordedBy [ Table.minWidth 150, Table.unsortable ]
    , Table.text (Table.columnId "actions") (text locale "Handling" "Action") (\_ -> "") [ Table.minWidth 190, Table.unsortable, Table.cell actions ]
    ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        name =
            model.deleting |> Maybe.map .student |> Maybe.withDefault ""
    in
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseDrawer
        , Drawer.busy (saving model)
        , Drawer.large
        , Drawer.settings settings
        ]
        model.drawer
        (if model.editing == Nothing then
            text locale "Registrer fraværsmelding" "Record absence notice"

         else
            text locale "Endre fraværsmelding" "Change absence notice"
        )
        [ viewForm context model ]
    , ConfirmDialog.view DialogMsg
        [ ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.message (text locale ("Slette meldingen for " ++ name ++ "? Dokumentert fravær den dekket blir udokumentert igjen.") ("Delete the notice of " ++ name ++ "? Absence it documented becomes undocumented again."))
        , ConfirmDialog.confirmLabel (text locale "Slett" "Delete")
        , ConfirmDialog.onConfirm ConfirmDelete
        , ConfirmDialog.onCancel CancelDelete
        , ConfirmDialog.settings settings
        ]
        model.dialog
        (text locale "Slette meldingen?" "Delete the notice?")
    ]


viewForm : Context -> Model -> Html Msg
viewForm context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg Spec.form model.form

        f =
            Spec.fields
    in
    FormLayout.view
        [ FormLayout.id "notice-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
        [ if model.theirs == Nothing then
            Html.text ""

          else
            Ui.loadAgain settings { name = "notice", onLoad = LoadAgain }
        , FormLayout.requiredNote [ FormLayout.settings settings ]
        , Form.summary bound
        , Form.select bound f.student model.found [ Select.serverSearch, Select.onRetry RetryStudents, Select.readOnly (model.editing /= Nothing), Select.settings settings ]
        , Form.dateRangePicker bound f.period [ DateRangePicker.maxRangeDays 30, DateRangePicker.settings settings ]
        , Form.select bound
            f.reason
            (Remote.Loaded (List.map (\r -> Select.option r (reasonName locale r)) Spec.reasons))
            [ Select.settings settings ]
        , Form.textArea bound f.text [ TextArea.settings settings ]
        , Form.textInput bound f.reportedBy [ TextInput.settings settings ]
        , case model.preview of
            Remote.NotAsked ->
                -- the line has its place from the start: one that came when a field was left moved Save away from the press on it
                Alert.view [ Alert.tone Theme.Info, Alert.id "notice-preview", Alert.polite, Alert.settings settings ]
                    (text locale "Velg elev, dager og årsak for å se hvor mange førte lister som endres." "Choose a student, days and a reason to see how many registers already taken will change.")

            Remote.Failed _ ->
                Alert.view [ Alert.tone Theme.Warning, Alert.id "notice-preview", Alert.polite, Alert.settings settings ]
                    (text locale "Kunne ikke telle førte lister. Du kan lagre likevel." "The registers already taken could not be counted. You can save all the same.")

            remote ->
                Alert.view [ Alert.tone Theme.Info, Alert.id "notice-preview", Alert.polite, Alert.settings settings ]
                    (case Remote.toMaybe remote of
                        Just n ->
                            previewSentence locale n

                        Nothing ->
                            text locale "Teller førte lister …" "Counting registers already taken …"
                    )
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "notice-cancel", Button.onClick CloseDrawer, Button.settings settings ] (text locale "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.loading (saving model), Button.id "notice-save", Button.settings settings ]
                (text locale "Lagre" "Save")
            ]
        ]
