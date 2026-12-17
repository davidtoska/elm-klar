module Page.Macro exposing (Msg, Out(..), State, Target(..), init, isDirty, open, update, view)

{-| The macro editor (screen 18), `/macros/new` and `/macros/:id`: name, description,
visibility, a reply in English (required) and Norwegian (optional) with the placeholders as
toolbar buttons, ordered actions as the rows of a form group, and a live preview of the text
in the chosen language rendered by the server (an unknown placeholder is a problem on the
body field). One Idempotency-Key per attempt and the `version` of the macro: a 409 says so.
-}

import Api
import Api.Admin as Admin
import Api.Macros as Macros exposing (Macro)
import Api.Tickets as Tickets
import Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Route


type Target
    = New
    | Edit Int


type Out
    = Stay
    | Expired
    | Done String
    | Cancelled


type alias ActionFields =
    { kind : Form.Field (Maybe String)
    , value : Form.Field (Maybe String)
    }


type alias ActionValues =
    { kind : String, value : String }


type alias Fields =
    { name : Form.Field String
    , description : Form.Field String
    , queue : Form.Field (Maybe Int)
    , internal : Form.Field Bool
    , active : Form.Field Bool
    , bodyEn : Form.Field String
    , bodyNb : Form.Field String
    , actions : Form.Field (Form.Rows ActionFields)
    }


type alias Values =
    { name : String
    , description : Maybe String
    , queue : Maybe Int
    , internal : Bool
    , active : Bool
    , bodyEn : String
    , bodyNb : Maybe String
    , actions : List ActionValues
    }


actionForm : Locale -> Form.Form () ActionFields ActionValues
actionForm l =
    Spec.define "action" ActionFields ActionValues
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Handling" "Action") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.string (Copy.p l "Verdi" "Value") |> Spec.required |> Spec.serverKey "value")
        |> Spec.build


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "macro" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text (Copy.p l "Beskrivelse" "Description") |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.choice Ids.int (Copy.p l "Synlig for" "Visible to") |> Spec.serverKey "queueId")
        |> Spec.with (Spec.toggle (Copy.p l "Internt notat" "Internal note") |> Spec.serverKey "internal")
        |> Spec.with (Spec.toggle (Copy.p l "Aktiv" "Active") |> Spec.initial True |> Spec.serverKey "active")
        |> Spec.with (Spec.text (Copy.p l "Svartekst (engelsk)" "Reply text (English)") |> Spec.required |> Spec.rules [ Validate.maxLength 5000 ] |> Spec.serverKey "body")
        |> Spec.with (Spec.text (Copy.p l "Svartekst (norsk)" "Reply text (Norwegian)") |> Spec.rules [ Validate.maxLength 5000 ] |> Spec.serverKey "bodyNb")
        |> Spec.with (Spec.rows { label = Copy.p l "Handlinger" "Actions", item = Copy.p l "Handling" "Action" } (actionForm l) |> Spec.atMost 8 |> Spec.serverKey "actions")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


type alias State =
    { form : Form.State ()
    , target : Maybe Target
    , loaded : Remote Macro
    , queues : Remote (List (Select.Option Int))
    , tags : Remote (List Tickets.Tag)
    , lang : String
    , preview : Maybe String
    , previewSeq : Int
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Macro)
    | GotMacros Int (Result Api.Failure (List Macro))
    | GotQueues (Result Api.Failure (List { id : Int, name : String }))
    | GotTags (Result Api.Failure (List Tickets.Tag))
    | GotPreview Int (Result Api.Failure Macros.Preview)
    | SetLang String
    | Cancel
    | Retry


init : Locale -> State
init l =
    { form = Form.init (form l)
    , target = Nothing
    , loaded = Remote.NotAsked
    , queues = Remote.NotAsked
    , tags = Remote.NotAsked
    , lang = "en"
    , preview = Nothing
    , previewSeq = 0
    , key = Nothing
    , writes = 0
    }


isDirty : State -> Bool
isDirty state =
    Form.isDirty state.form


open : Locale -> Target -> State -> ( State, Cmd Msg )
open l target state =
    let
        fresh =
            init l

        base =
            { fresh | target = Just target, queues = Remote.Loading, tags = Remote.Loading, writes = state.writes }

        common =
            [ Api.get l "/api/queues" Admin.queues GotQueues, Api.get l "/api/tags" Tickets.tags GotTags ]
    in
    case target of
        New ->
            ( base, Cmd.batch common )

        Edit id ->
            ( { base | loaded = Remote.Loading }
            , Cmd.batch (Api.get l "/api/macros" Macros.list (GotMacros id) :: common)
            )


fill : Locale -> Macro -> Form.State () -> Form.State ()
fill l macro state =
    let
        f =
            fields l

        withQueue =
            case macro.queueId of
                Just id ->
                    Form.setOption f.queue (Select.option id macro.queue)

                Nothing ->
                    Form.set f.queue Nothing
    in
    state
        |> Form.set f.name macro.name
        |> Form.set f.description macro.description
        |> withQueue
        |> Form.set f.internal macro.internal
        |> Form.set f.active macro.active
        |> Form.set f.bodyEn (Dict.get "en" macro.bodies |> Maybe.withDefault "")
        |> Form.set f.bodyNb (Dict.get "nb" macro.bodies |> Maybe.withDefault "")
        |> Form.fillRows f.actions
            (\a row -> Form.set row.kind (Just a.kind) >> Form.set row.value (Just a.value))
            macro.actions
        |> Form.markClean


bodyField : Locale -> String -> Form.Field String
bodyField l lang =
    if lang == "nb" then
        (fields l).bodyNb

    else
        (fields l).bodyEn


activeText : Locale -> String -> Form.State () -> String
activeText l lang state =
    if lang == "nb" then
        Form.get (fields l).bodyNb state

    else
        Form.get (fields l).bodyEn state


{-| When a row's kind changes its value no longer fits: it is cleared, or set when the kind
has one choice only.
-}
resetValues : Locale -> Form.State () -> Form.State () -> Form.State ()
resetValues l before after =
    List.foldl
        (\row acc ->
            let
                kind =
                    Form.get row.kind acc
            in
            if kind /= Form.get row.kind before then
                Form.set row.value
                    (if kind == Just "assignTo" then
                        Just "me"

                     else
                        Nothing
                    )
                    acc

            else
                acc
        )
        after
        (Form.rowFields (fields l).actions after)


previewCmd : Locale -> String -> Int -> String -> Cmd Msg
previewCmd l lang seq text =
    Api.write l "POST" "" "/api/macros/preview" (E.object [ ( "body", E.string text ), ( "language", E.string lang ) ]) Macros.preview (GotPreview seq)


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    let
        f =
            fields l
    in
    case msg of
        FormMsg inner ->
            let
                ( moved, cmd ) =
                    Form.update (form l) inner state.form

                next =
                    resetValues l state.form moved

                before =
                    activeText l state.lang state.form

                after =
                    activeText l state.lang next
            in
            if before /= after then
                case Macros.unknownPlaceholder after of
                    Just bad ->
                        let
                            ( rejected, rejectCmd ) =
                                Form.rejected [ Form.problem (bodyField l state.lang) (Copy.p l ("Ukjent plassholder " ++ bad ++ ".") ("Unknown placeholder " ++ bad ++ ".")) ] (form l) next
                        in
                        ( { state | form = rejected, key = Nothing, preview = Nothing, previewSeq = state.previewSeq + 1 }
                        , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormMsg rejectCmd ]
                        , Stay
                        )

                    Nothing ->
                        ( { state | form = next, key = Nothing, previewSeq = state.previewSeq + 1 }
                        , Cmd.batch [ Cmd.map FormMsg cmd, previewCmd l state.lang (state.previewSeq + 1) after ]
                        , Stay
                        )

            else
                ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, Stay )

        SetLang lang ->
            ( { state | lang = lang, preview = Nothing, previewSeq = state.previewSeq + 1 }
            , previewCmd l lang (state.previewSeq + 1) (activeText l lang state.form)
            , Stay
            )

        GotPreview seq (Ok preview) ->
            if seq == state.previewSeq then
                ( { state | preview = Just preview.body }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        GotPreview seq (Err error) ->
            if seq /= state.previewSeq then
                ( state, Cmd.none, Stay )

            else
                let
                    ( field, key ) =
                        if state.lang == "nb" then
                            ( f.bodyNb, "bodyNb" )

                        else
                            ( f.bodyEn, "body" )
                in
                case Dict.get key error.fields of
                    Just text ->
                        let
                            ( next, cmd ) =
                                Form.rejected [ Form.problem field text ] (form l) state.form
                        in
                        ( { state | form = next, preview = Nothing }, Cmd.map FormMsg cmd, Stay )

                    Nothing ->
                        ( state, Cmd.none, expired error )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( seed ++ "-macro-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                        version =
                            Remote.toMaybe state.loaded |> Maybe.map .version |> Maybe.withDefault 0

                        ( method, path ) =
                            case state.target of
                                Just (Edit id) ->
                                    ( "PUT", "/api/macros/" ++ String.fromInt id )

                                _ ->
                                    ( "POST", "/api/macros" )
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l method key path (encode version request.values) Macros.macro (Saved request.ticket)
                        ]
                    , Stay
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> Copy.p l "Makroen er lagret." "The macro is saved.") |> Result.mapError Api.toSubmission)
                        (form l)
                        state.form
            in
            case result of
                Ok macro ->
                    ( { state | form = Form.markClean next, key = Nothing }, Cmd.map FormMsg cmd, Done macro.name )

                Err error ->
                    let
                        lang =
                            if Dict.member "bodyNb" error.fields && not (Dict.member "body" error.fields) then
                                "nb"

                            else if Dict.member "body" error.fields then
                                "en"

                            else
                                state.lang
                    in
                    ( { state | form = next, lang = lang }, Cmd.map FormMsg cmd, expired error )

        GotMacros id (Ok macros) ->
            case List.filter (\m -> m.id == id) macros of
                macro :: _ ->
                    ( { state | loaded = Remote.settle state.loaded (Ok macro), form = fill l macro state.form }, Cmd.none, Stay )

                [] ->
                    ( { state | loaded = Remote.settle state.loaded (Err (Remote.problem Remote.notFound)) }, Cmd.none, Stay )

        GotMacros _ (Err error) ->
            ( { state | loaded = Remote.settle state.loaded (Err error.problem) }, Cmd.none, expired error )

        GotQueues (Ok queues) ->
            ( { state | queues = Remote.settle state.queues (Ok (List.map (\q -> Select.option q.id q.name) queues)) }, Cmd.none, Stay )

        GotQueues (Err error) ->
            ( { state | queues = Remote.settle state.queues (Err error.problem) }, Cmd.none, expired error )

        GotTags (Ok tags) ->
            ( { state | tags = Remote.settle state.tags (Ok tags) }, Cmd.none, Stay )

        GotTags (Err error) ->
            ( { state | tags = Remote.settle state.tags (Err error.problem) }, Cmd.none, expired error )

        Cancel ->
            ( state, Cmd.none, Cancelled )

        Retry ->
            case state.target of
                Just target ->
                    let
                        ( next, cmd ) =
                            open l target state
                    in
                    ( next, cmd, Stay )

                Nothing ->
                    ( state, Cmd.none, Stay )


expired : Api.Failure -> Out
expired error =
    if Remote.kind error.problem == Remote.unauthorized then
        Expired

    else
        Stay


encode : Int -> Values -> E.Value
encode version values =
    let
        nb =
            case values.bodyNb of
                Just text ->
                    [ ( "nb", E.string text ) ]

                Nothing ->
                    []
    in
    E.object
        [ ( "name", E.string values.name )
        , ( "description", E.string (Maybe.withDefault "" values.description) )
        , ( "queueId", Maybe.map E.int values.queue |> Maybe.withDefault E.null )
        , ( "internal", E.bool values.internal )
        , ( "active", E.bool values.active )
        , ( "bodies", E.object (( "en", E.string values.bodyEn ) :: nb) )
        , ( "actions", E.list (\a -> E.object [ ( "kind", E.string a.kind ), ( "value", E.string a.value ) ]) values.actions )
        , ( "version", E.int version )
        ]



-- VIEW


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings

        title =
            case state.target of
                Just (Edit _) ->
                    Copy.p l "Rediger makro" "Edit macro"

                _ ->
                    Copy.p l "Ny makro" "New macro"
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view [ PageHeader.title title, PageHeader.backLink { href = Route.href Route.Macros, label = Copy.back l } ]
        , Layout.stack [ Layout.gap 16, Layout.id "macro-form-body" ]
            (case state.target of
                Just (Edit _) ->
                    RemoteView.view
                        [ RemoteView.onRetry Retry, RemoteView.id "macro-form-region", RemoteView.loadingLabel (Copy.p l "Laster makroen" "Loading the macro"), RemoteView.settings settings ]
                        state.loaded
                        (\_ -> [ formCard settings state ])

                _ ->
                    [ formCard settings state ]
            )
        ]


tools : Locale -> List MarkdownEditor.Tool
tools l =
    let
        insert label icon text =
            MarkdownEditor.insertTool { label = label, icon = icon, text = text }
    in
    [ MarkdownEditor.bold
    , MarkdownEditor.italic
    , MarkdownEditor.link
    , MarkdownEditor.bulletList
    , MarkdownEditor.separator
    , insert (Copy.p l "Kundens navn" "Customer name") Icon.user "{{customer.name}}"
    , insert (Copy.p l "Kundens fornavn" "Customer first name") Icon.user "{{customer.firstName}}"
    , insert (Copy.p l "Agentens navn" "Agent name") Icon.user "{{agent.name}}"
    , insert (Copy.p l "Agentens signatur" "Agent signature") Icon.edit "{{agent.signature}}"
    , insert (Copy.p l "Saksnummer" "Ticket number") Icon.hash "{{ticket.id}}"
    , insert (Copy.p l "Saksemne" "Ticket subject") Icon.fileText "{{ticket.subject}}"
    , insert (Copy.p l "Organisasjon" "Organisation") Icon.building "{{organisation.name}}"
    ]


formCard : Settings -> State -> Html Msg
formCard settings state =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        tagPairs =
            Remote.toMaybe state.tags |> Maybe.withDefault [] |> List.map (\t -> ( String.fromInt t.id, t.name ))

        body =
            if state.lang == "nb" then
                f.bodyNb

            else
                f.bodyEn
    in
    Card.view []
        [ FormLayout.view [ FormLayout.id "macro-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel (Copy.p l "Makro" "Macro") ]
            [ Form.summary bound
            , Form.textInput bound f.name [ TextInput.autofocus, TextInput.settings settings ]
            , Form.textInput bound f.description [ TextInput.settings settings ]
            , Form.select bound f.queue state.queues [ Select.clearable, Select.placeholder (Copy.p l "Alle køer" "All queues"), Select.settings settings ]
            , Form.switch bound f.internal [ Switch.hint (Copy.p l "Svaret legges inn som internt notat, ikke sendt til kunden." "The text is posted as an internal note, not sent to the customer."), Switch.settings settings ]
            , Form.switch bound f.active [ Switch.settings settings ]
            , SegmentedControl.view
                [ SegmentedControl.id "macro-language"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.p l "Språk" "Language")
                , SegmentedControl.options [ SegmentedControl.option "en" "English", SegmentedControl.option "nb" "Norsk" ]
                , SegmentedControl.selected state.lang
                , SegmentedControl.onChange SetLang
                ]
            , Form.markdownEditor bound body [ MarkdownEditor.toolbar (tools l), MarkdownEditor.rows 8, MarkdownEditor.settings settings ]
            , previewView settings state
            , actionRows settings tagPairs state
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Layout.spacer
                , Button.view [ Button.secondary, Button.id "macro-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "macro-submit", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre" "Save")
                ]
            ]
        ]


previewView : Settings -> State -> Html Msg
previewView settings state =
    let
        l =
            Settings.locale settings
    in
    case state.preview of
        Just text ->
            Layout.stack [ Layout.gap 4, Layout.id "macro-preview" ]
                [ Text.headingAt 3 (Copy.p l "Forhåndsvisning" "Preview")
                , Markdown.view [ Markdown.settings settings, Markdown.headingOffset 3 ] text
                ]

        Nothing ->
            Html.text ""


actionRows : Settings -> List ( String, String ) -> State -> Html Msg
actionRows settings tagPairs state =
    let
        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        kindOptions =
            Remote.Loaded (List.map (\k -> Select.option k (kindName l k)) Macros.kinds)

        row i fieldsOfRow =
            let
                kind =
                    Form.get fieldsOfRow.kind state.form |> Maybe.withDefault ""

                values =
                    Remote.Loaded (List.map (\( v, label ) -> Select.option v label) (Macros.valueOptions l tagPairs kind))
            in
            Layout.row [ Layout.gap 8, Layout.wrap ]
                [ Form.select bound fieldsOfRow.kind kindOptions [ Select.settings settings ]
                , Form.select bound fieldsOfRow.value values [ Select.settings settings ]
                , Form.moveRowUp bound f.actions i [ Button.settings settings ]
                , Form.moveRowDown bound f.actions i [ Button.settings settings ]
                , Form.removeRow bound f.actions i [ Button.settings settings ]
                ]
    in
    Layout.stack [ Layout.gap 8, Layout.id "macro-actions" ]
        (Text.headingAt 3 (Copy.p l "Handlinger" "Actions")
            :: Text.paragraph (Copy.p l "Utføres i denne rekkefølgen når makroen brukes." "Done in this order when the macro is applied.")
            :: List.indexedMap row (Form.rowFields f.actions state.form)
            ++ [ Form.addRow bound f.actions [ Button.secondary, Button.settings settings ] (Copy.p l "Legg til handling" "Add action") ]
        )


kindName : Locale -> String -> String
kindName l kind =
    case kind of
        "setStatus" ->
            Copy.p l "Sett status" "Set status"

        "setPriority" ->
            Copy.p l "Sett prioritet" "Set priority"

        "addTag" ->
            Copy.p l "Legg til merke" "Add tag"

        "removeTag" ->
            Copy.p l "Fjern merke" "Remove tag"

        _ ->
            Copy.p l "Tildel" "Assign"
