module Page.Release exposing
    ( Model
    , Msg(..)
    , init
    , overlays
    , printView
    , update
    , view
    )

{-| One release (screen 30): its numbers, its issues by status and its notes, the form with a draft of
the notes from the finished issues, and "Mark released", which asks where the open issues go. The same
model draws the notes as a printed document.
-}

import Api exposing (Issue)
import Api.Releases as Api exposing (Detail, Release)
import Context exposing (Context)
import Copy
import Copy.Failure
import Copy.Releases as T
import Copy.SprintReport as Report
import Discard
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Projects.Event as Event exposing (Event)
import Page.Releases.Form as ReleaseForm
import Ui


type alias Model =
    { id : Int
    , detail : Remote Detail
    , others : List Release
    , table : Table.State Int
    , modal : Modal.State
    , discard : Discard.State
    , form : Form.State ()

    -- Somebody else saved first; the fields both have changed.
    , behind : Maybe (List String)
    , draft : Draft
    , mark : Modal.State
    , moveTo : Select.State Int
    , moveProblem : Bool
    , marking : Bool
    , markFailure : Maybe Remote.Problem
    , keys : KlarApi.Keys
    , forms : KlarApi.Keys
    }


type Draft
    = NoDraft
    | Drafting
    | DraftEmpty
    | DraftFailed Remote.Problem


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | GotOthers (Result Remote.Problem (List Release))
    | TableMsg Table.Msg
    | OpenForm
    | ModalMsg Modal.Msg
    | CloseForm
    | DiscardMsg Discard.Msg
    | DropForm
    | FormMsg Form.Msg
    | AskDraft
    | GotDraft (Result Remote.Problem String)
    | Save
    | Replied Submission.Ticket (KlarApi.Reply Detail)
    | OpenMark
    | MarkMsg Modal.Msg
    | MoveToMsg (Select.Msg Int)
    | Mark
    | Marked (KlarApi.Reply Detail)
    | Reload
    | PrintNow
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    load
        { id = id
        , detail = Remote.NotAsked
        , others = []
        , table = Table.init "release-issues"
        , modal = Modal.init "release-form-modal"
        , discard = Discard.init "release-form-modal"
        , form = Form.init ReleaseForm.form
        , behind = Nothing
        , draft = NoDraft
        , mark = Modal.init "release-mark-modal"
        , moveTo = Select.init "release-move-to"
        , moveProblem = False
        , marking = False
        , markFailure = Nothing
        , keys = KlarApi.keys (ctx.keySeed ++ "release")
        , forms = KlarApi.keys (ctx.keySeed ++ "release-form")
        }


path : Model -> String
path model =
    "releases/" ++ String.fromInt model.id


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail }, Api.get (path model) Api.detailDecoder GotDetail )


expired : Result Remote.Problem a -> Maybe Event
expired result =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        GotDetail result ->
            ( case ( model.behind, Remote.toMaybe model.detail, result ) of
                ( Just _, Just before, Ok now ) ->
                    { model
                        | detail = Remote.settle model.detail result
                        , form = ReleaseForm.rebase before.release now.release model.form
                        , behind = Just (ReleaseForm.clashes l before.release now.release model.form)
                    }

                _ ->
                    { model | detail = Remote.settle model.detail result }
            , case result of
                Ok d ->
                    if Api.planned d.release then
                        Api.get ("releases?project=" ++ d.release.projectKey) Api.listDecoder GotOthers

                    else
                        Cmd.none

                Err _ ->
                    Cmd.none
            , expired result
            )

        GotOthers result ->
            ( { model | others = Result.withDefault model.others result }, Cmd.none, expired result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, Nothing )

        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        OpenForm ->
            case Remote.toMaybe model.detail of
                Just d ->
                    let
                        ( modal, cmd ) =
                            Modal.open "release-edit" model.modal
                    in
                    ( Api.newKeys { model | modal = modal, form = ReleaseForm.fill d.release, behind = Nothing, draft = NoDraft }, Cmd.map ModalMsg cmd, Nothing )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        CloseForm ->
            Discard.request messages (Form.isDirty model.form) model |> withoutEvent

        DiscardMsg inner ->
            Discard.update messages inner model |> withoutEvent

        DropForm ->
            Discard.drop messages model |> withoutEvent

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Form.update ReleaseForm.form inner model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, Nothing )

        AskDraft ->
            ( { model | draft = Drafting }, Api.get (path model ++ "/notes-draft") Api.draftDecoder GotDraft, Nothing )

        GotDraft (Ok "") ->
            ( { model | draft = DraftEmpty }, Cmd.none, Nothing )

        GotDraft (Ok text) ->
            ( { model
                | draft = NoDraft
                , form = Form.set ReleaseForm.fields.notes (joined (Form.get ReleaseForm.fields.notes model.form) text) model.form
              }
            , Cmd.none
            , Nothing
            )

        GotDraft (Err problem) ->
            ( { model | draft = DraftFailed problem }, Cmd.none, expired (Err problem) )

        Save ->
            let
                attempt =
                    Form.submit l ReleaseForm.form model.form
            in
            case ( attempt.request, Remote.toMaybe model.detail ) of
                ( Just request, Just d ) ->
                    let
                        body =
                            E.object (( "version", E.int d.release.version ) :: ReleaseForm.body request.values)

                        ( sent, write ) =
                            Api.write { method = "PUT", path = path model, body = Just body } Api.detailDecoder (Replied request.ticket) { model | form = attempt.state, behind = Nothing }
                    in
                    ( sent, Cmd.batch [ Cmd.map FormMsg attempt.cmd, write ], Nothing )

                _ ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Replied ticket reply ->
            let
                ( settled, result ) =
                    Api.settle reply model

                ( form, cmd ) =
                    Form.finish ticket (Result.map (always (Copy.saved l)) result |> Result.mapError KlarApi.submissionError) ReleaseForm.form settled.form

                next =
                    { settled | form = form }
            in
            case result of
                Ok d ->
                    let
                        ( modal, close ) =
                            Modal.close model.modal
                    in
                    ( { next | detail = Remote.Loaded d, modal = modal }
                    , Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map ModalMsg close ]
                    , Just (Event.Told (T.saved l))
                    )

                Err problem ->
                    if Remote.kind problem == Remote.conflict then
                        -- Someone saved first: the page shows their version under the open form.
                        let
                            ( loaded, reload ) =
                                load
                                    { next
                                        | behind =
                                            if KlarApi.code problem == "conflict" then
                                                Just []

                                            else
                                                Nothing
                                    }
                        in
                        ( loaded
                        , Cmd.batch
                            [ Cmd.map FormMsg cmd
                            , reload
                            , if loaded.behind == Nothing then
                                Cmd.none

                              else
                                Klar.focus "release-behind" NoOp
                            ]
                        , Nothing
                        )

                    else
                        ( next, Cmd.map FormMsg cmd, expired result )

        OpenMark ->
            let
                ( mark, cmd ) =
                    Modal.open "release-mark" model.mark
            in
            ( Api.newKeys { model | mark = mark, moveTo = Select.init "release-move-to", moveProblem = False, markFailure = Nothing, marking = False }, Cmd.map MarkMsg cmd, Nothing )

        MarkMsg inner ->
            let
                ( mark, cmd ) =
                    Modal.update inner model.mark
            in
            ( { model | mark = mark }, Cmd.map MarkMsg cmd, Nothing )

        MoveToMsg inner ->
            let
                ( moveTo, cmd ) =
                    Select.update inner model.moveTo
            in
            ( { model | moveTo = moveTo, moveProblem = model.moveProblem && Select.value moveTo == Nothing }, Cmd.map MoveToMsg cmd, Nothing )

        Mark ->
            case Remote.toMaybe model.detail of
                Just d ->
                    if openCount d.release > 0 && Select.value model.moveTo == Nothing then
                        ( { model | moveProblem = True }, Klar.focus "release-move-to" NoOp, Nothing )

                    else
                        let
                            body =
                                E.object
                                    [ ( "version", E.int d.release.version )
                                    , ( "moveOpenTo", Select.value model.moveTo |> Maybe.map E.int |> Maybe.withDefault E.null )
                                    ]
                        in
                        { model | marking = True, markFailure = Nothing }
                            |> Api.write { method = "POST", path = path model ++ "/release", body = Just body } Api.detailDecoder Marked
                            |> (\( sent, cmd ) -> ( sent, cmd, Nothing ))

                Nothing ->
                    ( model, Cmd.none, Nothing )

        Marked reply ->
            case Api.settle reply model of
                ( settled, Ok d ) ->
                    let
                        ( mark, cmd ) =
                            Modal.close settled.mark
                    in
                    ( { settled | detail = Remote.Loaded d, mark = mark, marking = False }
                    , Cmd.map MarkMsg cmd
                    , Just (Event.Told (T.released l d.release.name))
                    )

                ( settled, Err problem ) ->
                    let
                        ( loaded, reload ) =
                            -- A 409 means that the release or its issues moved on: count again.
                            if Remote.kind problem == Remote.conflict then
                                load settled

                            else
                                ( settled, Cmd.none )
                    in
                    ( { loaded | marking = False, markFailure = Just problem }, reload, expired (Err problem) )

        NoOp ->
            ( model, Cmd.none, Nothing )

        PrintNow ->
            -- Main prints: the port is its own.
            ( model, Cmd.none, Nothing )


joined : String -> String -> String
joined notes draft =
    if String.trim notes == "" then
        draft

    else
        String.trimRight notes ++ "\n\n" ++ draft


openCount : Release -> Int
openCount r =
    r.issueCount - r.doneCount


{-| `release.manage` in the projects the person leads; an admin everywhere. Nothing in an archived project changes.
-}
manages : Context -> Release -> Bool
manages ctx r =
    not r.archived && ctx.can "release.manage" && (ctx.can "project.create" || List.member r.projectId ctx.leadOf)


withoutEvent : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Event )
withoutEvent ( model, cmd ) =
    ( model, cmd, Nothing )


messages : Discard.Messages Msg
messages =
    { toModal = ModalMsg, toDiscard = DiscardMsg }



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        (header ctx (Remote.toMaybe model.detail |> Maybe.map .release)
            :: RemoteView.view [ RemoteView.id "release", RemoteView.onRetry Reload, RemoteView.settings settings ] model.detail (content ctx model)
        )


{-| The heading stands while the release loads or fails.
-}
header : Context -> Maybe Release -> Html Msg
header ctx found =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    case found of
        Nothing ->
            PageHeader.view [ PageHeader.title (T.release l) ]

        Just r ->
            PageHeader.view
                [ PageHeader.title r.name
                , PageHeader.backLink { href = "/projects/" ++ r.projectKey ++ "/releases", label = T.releases l ++ " " ++ r.projectKey }
                , PageHeader.badges
                    [ Badge.status
                        (if Api.planned r then
                            Theme.Info

                         else
                            Theme.Success
                        )
                        (T.state l r.state)
                    ]
                , PageHeader.subtitle
                    (case r.releasedAt of
                        Just at ->
                            T.releasedOn l ++ " " ++ Format.dateLong l (Settings.toDate settings at)

                        Nothing ->
                            T.targetDate l ++ ": " ++ dateText l r.targetDate
                    )
                , PageHeader.actions
                    (Button.view [ Button.id "release-print", Button.href (Link.internal ("/print/release/" ++ String.fromInt r.id)), Button.settings settings ] (T.print l)
                        :: (if manages ctx r && Api.planned r then
                                [ Button.view [ Button.id "release-edit", Button.onClick OpenForm, Button.settings settings ] (T.editRelease l)
                                , Button.view [ Button.id "release-mark", Button.primary, Button.onClick OpenMark, Button.settings settings ] (T.markReleased l)
                                ]

                            else
                                []
                           )
                    )
                ]


dateText : Locale -> String -> String
dateText l iso =
    Date.fromIso iso |> Maybe.map (Format.dateLong l) |> Maybe.withDefault "–"


content : Context -> Model -> Detail -> List (Html Msg)
content ctx model d =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        r =
            d.release
    in
    [ if Api.planned r then
        Html.text ""

      else
        Alert.view [ Alert.tone Theme.Info, Alert.id "release-out", Alert.settings settings ] (T.readOnly l)
    , Stat.row
        [ Stat.view [ Stat.id "release-open", Stat.label (T.openIssues l), Stat.int (openCount r), Stat.settings settings ]
        , Stat.view [ Stat.id "release-done", Stat.label (T.doneIssues l), Stat.int r.doneCount, Stat.settings settings ]
        , Stat.view [ Stat.id "release-points", Stat.label (T.points l), Stat.value (T.ofIssues l r.donePoints r.points), Stat.settings settings ]
        ]
    , Card.view [ Card.id "release-notes-card", Card.title (T.notes l) ] [ notesView settings r ]
    , Text.subheading (T.issues l)
    , if d.truncated then
        Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (T.truncated l)

      else
        Html.text ""
    , Table.view TableMsg
        [ Table.columns (columns l)
        , Table.remote (Remote.Loaded d.issues)
        , Table.rowId Ids.int .id
        , Table.rowLabel (\i -> i.key ++ " " ++ i.title)
        , Table.groupBy statusColumn
        , Table.groupOrder (positionIn d.issues)
        , Table.unpaged
        , Table.ariaLabel (T.issues l ++ " " ++ r.name)
        , Table.settings settings
        , Table.emptyState [ EmptyState.title (T.noIssues l), EmptyState.description (T.noIssuesHint l), EmptyState.settings settings ]
        ]
        model.table
    ]


notesView : Settings -> Release -> Html msg
notesView settings r =
    if String.trim r.notes == "" then
        Text.muted (T.noNotes (Settings.locale settings))

    else
        Markdown.view [ Markdown.headingOffset 2, Markdown.settings settings ] r.notes


statusColumn : Table.ColumnId
statusColumn =
    Table.columnId "status"


{-| The server sorts by the workflow's order; the first issue of a status says where its group stands.
-}
positionIn : List Issue -> Issue -> Int
positionIn issues issue =
    List.indexedMap Tuple.pair issues
        |> List.filter (\( _, i ) -> i.status == issue.status)
        |> List.head
        |> Maybe.map Tuple.first
        |> Maybe.withDefault 0


columns : Locale -> List (Table.Column Issue Msg)
columns l =
    [ Table.text statusColumn (Copy.status l) .statusName []
    , Table.link (Table.columnId "title") (T.issues l) { text = \i -> i.key ++ " · " ++ i.title, target = \i -> Link.internal ("/issues/" ++ i.key) } [ Table.minWidth 260, Table.wrap ]
    , Table.text (Table.columnId "type") "Type" (.issueType >> Copy.issueType l) [ Table.width 110 ]
    , Table.text (Table.columnId "assignee") (Copy.assignee l) (.assigneeName >> Ui.assigneeText l) [ Table.width 170 ]
    , Table.maybeInt (Table.columnId "estimate") (Copy.estimate l) Api.pointsOf [ Table.width 110, Table.alignRight, Table.footerSum ]
    ]


{-| The notes as a document: no shell, light mode, the finished issues under the notes.
-}
printView : Context -> Model -> Html Msg
printView ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    Html.main_ [ Attr.id "print-release", Attr.class "print-page" ]
        [ Layout.stack [ Layout.gap 4 ]
            (Html.div [ Attr.class "print-hide" ]
                [ Button.view [ Button.id "print-now", Button.primary, Button.onClick PrintNow, Button.settings settings ] (Report.printNow l) ]
                :: Html.h1 [] [ Html.text ((Remote.toMaybe model.detail |> Maybe.map (\d -> d.release.name ++ " - ") |> Maybe.withDefault "") ++ T.notes l) ]
                :: RemoteView.view [ RemoteView.id "release-print-remote", RemoteView.onRetry Reload, RemoteView.settings settings ]
                    model.detail
                    (\d ->
                        [ Text.text
                            (d.release.projectKey
                                ++ " · "
                                ++ T.state l d.release.state
                                ++ " · "
                                ++ dateText l d.release.targetDate
                            )
                        , notesView settings d.release
                        , Text.subheading (T.doneList l)
                        , Markdown.view [ Markdown.settings settings ]
                            (List.filter (\i -> i.statusCategory == "done") d.issues
                                |> List.map (\i -> "- " ++ i.key ++ " " ++ escaped i.title)
                                |> String.join "\n"
                            )
                        ]
                    )
            )
        ]


{-| A title is text, not Markdown.
-}
escaped : String -> String
escaped =
    String.toList
        >> List.concatMap
            (\c ->
                if List.member c [ '\\', '*', '_', '`', '[', ']', '<', '#' ] then
                    [ '\\', c ]

                else
                    [ c ]
            )
        >> String.fromList


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    [ Modal.view ModalMsg
        [ Modal.settings settings, Modal.onRequestClose CloseForm ]
        model.modal
        (T.editRelease l)
        [ Layout.stack [ Layout.gap 4 ]
            [ case model.behind of
                Just both ->
                    Alert.view [ Alert.tone Theme.Warning, Alert.id "release-behind", Alert.title (T.behindTitle l), Alert.settings settings ] (T.behind l both)

                Nothing ->
                    Html.text ""
            , ReleaseForm.view settings { toMsg = FormMsg, save = Save } [ draftView settings l model.draft ] model.form
            ]
        ]
    , Discard.view settings { toDiscard = DiscardMsg, onDiscard = DropForm } model.discard
    , Modal.view MarkMsg
        [ Modal.settings settings
        , Modal.footer
            [ Button.view [ Button.id "release-mark-confirm", Button.primary, Button.loading model.marking, Button.onClick Mark, Button.settings settings ] (T.markReleased l) ]
        ]
        model.mark
        (T.markTitle l (Remote.toMaybe model.detail |> Maybe.map (.release >> .name) |> Maybe.withDefault ""))
        [ Layout.stack [ Layout.gap 4 ]
            (Text.paragraph (T.markMessage l)
                :: (case Remote.toMaybe model.detail of
                        Just d ->
                            if openCount d.release > 0 then
                                [ Alert.view [ Alert.tone Theme.Warning, Alert.id "release-open-left", Alert.settings settings ] (T.openLeft l (openCount d.release))
                                , Select.view MoveToMsg
                                    [ Select.label (T.moveTo l)
                                    , Select.options
                                        (List.map (\o -> Select.option o.id o.name) (List.filter (\o -> Api.planned o && o.id /= model.id) model.others)
                                            ++ [ Select.option 0 (T.noRelease l) ]
                                        )
                                    , Select.errorMaybe
                                        (if model.moveProblem then
                                            Just (T.moveToRequired l)

                                         else
                                            Nothing
                                        )
                                    , Select.settings settings
                                    ]
                                    model.moveTo
                                ]

                            else
                                []

                        Nothing ->
                            []
                   )
                ++ (case model.markFailure of
                        Just problem ->
                            [ Alert.view [ Alert.tone Theme.Danger, Alert.id "release-mark-failed", Alert.settings settings ] (Copy.Failure.message l problem) ]

                        Nothing ->
                            []
                   )
            )
        ]
    ]


draftView : Settings -> Locale -> Draft -> Html Msg
draftView settings l draft =
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
            [ Button.view [ Button.id "release-draft", Button.onClick AskDraft, Button.loading (draft == Drafting), Button.settings settings ] (T.draft l)
            , Text.caption (T.draftHint l)
            ]
        , case draft of
            DraftEmpty ->
                Alert.view [ Alert.tone Theme.Info, Alert.id "release-draft-empty", Alert.settings settings ] (T.draftEmpty l)

            DraftFailed problem ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "release-draft-failed", Alert.settings settings ] (Copy.Failure.message l problem)

            _ ->
                Html.text ""
        ]
