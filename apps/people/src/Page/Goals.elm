module Page.Goals exposing (Model, Msg, init, load, overlays, statusLabel, statusTone, summary, titleProblem, update, view)

{-| The goals of one person: a table whose title is edited in place, a drawer that updates
the progress with a note and shows the history, and "New goal". The Reviews page shows the
viewer's own, the Reviews tab of a record those of the person; the review form lists them
(`summary`). The person, the managers above and `reviews.manage` see them; the server gives
anyone else 404.
-}

import Api
import Api.Goal as Goal exposing (Goal)
import Context exposing (Context)
import Copy.Leave as L
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Slider as Slider
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ui
import Ui.Discard as Discard


{-| `newKeys` are the keys of the dialog for a new goal, anew at each opening; `keys` the ones of all
other writes.
-}
type alias Model =
    { employee : Int
    , goals : Remote (List Goal)
    , table : Table.State Int
    , titles : Dict Int InlineEdit.State
    , drawer : Drawer.State
    , drawerDiscard : Discard.State
    , open : Maybe Int
    , progress : Int
    , status : String
    , note : String
    , modal : Modal.State
    , discard : Discard.State
    , title : String
    , description : String
    , due : DatePicker.State
    , sending : Bool
    , errors : Dict String String
    , keys : KlarApi.Keys
    , newKeys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem (List Goal))
    | Retry
    | TableMsg Table.Msg
    | TitleMsg Goal InlineEdit.Msg
    | TitleSaved Int (KlarApi.Reply Goal)
    | OpenGoal Goal
    | DrawerMsg Drawer.Msg
    | DrawerDiscardMsg Discard.Msg
    | ProgressChanged Float
    | StatusChosen String
    | NoteChanged String
    | SaveUpdate Goal
    | UpdateSaved (KlarApi.Reply Goal)
    | OpenNew
    | ModalMsg Modal.Msg
    | DiscardMsg Discard.Msg
    | NewTitle String
    | NewDescription String
    | DueMsg DatePicker.Msg
    | Create
    | Created (KlarApi.Reply Goal)
    | NoOp


init : Context -> Int -> Model
init ctx employee =
    { employee = employee
    , goals = Remote.NotAsked
    , table = Table.init "goals" |> Table.setPageSize 10
    , titles = Dict.empty
    , drawer = Drawer.init "goal-drawer"
    , drawerDiscard = Discard.init "goal-drawer-discard"
    , open = Nothing
    , progress = 0
    , status = "open"
    , note = ""
    , modal = Modal.init "goal-dialog"
    , discard = Discard.init "goal-discard"
    , title = ""
    , description = ""
    , due = DatePicker.init "goal-due"
    , sending = False
    , errors = Dict.empty
    , keys = Context.keys ctx "goals"
    , newKeys = Context.keys ctx "goals"
    }


load : Context -> Model -> ( Model, Cmd Msg )
load ctx model =
    if model.goals == Remote.NotAsked then
        ( { model | goals = Remote.Loading }, fetch ctx model )

    else
        ( model, Cmd.none )


fetch : Context -> Model -> Cmd Msg
fetch ctx model =
    Api.get (Ui.lang ctx) (Goal.path model.employee) Goal.listDecoder Got


{-| The `Bool` says the session has ended.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Got result ->
            ( { model | goals = Remote.settle model.goals result } |> withTitles, Cmd.none, Ui.expired result )

        Retry ->
            ( { model | goals = Remote.refresh model.goals }, fetch ctx model, False )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, False ))

        TitleMsg goal inner ->
            let
                before =
                    titleOf model goal

                ( after, cmd ) =
                    InlineEdit.update inner before

                next =
                    { model | titles = Dict.insert goal.id after model.titles }

                text =
                    InlineEdit.pending after |> Maybe.withDefault goal.title
            in
            if InlineEdit.isSaving after && not (InlineEdit.isSaving before) then
                send ctx
                    "PUT"
                    ("/api/goals/" ++ String.fromInt goal.id)
                    (E.object [ ( "title", E.string text ), ( "description", E.string goal.description ), ( "dueDate", E.string goal.dueDate ), ( "version", E.int goal.version ) ])
                    (TitleSaved goal.id)
                    next
                    |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map (TitleMsg goal) cmd, c ], False ))

            else
                ( next, Cmd.map (TitleMsg goal) cmd, False )

        TitleSaved id reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys }
            in
            case result of
                Ok goal ->
                    ( { settled | titles = Dict.update id (Maybe.map InlineEdit.saved) settled.titles } |> put goal, Cmd.none, False )

                Err failure ->
                    let
                        -- a newer version answers the next save of the title
                        fresh =
                            currentOf failure |> Maybe.map (\goal -> put goal settled) |> Maybe.withDefault settled
                    in
                    ( { fresh | titles = Dict.update id (Maybe.map (InlineEdit.failed (titleProblem (Ui.lang ctx) failure))) fresh.titles }
                    , Cmd.none
                    , Ui.expired result
                    )

        OpenGoal goal ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("goal-update-" ++ String.fromInt goal.id) model.drawer
            in
            ( { model | drawer = drawer, open = Just goal.id, progress = goal.progress, status = goal.status, note = "", errors = Dict.empty }, Cmd.map DrawerMsg cmd, False )

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, False ))

        DrawerDiscardMsg inner ->
            let
                changed =
                    opened model |> Maybe.map (\g -> model.note /= "" || model.progress /= g.progress || model.status /= g.status) |> Maybe.withDefault False

                next =
                    Discard.update { toModal = DrawerMsg, toDiscard = DrawerDiscardMsg } { dirty = changed, saving = model.sending } inner model.drawer model.drawerDiscard
            in
            ( { model | drawer = next.modal, drawerDiscard = next.discard }, next.cmd, False )

        ProgressChanged value ->
            ( { model | progress = round value }, Cmd.none, False )

        StatusChosen status ->
            ( { model
                | status = status
                , progress =
                    if status == "achieved" then
                        100

                    else
                        model.progress
              }
            , Cmd.none
            , False
            )

        NoteChanged text ->
            ( { model | note = text, errors = Dict.remove "note" model.errors }, Cmd.none, False )

        SaveUpdate goal ->
            send ctx
                "POST"
                ("/api/goals/" ++ String.fromInt goal.id ++ "/updates")
                (E.object [ ( "progress", E.int model.progress ), ( "status", E.string model.status ), ( "note", E.string model.note ), ( "version", E.int goal.version ) ])
                UpdateSaved
                { model | sending = True, errors = Dict.empty }
                |> (\( m, c ) -> ( m, c, False ))

        UpdateSaved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok goal ) ->
                    ( { model | sending = False, note = "", progress = goal.progress, keys = keys } |> put goal, Cmd.none, False )

                ( keys, Err failure ) ->
                    failed (refusal ctx failure) failure (newer failure { model | keys = keys })

        OpenNew ->
            let
                ( modal, cmd ) =
                    Modal.open "new-goal" model.modal

                ( keys, newKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | modal = modal, keys = keys, newKeys = newKeys, title = "", description = "", due = DatePicker.init "goal-due", errors = Dict.empty }, Cmd.map ModalMsg cmd, False )

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, False ))

        DiscardMsg inner ->
            let
                typed =
                    model.title /= "" || model.description /= "" || DatePicker.value model.due /= Nothing

                next =
                    Discard.update { toModal = ModalMsg, toDiscard = DiscardMsg } { dirty = typed, saving = model.sending } inner model.modal model.discard
            in
            ( { model | modal = next.modal, discard = next.discard }, next.cmd, False )

        NewTitle text ->
            ( { model | title = text, errors = Dict.remove "title" model.errors }, Cmd.none, False )

        NewDescription text ->
            ( { model | description = text, errors = Dict.remove "description" model.errors }, Cmd.none, False )

        DueMsg inner ->
            DatePicker.update inner model.due |> (\( due, cmd ) -> ( { model | due = due, errors = Dict.remove "dueDate" model.errors }, Cmd.map DueMsg cmd, False ))

        Create ->
            let
                body =
                    E.object
                        [ ( "employeeId", E.int model.employee )
                        , ( "title", E.string model.title )
                        , ( "description", E.string model.description )
                        , ( "dueDate", E.string (DatePicker.value model.due |> Maybe.map Date.toIso |> Maybe.withDefault "") )
                        ]

                ( newKeys, cmd ) =
                    Api.write (Ui.lang ctx) { method = "POST", url = "/api/goals", body = Just body } Goal.decoder Created model.newKeys
            in
            ( { model | sending = True, errors = Dict.empty, newKeys = newKeys }, cmd, False )

        Created reply ->
            case KlarApi.settle reply model.newKeys of
                ( newKeys, Ok _ ) ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | modal = modal, sending = False, newKeys = newKeys, goals = Remote.refresh model.goals }
                    , Cmd.batch [ Cmd.map ModalMsg cmd, fetch ctx model ]
                    , False
                    )

                ( newKeys, Err failure ) ->
                    failed (Ui.explain (Ui.lang ctx) failure) failure { model | newKeys = newKeys }

        NoOp ->
            ( model, Cmd.none, False )


{-| The drawer after somebody else changed the goal: the goal as it is now, with the progress and
the status that were chosen here on top, so the next save goes through.
-}
newer : Remote.Problem -> Model -> Model
newer failure model =
    case ( opened model, currentOf failure ) of
        ( Just old, Just goal ) ->
            put goal
                { model
                    | progress =
                        if model.progress == old.progress then
                            goal.progress

                        else
                            model.progress
                    , status =
                        if model.status == old.status then
                            goal.status

                        else
                            model.status
                }

        _ ->
            model


{-| The goal as the server has it now, which a conflict brings.
-}
currentOf : Remote.Problem -> Maybe Goal
currentOf =
    Remote.extension "current" Goal.decoder


{-| What a refused title says in the table. A conflict that brought the goal as it is now can be
sent again, with the new version. `InlineEdit` offers "Try again" and sends the same text on Enter
only for a problem that can go away, which a `Remote.conflict` never is; `unknown` is.
-}
titleProblem : Locale -> Remote.Problem -> Remote.Problem
titleProblem locale failure =
    case currentOf failure of
        Just goal ->
            Remote.problem Remote.unknown
                |> Remote.withTitle (changedFirst locale goal ++ Locale.pick locale { nb = " Prøv igjen for å lagre tittelen din.", en = " Try again to save your title." })
                |> Remote.withDetail ""

        Nothing ->
            case Dict.get "title" (KlarApi.fields failure) of
                Just text ->
                    Remote.withDetail text failure

                Nothing ->
                    failure


refusal : Context -> Remote.Problem -> String
refusal ctx failure =
    case currentOf failure of
        Just goal ->
            changedFirst (Ui.lang ctx) goal ++ Ui.pick ctx " Det du har skrevet, er beholdt. Lagre på nytt for å lagre det." " What you wrote is kept. Save again to store it."

        Nothing ->
            Ui.explain (Ui.lang ctx) failure


changedFirst : Locale -> Goal -> String
changedFirst locale goal =
    let
        now =
            String.fromInt goal.progress ++ " %, " ++ statusText locale goal.status ++ "."
    in
    Locale.pick locale
        { nb = "Noen andre endret målet først: «" ++ goal.title ++ "», " ++ now
        , en = "Someone else changed this goal first: “" ++ goal.title ++ "”, " ++ now
        }


failed : String -> Remote.Problem -> Model -> ( Model, Cmd Msg, Bool )
failed text failure model =
    let
        named =
            KlarApi.fields failure

        errors =
            if Dict.isEmpty named then
                Dict.singleton "" text

            else
                named
    in
    ( { model | sending = False, errors = errors }
    , Ui.focusFirst NoOp
        [ ( "", "goal-said" ), ( "title", "goal-new-title" ), ( "description", "goal-new-description" ), ( "dueDate", "goal-due" ), ( "note", "goal-note" ) ]
        errors
    , KlarApi.sessionEnded failure
    )


{-| A change of a goal, with the version it is made from.
-}
send : Context -> String -> String -> E.Value -> (KlarApi.Reply Goal -> Msg) -> Model -> ( Model, Cmd Msg )
send ctx method path body toMsg model =
    let
        ( keys, cmd ) =
            Api.write (Ui.lang ctx) { method = method, url = path, body = Just body } Goal.decoder toMsg model.keys
    in
    ( { model | keys = keys }, cmd )


{-| The goal in the drawer.
-}
opened : Model -> Maybe Goal
opened model =
    Remote.toMaybe model.goals |> Maybe.withDefault [] |> List.filter (\g -> Just g.id == model.open) |> List.head


{-| The goal as the server has it now, in the table and in its title editor.
-}
put : Goal -> Model -> Model
put goal model =
    { model
        | titles = Dict.update goal.id (Maybe.map (withTitle goal)) model.titles
        , goals =
            Remote.map
                (List.map
                    (\g ->
                        if g.id == goal.id then
                            goal

                        else
                            g
                    )
                )
                model.goals
    }


{-| An open editor is left alone: `setValue` would replace a refused text that was opened again
and not yet changed.
-}
withTitle : Goal -> InlineEdit.State -> InlineEdit.State
withTitle goal state =
    if InlineEdit.isEditing state then
        state

    else
        InlineEdit.setValue goal.title state


{-| A title editor for each goal; one that is being edited keeps its text.
-}
withTitles : Model -> Model
withTitles model =
    let
        editor goal =
            titleOf model goal |> withTitle goal
    in
    { model | titles = Remote.toMaybe model.goals |> Maybe.withDefault [] |> List.map (\g -> ( g.id, editor g )) |> Dict.fromList }


titleOf : Model -> Goal -> InlineEdit.State
titleOf model goal =
    Dict.get goal.id model.titles |> Maybe.withDefault (InlineEdit.init ("goal-title-" ++ String.fromInt goal.id) goal.title)



-- View


statusLabel : Context -> String -> String
statusLabel ctx =
    statusText (Ui.lang ctx)


statusText : Locale -> String -> String
statusText locale status =
    case status of
        "achieved" ->
            Locale.pick locale { nb = "Nådd", en = "Achieved" }

        "missed" ->
            Locale.pick locale { nb = "Ikke nådd", en = "Missed" }

        "dropped" ->
            Locale.pick locale { nb = "Droppet", en = "Dropped" }

        _ ->
            Locale.pick locale { nb = "Pågår", en = "In progress" }


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "achieved" ->
            Theme.Success

        "missed" ->
            Theme.Danger

        "dropped" ->
            Theme.Neutral

        _ ->
            Theme.Info


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [] [ Button.view [ Button.primary, Button.id "new-goal", Button.icon Icon.plus, Button.onClick OpenNew, Button.settings ctx.settings ] (t "Nytt mål" "New goal") ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .title
            , Table.remote model.goals
            , Table.onRetry Retry
            , Table.columns
                [ Table.text (Table.columnId "title")
                    (t "Mål" "Goal")
                    .title
                    [ Table.minWidth 260
                    , Table.wrap
                    , Table.cell
                        (\g ->
                            InlineEdit.view (TitleMsg g)
                                [ InlineEdit.ariaLabel (t "Tittel på målet" "Goal title"), InlineEdit.required, InlineEdit.maxLength 120, InlineEdit.settings ctx.settings ]
                                (titleOf model g)
                        )
                    ]
                , Table.progress (Table.columnId "progress") (t "Fremdrift" "Progress") (.progress >> toFloat) [ Table.width 170 ]
                , Table.status (Table.columnId "status") (t "Status" "Status") (\g -> ( statusTone g.status, statusLabel ctx g.status )) [ Table.width 140 ]
                , Table.text (Table.columnId "due") (t "Frist" "Due") (.dueDate >> L.date (Ui.lang ctx)) [ Table.sortText .dueDate, Table.width 130 ]
                , Table.custom (Table.columnId "update")
                    ""
                    (\g -> Button.view [ Button.secondary, Button.small, Button.id ("goal-update-" ++ String.fromInt g.id), Button.onClick (OpenGoal g), Button.ariaLabel (t "Oppdater " "Update " ++ g.title), Button.settings ctx.settings ] (t "Oppdater" "Update"))
                    [ Table.width 120 ]
                ]
            , Table.pageSizes [ 10, 25 ]
            , Table.ariaLabel (t "Mål" "Goals")
            , Table.emptyState [ EmptyState.title (t "Ingen mål ennå" "No goals yet"), EmptyState.description (t "Legg til det første målet, og oppdater fremdriften etter hvert." "Add the first goal and update its progress as you go.") ]
            , Table.settings ctx.settings
            ]
            model.table
        ]


{-| The goals beside a review form: read only, each with its status and progress.
-}
summary : Context -> Remote (List Goal) -> Html msg
summary ctx goals =
    let
        t =
            Ui.pick ctx
    in
    case goals of
        Remote.Loaded list ->
            Card.view [ Card.title (t "Mål" "Goals"), Card.id "review-goals" ]
                [ if List.isEmpty list then
                    Text.muted (t "Ingen mål er registrert." "No goals are registered.")

                  else
                    ListItem.list [ ListItem.ariaLabel (t "Mål" "Goals"), ListItem.undivided ]
                        (List.map
                            (\g ->
                                ListItem.view
                                    [ ListItem.secondary (String.fromInt g.progress ++ " % · " ++ t "frist " "due " ++ L.date (Ui.lang ctx) g.dueDate)
                                    , ListItem.trailing [ Badge.status (statusTone g.status) (statusLabel ctx g.status) ]
                                    ]
                                    g.title
                            )
                            list
                        )
                ]

        _ ->
            Html.text ""


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        t =
            Ui.pick ctx

        shown =
            opened model

        general =
            case Dict.get "" model.errors of
                Just text ->
                    [ Ui.landing "goal-said" [ Alert.view [ Alert.tone Theme.Danger, Alert.id "goal-problem", Alert.settings ctx.settings ] text ] ]

                Nothing ->
                    []
    in
    [ Drawer.view DrawerMsg
        [ Drawer.medium, Drawer.onRequestClose (DrawerDiscardMsg Discard.request), Drawer.settings ctx.settings ]
        model.drawer
        (shown |> Maybe.map .title |> Maybe.withDefault (t "Mål" "Goal"))
        (shown |> Maybe.map (\g -> [ Layout.stack [ Layout.gap 5 ] (general ++ drawerBody ctx model g) ]) |> Maybe.withDefault [])
    , Discard.view ctx DrawerDiscardMsg model.drawerDiscard
    , Modal.view ModalMsg
        [ Modal.medium
        , Modal.onRequestClose (DiscardMsg Discard.request)
        , Modal.settings ctx.settings
        , Modal.footer
            [ Button.view [ Button.secondary, Button.id "goal-new-cancel", Button.onClick (DiscardMsg Discard.request), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.id "goal-new-save", Button.loading model.sending, Button.onClick Create, Button.settings ctx.settings ] (t "Legg til målet" "Add the goal")
            ]
        ]
        model.modal
        (t "Nytt mål" "New goal")
        [ Layout.stack [ Layout.gap 4 ]
            (general
                ++ [ TextInput.view
                        [ TextInput.label (t "Mål" "Goal")
                        , TextInput.id "goal-new-title"
                        , TextInput.required
                        , TextInput.value model.title
                        , TextInput.onInput NewTitle
                        , TextInput.maxLength 120
                        , TextInput.errorMaybe (Dict.get "title" model.errors)
                        , TextInput.settings ctx.settings
                        ]
                   , TextArea.view
                        [ TextArea.label (t "Hvordan måles det?" "How is it measured?")
                        , TextArea.id "goal-new-description"
                        , TextArea.value model.description
                        , TextArea.onInput NewDescription
                        , TextArea.rows 3
                        , TextArea.maxLength 1000
                        , TextArea.errorMaybe (Dict.get "description" model.errors)
                        , TextArea.settings ctx.settings
                        ]
                   , DatePicker.view DueMsg
                        [ DatePicker.label (t "Frist" "Due"), DatePicker.required, DatePicker.errorMaybe (Dict.get "dueDate" model.errors), DatePicker.settings ctx.settings ]
                        model.due
                   ]
            )
        ]
    , Discard.view ctx DiscardMsg model.discard
    ]


drawerBody : Context -> Model -> Goal -> List (Html Msg)
drawerBody ctx model goal =
    let
        t =
            Ui.pick ctx
    in
    [ if goal.description == "" then
        Html.text ""

      else
        Text.paragraph goal.description
    , Slider.view
        [ Slider.label (t "Fremdrift" "Progress")
        , Slider.id "goal-progress"
        , Slider.min 0
        , Slider.max 100
        , Slider.step 5
        , Slider.unit "%"
        , Slider.value (toFloat model.progress)
        , Slider.onInput ProgressChanged
        , Slider.disabled (model.status == "achieved")
        , Slider.settings ctx.settings
        ]
    , SegmentedControl.view
        [ SegmentedControl.label (t "Status" "Status")
        , SegmentedControl.id "goal-status"
        , SegmentedControl.options (List.map (\s -> SegmentedControl.option s (statusLabel ctx s)) Goal.statuses)
        , SegmentedControl.selected model.status
        , SegmentedControl.onChange StatusChosen
        , SegmentedControl.settings ctx.settings
        ]
    , TextArea.view
        [ TextArea.label (t "Notat" "Note")
        , TextArea.id "goal-note"
        , TextArea.value model.note
        , TextArea.onInput NoteChanged
        , TextArea.rows 3
        , TextArea.maxLength 500
        , TextArea.errorMaybe (Dict.get "note" model.errors)
        , TextArea.settings ctx.settings
        ]
    , Layout.row [] [ Button.view [ Button.primary, Button.id "goal-save", Button.loading model.sending, Button.onClick (SaveUpdate goal), Button.settings ctx.settings ] (t "Lagre oppdateringen" "Save the update") ]
    , Text.heading (t "Historikk" "History")
    , if List.isEmpty goal.updates then
        Text.muted (t "Ingen oppdateringer ennå." "No updates yet.")

      else
        Timeline.view [ Timeline.id "goal-history", Timeline.ariaLabel (t "Historikk" "History"), Timeline.settings ctx.settings ]
            (List.map
                (\u ->
                    Timeline.event (String.fromInt u.id) u.at (String.fromInt u.progress ++ " %, " ++ statusLabel ctx u.status)
                        |> Timeline.withAuthor u.by
                        |> Timeline.withTone (statusTone u.status)
                        |> (if u.note == "" then
                                identity

                            else
                                Timeline.withDescription u.note
                           )
                )
                goal.updates
            )
    ]
