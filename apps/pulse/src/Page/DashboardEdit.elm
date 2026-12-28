module Page.DashboardEdit exposing (Model, Msg, init, isDirty, shortcuts, subscriptions, update, view)

{-| Screen 27, `/dashboards/:id/edit`: title, description and the panels in their order, each with its width. Every
change is a step that can be undone; Save sends the whole dashboard with the version it was loaded at and goes back to
it. Under the list the dashboard is drawn as it will be.
-}

import Api
import Api.Dashboards as Dashboards exposing (Dashboard, Panel)
import Context exposing (Context, Out(..))
import Copy.Dashboards as Copy
import Explore
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Form.Layout as FormLayout
import Klar.History as History exposing (History)
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Sortable as Sortable
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Dashboard.Board as Board
import Route
import Teams
import Ui


type alias Draft =
    { title : String, description : String, panels : List Panel }


type Burst
    = Title
    | Description
    | PanelTitle Int


type alias Model =
    { id : Int
    , dashboard : Remote Dashboard
    , version : Int
    , history : History Burst Draft
    , order : Sortable.State Int
    , board : Board.Model
    , confirm : ConfirmDialog.State
    , saving : Bool
    , problem : Maybe String
    , theirs : Maybe Dashboard
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Dashboard)
    | Reload
    | TitleTyped String
    | DescriptionTyped String
    | PanelTyped Int String
    | SetSpan Int Int
    | Remove Int
    | OrderMsg Sortable.Msg
    | BoardMsg Board.Msg
    | Undo
    | Redo
    | Save
    | Saved (KlarApi.Reply Dashboard)
    | UseTheirs
    | KeepMine
    | AskDelete
    | ConfirmMsg ConfirmDialog.Msg
    | DeleteConfirmed
    | Deleted (KlarApi.Reply ())
    | Focused


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    ( { id = id
      , dashboard = Remote.Loading
      , version = 0
      , history = History.init { title = "", description = "", panels = [] }
      , order = Sortable.init "panel-order"
      , board = Board.init (Route.href (Route.DashboardEdit id)) ""
      , confirm = ConfirmDialog.init "dashboard-delete"
      , saving = False
      , problem = Nothing
      , theirs = Nothing
      , keys = KlarApi.keys ctx.keySeed
      }
    , Dashboards.get (Settings.locale ctx.settings) id Got
    , []
    )


isDirty : Model -> Bool
isDirty model =
    not (History.isAtSavedPoint model.history)


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map BoardMsg (Board.subscriptions model.board)


shortcuts : Context -> (Msg -> msg) -> Model -> List (Shortcut.Shortcut msg)
shortcuts ctx wrap _ =
    History.shortcuts [ History.settings ctx.settings ] { onUndo = wrap Undo, onRedo = wrap Redo }


load : Context -> Dashboard -> Model -> ( Model, Cmd Msg, List Out )
load ctx dashboard model =
    { model
        | dashboard = Remote.Loaded dashboard
        , version = dashboard.version
        , history = History.reset { title = dashboard.row.title, description = dashboard.row.description, panels = dashboard.panels } model.history
        , problem = Nothing
        , theirs = Nothing
    }
        |> preview ctx


{-| The preview draws the draft; a panel it already has keeps its answer.
-}
preview : Context -> Model -> ( Model, Cmd Msg, List Out )
preview ctx model =
    Board.setPanels ctx (History.present model.history).panels model.board
        |> (\( board, cmd ) -> ( { model | board = board }, Cmd.map BoardMsg cmd, [] ))


record : Context -> List (History.Option Burst) -> (Draft -> Draft) -> Model -> ( Model, Cmd Msg, List Out )
record ctx options change model =
    { model | history = History.record options (change (History.present model.history)) model.history, problem = Nothing } |> preview ctx


changePanel : Int -> (Panel -> Panel) -> Draft -> Draft
changePanel id change draft =
    { draft
        | panels =
            List.map
                (\p ->
                    if p.id == id then
                        change p

                    else
                        p
                )
                draft.panels
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Got (Ok dashboard) ->
            load ctx dashboard model

        Got (Err failure) ->
            ( { model | dashboard = Remote.settle model.dashboard (Err failure) }, Cmd.none, Teams.ended failure )

        Reload ->
            ( { model | dashboard = Remote.Loading }, Dashboards.get l model.id Got, [] )

        TitleTyped text ->
            record ctx [ History.label (Copy.didTitle l), History.coalesce Title ] (\d -> { d | title = text }) model

        DescriptionTyped text ->
            record ctx [ History.label (Copy.didDescription l), History.coalesce Description ] (\d -> { d | description = text }) model

        PanelTyped id text ->
            record ctx [ History.label (Copy.didRename l), History.coalesce (PanelTitle id) ] (changePanel id (\p -> { p | title = text })) model

        SetSpan id span ->
            record ctx [ History.label (Copy.didSpan l) ] (changePanel id (\p -> { p | span = span })) model

        Remove id ->
            -- the button that was pressed goes away with its row
            record ctx [ History.label (Copy.didRemove l) ] (\d -> { d | panels = List.filter (\p -> p.id /= id) d.panels }) model
                |> andFocus (Ui.neighbour .id id (History.present model.history).panels |> Maybe.map (.id >> titleId) |> Maybe.withDefault "open-explorer")

        OrderMsg inner ->
            let
                ( order, cmd ) =
                    Sortable.update inner model.order

                before =
                    (History.present model.history).panels

                after =
                    Sortable.reorder Ids.int .id model.order order before

                next =
                    { model | order = order }

                ( done, more, outs ) =
                    if after == before then
                        ( next, Cmd.none, [] )

                    else
                        record ctx [ History.label (Copy.didReorder l) ] (\d -> { d | panels = after }) next
            in
            ( done, Cmd.batch [ Cmd.map OrderMsg cmd, more ], outs )

        BoardMsg inner ->
            -- the preview may be zoomed, but the address of the editor holds no range
            Board.update ctx inner model.board
                |> (\( board, cmd, outs ) -> ( { model | board = board }, Cmd.map BoardMsg cmd, List.filter ((==) SessionEnded) outs ))

        Undo ->
            { model | history = History.undo model.history, problem = Nothing } |> preview ctx

        Redo ->
            { model | history = History.redo model.history, problem = Nothing } |> preview ctx

        Save ->
            if model.saving || not (isDirty model) then
                ( model, Cmd.none, [] )

            else
                case firstProblem l (History.present model.history) of
                    Just problem ->
                        ( { model | problem = Just problem }, Cmd.none, [] )

                    Nothing ->
                        save ctx model

        Saved reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> wasSaved l result { model | keys = keys })

        UseTheirs ->
            case model.theirs of
                Just dashboard ->
                    load ctx dashboard model |> andFocus "dashboard-title"

                Nothing ->
                    ( model, Cmd.none, [] )

        KeepMine ->
            case model.theirs of
                Just dashboard ->
                    save ctx { model | version = dashboard.version, theirs = Nothing } |> andFocus "dashboard-title"

                Nothing ->
                    ( model, Cmd.none, [] )

        AskDelete ->
            ConfirmDialog.open "dashboard-delete-open" model.confirm |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( confirm, cmd ) -> ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, [] ))

        DeleteConfirmed ->
            let
                ( keys, cmd ) =
                    Dashboards.delete l model.id Deleted model.keys
            in
            ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, [] )

        Deleted reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> deleted l result { model | keys = keys })

        Focused ->
            ( model, Cmd.none, [] )


deleted : Locale -> Result Remote.Problem () -> Model -> ( Model, Cmd Msg, List Out )
deleted l result model =
    case result of
        Ok () ->
            -- nothing is left to save, so the way out does not ask
            ( { model | history = History.markSaved model.history }
            , Cmd.none
            , [ Notify Theme.Success (Copy.deleted l (History.saved model.history).title), Go Route.Dashboards ]
            )

        Err failure ->
            ( { model | confirm = ConfirmDialog.setFailed failure model.confirm }, Cmd.none, Teams.ended failure )


wasSaved : Locale -> Result Remote.Problem Dashboard -> Model -> ( Model, Cmd Msg, List Out )
wasSaved l result model =
    case result of
        Ok dashboard ->
            ( { model | saving = False, history = History.markSaved model.history }
            , Cmd.none
            , [ Notify Theme.Success (Copy.saved l dashboard.row.title), Go (Route.Dashboard model.id) ]
            )

        Err failure ->
            let
                stopped =
                    { model | saving = False }
            in
            case Remote.extension "current" Dashboards.decoder failure of
                Just dashboard ->
                    ( { stopped | theirs = Just dashboard }, Cmd.none, [] ) |> andFocus "dashboard-conflict"

                Nothing ->
                    ( { stopped | problem = Just (Api.explain l failure) }, Cmd.none, Teams.ended failure )


andFocus : String -> ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg, List Out )
andFocus id ( model, cmd, outs ) =
    ( model, Cmd.batch [ cmd, Klar.focus id Focused ], outs )


titleId : Int -> String
titleId panelId =
    "panel-title-" ++ String.fromInt panelId


save : Context -> Model -> ( Model, Cmd Msg, List Out )
save ctx model =
    let
        draft =
            History.present model.history

        ( keys, cmd ) =
            Dashboards.save (Settings.locale ctx.settings)
                model.id
                { title = String.trim draft.title, description = String.trim draft.description, version = model.version, panels = draft.panels }
                Saved
                model.keys
    in
    ( { model | saving = True, problem = Nothing, keys = keys }, cmd, [] )


badTitle : String -> Bool
badTitle text =
    let
        length =
            String.length (String.trim text)
    in
    length < 1 || length > 80


firstProblem : Locale -> Draft -> Maybe String
firstProblem l draft =
    if badTitle draft.title then
        Just (Copy.lengthTitle l)

    else if List.any (.title >> badTitle) draft.panels then
        Just (Copy.lengthPanel l)

    else
        Nothing


errorWhen : Bool -> String -> Maybe String
errorWhen wrong text =
    if wrong then
        Just text

    else
        Nothing



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        mine =
            Remote.toMaybe model.dashboard |> Maybe.map (.row >> .teamId >> Teams.owns ctx) |> Maybe.withDefault False

        saved =
            (History.saved model.history).title
    in
    { header =
        PageHeader.view
            [ PageHeader.title
                (if saved == "" then
                    Route.title l (Route.DashboardEdit model.id)

                 else
                    Copy.editing l saved
                )
            , PageHeader.backLink { href = Route.href (Route.Dashboard model.id), label = Copy.backToView l }
            , PageHeader.actions
                (if mine then
                    [ History.controls [ History.settings ctx.settings, History.showShortcuts ] { onUndo = Undo, onRedo = Redo } model.history
                    , Button.view [ Button.id "dashboard-delete-open", Button.danger, Button.onClick AskDelete, Button.settings ctx.settings ] (Copy.delete l)
                    , Button.view
                        [ Button.primary, Button.id "dashboard-save", Button.onClick Save, Button.loading model.saving, Button.disabled (not (isDirty model)), Button.settings ctx.settings ]
                        (Copy.save l)
                    ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "dashboard-edit", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.dashboard
                (\d ->
                    if mine then
                        editor ctx model

                    else
                        [ Teams.notYours ctx d.row.teamName ]
                )
            )
    , overlays =
        [ ConfirmDialog.view ConfirmMsg
            [ ConfirmDialog.message (Copy.deleteBody l)
            , ConfirmDialog.confirmLabel (Copy.delete l)
            , ConfirmDialog.cancelLabel (Copy.cancel l)
            , ConfirmDialog.tone Theme.Danger
            , ConfirmDialog.onConfirm DeleteConfirmed
            , ConfirmDialog.settings ctx.settings
            ]
            model.confirm
            (Copy.deleteTitle l saved)
        ]
    }


editor : Context -> Model -> List (Html Msg)
editor ctx model =
    let
        l =
            Settings.locale ctx.settings

        draft =
            History.present model.history
    in
    [ case model.theirs of
        Just _ ->
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "dashboard-conflict"
                , Alert.actions
                    [ Button.view [ Button.small, Button.id "dashboard-use-theirs", Button.onClick UseTheirs, Button.settings ctx.settings ] (Copy.useTheirs l)
                    , Button.view [ Button.small, Button.id "dashboard-keep-mine", Button.onClick KeepMine, Button.settings ctx.settings ] (Copy.keepMine l)
                    ]
                , Alert.settings ctx.settings
                ]
                (Copy.conflict l)

        Nothing ->
            Html.text ""
    , case model.problem of
        Just text ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "dashboard-refused", Alert.settings ctx.settings ] text

        Nothing ->
            Html.text ""
    , Card.view [ Card.title (Route.title l (Route.Dashboard model.id)), Card.headingLevel 2, Card.actions [ FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (isDirty model) ] ]
        [ Layout.grid [ Layout.columns 2, Layout.minColumn 280, Layout.gap 4, Layout.alignStart ]
            [ TextInput.view
                [ TextInput.id "dashboard-title"
                , TextInput.label (Copy.title l)
                , TextInput.required
                , TextInput.value draft.title
                , TextInput.onInput TitleTyped
                , TextInput.errorMaybe (errorWhen (badTitle draft.title) (Copy.lengthTitle l))
                , TextInput.settings ctx.settings
                ]
            , TextInput.view
                [ TextInput.id "dashboard-description"
                , TextInput.label (Copy.description l)
                , TextInput.value draft.description
                , TextInput.onInput DescriptionTyped
                , TextInput.maxLength 300
                , TextInput.settings ctx.settings
                ]
            ]
        ]
    , Card.view [ Card.title (Copy.panels l), Card.headingLevel 2, Card.actions [ Button.view [ Button.small, Button.id "open-explorer", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.Explore)), Button.settings ctx.settings ] (Copy.openExplorer l) ] ]
        [ Sortable.view OrderMsg
            [ Sortable.ariaLabel (Copy.panelsAria l), Sortable.moveButtons, Sortable.emptyText (Copy.empty l), Sortable.settings ctx.settings ]
            model.order
            (List.map (\p -> Sortable.item Ids.int p.id p.title (panelRow ctx model.id p)) draft.panels)
        ]
    , Text.headingAt 2 (Copy.preview l)
    , Html.map BoardMsg (Board.grid ctx draft.panels model.board)
    ]


panelRow : Context -> Int -> Panel -> Html Msg
panelRow ctx dashboardId panel =
    let
        l =
            Settings.locale ctx.settings

        id =
            String.fromInt panel.id

        q =
            panel.query

        address =
            Route.href Route.Explore ++ "?" ++ Explore.params (Explore.toParams q ++ [ ( "dashboard", String.fromInt dashboardId ), ( "panel", id ) ])
    in
    -- beside each other where both fit, otherwise the title has the width of the row
    Layout.grid [ Layout.columns 2, Layout.minColumn 280, Layout.gap 3, Layout.alignCenter ]
        [ Layout.stack [ Layout.gap 1 ]
            [ TextInput.view
                [ TextInput.id (titleId panel.id)
                , TextInput.label (Copy.panelTitle l)
                , TextInput.value panel.title
                , TextInput.onInput (PanelTyped panel.id)
                , TextInput.errorMaybe (errorWhen (badTitle panel.title) (Copy.lengthPanel l))
                , TextInput.settings ctx.settings
                ]
            , Text.caption (Copy.metricName l q.metric ++ " · " ++ Copy.kindName l q.kind ++ " · " ++ Copy.groupName l (Explore.groupOf q))
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
            [ SegmentedControl.view
                [ SegmentedControl.id ("panel-span-" ++ id)
                , SegmentedControl.label (Copy.width l panel.title)
                , SegmentedControl.labelHidden
                , SegmentedControl.options (List.map (\n -> SegmentedControl.option n (Copy.columns l n)) [ 1, 2, 3 ])
                , SegmentedControl.selected panel.span
                , SegmentedControl.onChange (SetSpan panel.id)
                , SegmentedControl.settings ctx.settings
                ]
            , Button.view [ Button.small, Button.href (Link.internal address), Button.ariaLabel (Copy.editQueryOf l panel.title), Button.settings ctx.settings ] (Copy.editQuery l)
            , Button.iconOnly [ Button.ghost, Button.small, Button.onClick (Remove panel.id) ] Icon.trash (Copy.remove l panel.title)
            ]
        ]
