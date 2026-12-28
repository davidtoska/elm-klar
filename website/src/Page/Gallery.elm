module Page.Gallery exposing (Model, Msg, compilerSubscriptions, ensure, init, leave, subscriptions, update, view)

{-| The component gallery: the index and one configurable page per component.
The existing scenario models are grouped by domain. A scenario model is
created the first time it is visited and then kept, so its state (filters, open
dialogs, typed text) survives navigating away.

Every page has the same shape (see `Page.Gallery.Foundations`): `Model`, `Msg`,
`init`, `update`, `view` and `subscriptions`, which is what keeps this module
mechanical.

-}

import Html exposing (Html)
import Html.Lazy
import Klar.Locale exposing (Locale)
import Klar.Settings exposing (Settings)
import Page.Gallery.Access as Access
import Page.Gallery.Actions as Actions
import Page.Gallery.Ai as Ai
import Page.Gallery.Arranging as Arranging
import Page.Gallery.Basics as Basics
import Page.Gallery.Catalog as Catalog exposing (Section(..))
import Page.Gallery.DataDisplay as DataDisplay
import Page.Gallery.DataGrids as DataGrids
import Page.Gallery.DateTime as DateTime
import Page.Gallery.Examples as Examples
import Page.Gallery.Flow as Flow
import Page.Gallery.FormModel as FormModel
import Page.Gallery.Forms as Forms
import Page.Gallery.Foundations as Foundations
import Page.Gallery.Index as Index
import Page.Gallery.Markdown as Markdown
import Page.Gallery.Navigation as Navigation
import Page.Gallery.NextComponents as NextComponents
import Page.Gallery.Overlays as Overlays
import Page.Gallery.Picking as Picking
import Page.Gallery.Processes as Processes
import Page.Gallery.Recurring as Recurring
import Page.Gallery.Review as Review
import Page.Gallery.Rules as Rules
import Page.Gallery.Selects as Selects
import Page.Gallery.ServerLists as ServerLists
import Page.Gallery.StaleData as StaleData
import Page.Gallery.Structured as Structured
import Page.Gallery.Tables as Tables
import Page.Gallery.TimeGrid as TimeGrid
import Page.Gallery.Workbench as Workbench
import Showcase.Config as Config
import Showcase.Playground as Playground



-- MODEL


type alias Model =
    { playground : Playground.Model
    , index : Index.Model
    , foundations : Maybe Foundations.Model
    , basics : Maybe Basics.Model
    , selects : Maybe Selects.Model
    , tables : Maybe Tables.Model
    , forms : Maybe Forms.Model
    , formModel : Maybe FormModel.Model
    , dateTime : Maybe DateTime.Model
    , scheduling : Maybe TimeGrid.Model
    , overlays : Maybe Overlays.Model
    , navigation : Maybe Navigation.Model
    , dataDisplay : Maybe DataDisplay.Model
    , rules : Maybe Rules.Model
    , arranging : Maybe Arranging.Model
    , actions : Maybe Actions.Model
    , flow : Maybe Flow.Model
    , markdown : Maybe Markdown.Model
    , review : Maybe Review.Model
    , structured : Maybe Structured.Model
    , picking : Maybe Picking.Model
    , access : Maybe Access.Model
    , recurring : Maybe Recurring.Model
    , staleData : Maybe StaleData.Model
    , serverLists : Maybe ServerLists.Model
    , dataGrids : Maybe DataGrids.Model
    , workbench : Maybe Workbench.Model
    , nextComponents : Maybe NextComponents.Model
    , processes : Maybe Processes.Model
    , ai : Maybe Ai.Model
    }


init : Model
init =
    { playground = Playground.init
    , index = Index.init
    , foundations = Nothing
    , basics = Nothing
    , selects = Nothing
    , tables = Nothing
    , forms = Nothing
    , formModel = Nothing
    , dateTime = Nothing
    , scheduling = Nothing
    , overlays = Nothing
    , navigation = Nothing
    , dataDisplay = Nothing
    , rules = Nothing
    , arranging = Nothing
    , actions = Nothing
    , flow = Nothing
    , markdown = Nothing
    , review = Nothing
    , structured = Nothing
    , picking = Nothing
    , access = Nothing
    , recurring = Nothing
    , staleData = Nothing
    , serverLists = Nothing
    , dataGrids = Nothing
    , workbench = Nothing
    , nextComponents = Nothing
    , processes = Nothing
    , ai = Nothing
    }



-- UPDATE


type Msg
    = PlaygroundMsg Playground.Msg
    | IndexMsg Index.Msg
    | FoundationsMsg Foundations.Msg
    | BasicsMsg Basics.Msg
    | SelectsMsg Selects.Msg
    | TablesMsg Tables.Msg
    | FormsMsg Forms.Msg
    | FormModelMsg FormModel.Msg
    | DateTimeMsg DateTime.Msg
    | SchedulingMsg TimeGrid.Msg
    | OverlaysMsg Overlays.Msg
    | NavigationMsg Navigation.Msg
    | DataDisplayMsg DataDisplay.Msg
    | RulesMsg Rules.Msg
    | ArrangingMsg Arranging.Msg
    | ActionsMsg Actions.Msg
    | FlowMsg Flow.Msg
    | MarkdownMsg Markdown.Msg
    | ReviewMsg Review.Msg
    | StructuredMsg Structured.Msg
    | PickingMsg Picking.Msg
    | AccessMsg Access.Msg
    | RecurringMsg Recurring.Msg
    | StaleDataMsg StaleData.Msg
    | ServerListsMsg ServerLists.Msg
    | DataGridsMsg DataGrids.Msg
    | WorkbenchMsg Workbench.Msg
    | NextComponentsMsg NextComponents.Msg
    | ProcessesMsg Processes.Msg
    | AiMsg Ai.Msg


{-| Creates the page for a section if it has not been visited yet. Call it when
the route changes.
-}
ensure : Section -> Model -> ( Model, Cmd Msg )
ensure section previous =
    let
        component =
            case section of
                Component name ->
                    name

                _ ->
                    ""

        model =
            { previous | playground = Playground.select component previous.playground }

        ( ensured, cmd ) =
            ensureGroup (Catalog.group section) model

        ( playground, compilerCmd ) =
            Playground.load component ensured.playground
    in
    ( { ensured | playground = playground }, Cmd.batch [ cmd, Cmd.map PlaygroundMsg compilerCmd ] )


ensureGroup : Section -> Model -> ( Model, Cmd Msg )
ensureGroup section model =
    case section of
        Component _ ->
            ( model, Cmd.none )

        Foundations ->
            create model.foundations Foundations.init (\page -> { model | foundations = page }) FoundationsMsg model

        Basics ->
            create model.basics Basics.init (\page -> { model | basics = page }) BasicsMsg model

        Selects ->
            create model.selects Selects.init (\page -> { model | selects = page }) SelectsMsg model

        Tables ->
            create model.tables Tables.init (\page -> { model | tables = page }) TablesMsg model

        Forms ->
            create model.forms Forms.init (\page -> { model | forms = page }) FormsMsg model

        FormModel ->
            create model.formModel FormModel.init (\page -> { model | formModel = page }) FormModelMsg model

        DateTime ->
            create model.dateTime (DateTime.init (Playground.current model.playground)) (\page -> { model | dateTime = page }) DateTimeMsg model

        Scheduling ->
            create model.scheduling TimeGrid.init (\page -> { model | scheduling = page }) SchedulingMsg model

        Overlays ->
            create model.overlays Overlays.init (\page -> { model | overlays = page }) OverlaysMsg model

        Navigation ->
            create model.navigation (Navigation.init (Playground.current model.playground)) (\page -> { model | navigation = page }) NavigationMsg model

        DataDisplay ->
            create model.dataDisplay DataDisplay.init (\page -> { model | dataDisplay = page }) DataDisplayMsg model

        Rules ->
            create model.rules Rules.init (\page -> { model | rules = page }) RulesMsg model

        Arranging ->
            create model.arranging Arranging.init (\page -> { model | arranging = page }) ArrangingMsg model

        Actions ->
            create model.actions Actions.init (\page -> { model | actions = page }) ActionsMsg model

        Flow ->
            create model.flow Flow.init (\page -> { model | flow = page }) FlowMsg model

        Markdown ->
            create model.markdown Markdown.init (\page -> { model | markdown = page }) MarkdownMsg model

        Review ->
            create model.review Review.init (\page -> { model | review = page }) ReviewMsg model

        Structured ->
            create model.structured Structured.init (\page -> { model | structured = page }) StructuredMsg model

        Picking ->
            create model.picking Picking.init (\page -> { model | picking = page }) PickingMsg model

        Access ->
            create model.access Access.init (\page -> { model | access = page }) AccessMsg model

        Recurring ->
            create model.recurring Recurring.init (\page -> { model | recurring = page }) RecurringMsg model

        StaleData ->
            create model.staleData StaleData.init (\page -> { model | staleData = page }) StaleDataMsg model

        ServerLists ->
            create model.serverLists ServerLists.init (\page -> { model | serverLists = page }) ServerListsMsg model

        DataGrids ->
            create model.dataGrids DataGrids.init (\page -> { model | dataGrids = page }) DataGridsMsg model

        Examples ->
            ( model, Cmd.none )

        Workbench ->
            create model.workbench Workbench.init (\page -> { model | workbench = page }) WorkbenchMsg model

        NextComponents ->
            create model.nextComponents NextComponents.init (\page -> { model | nextComponents = page }) NextComponentsMsg model

        Ai ->
            create model.ai Ai.init (\page -> { model | ai = page }) AiMsg model

        Processes ->
            create model.processes Processes.init (\page -> { model | processes = page }) ProcessesMsg model


create : Maybe page -> ( page, Cmd pageMsg ) -> (Maybe page -> Model) -> (pageMsg -> Msg) -> Model -> ( Model, Cmd Msg )
create existing ( page, cmd ) store toMsg model =
    case existing of
        Just _ ->
            ( model, Cmd.none )

        Nothing ->
            ( store (Just page), Cmd.map toMsg cmd )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        PlaygroundMsg inner ->
            ( { model | playground = Playground.update inner model.playground }, Cmd.map PlaygroundMsg (Playground.command inner model.playground) )

        IndexMsg inner ->
            ( { model | index = Index.update inner model.index }, Cmd.none )

        FoundationsMsg inner ->
            step model.foundations (Foundations.update inner) (\page -> { model | foundations = page }) FoundationsMsg model

        BasicsMsg inner ->
            step model.basics (Basics.update inner) (\page -> { model | basics = page }) BasicsMsg model

        SelectsMsg inner ->
            step model.selects (Selects.update inner) (\page -> { model | selects = page }) SelectsMsg model

        TablesMsg inner ->
            step model.tables (Tables.update inner) (\page -> { model | tables = page }) TablesMsg model

        FormsMsg inner ->
            step model.forms (Forms.update inner) (\page -> { model | forms = page }) FormsMsg model

        FormModelMsg inner ->
            step model.formModel (FormModel.update inner) (\page -> { model | formModel = page }) FormModelMsg model

        DateTimeMsg inner ->
            step model.dateTime (DateTime.update inner) (\page -> { model | dateTime = page }) DateTimeMsg model

        SchedulingMsg inner ->
            step model.scheduling (TimeGrid.update inner) (\page -> { model | scheduling = page }) SchedulingMsg model

        OverlaysMsg inner ->
            step model.overlays (Overlays.update (Playground.current model.playground) inner) (\page -> { model | overlays = page }) OverlaysMsg model

        NavigationMsg inner ->
            step model.navigation (Navigation.update inner) (\page -> { model | navigation = page }) NavigationMsg model

        DataDisplayMsg inner ->
            step model.dataDisplay (DataDisplay.update (Playground.current model.playground) inner) (\page -> { model | dataDisplay = page }) DataDisplayMsg model

        RulesMsg inner ->
            step model.rules (Rules.update inner) (\page -> { model | rules = page }) RulesMsg model

        ArrangingMsg inner ->
            step model.arranging (Arranging.update inner) (\page -> { model | arranging = page }) ArrangingMsg model

        ActionsMsg inner ->
            step model.actions (Actions.update inner) (\page -> { model | actions = page }) ActionsMsg model

        FlowMsg inner ->
            step model.flow (Flow.update (Playground.current model.playground) inner) (\page -> { model | flow = page }) FlowMsg model

        MarkdownMsg inner ->
            step model.markdown (Markdown.update inner) (\page -> { model | markdown = page }) MarkdownMsg model

        ReviewMsg inner ->
            step model.review (Review.update inner) (\page -> { model | review = page }) ReviewMsg model

        StructuredMsg inner ->
            step model.structured (Structured.update inner) (\page -> { model | structured = page }) StructuredMsg model

        PickingMsg inner ->
            step model.picking (Picking.update inner) (\page -> { model | picking = page }) PickingMsg model

        AccessMsg inner ->
            step model.access (Access.update inner) (\page -> { model | access = page }) AccessMsg model

        RecurringMsg inner ->
            step model.recurring (Recurring.update inner) (\page -> { model | recurring = page }) RecurringMsg model

        StaleDataMsg inner ->
            step model.staleData (StaleData.update inner) (\page -> { model | staleData = page }) StaleDataMsg model

        ServerListsMsg inner ->
            step model.serverLists (ServerLists.update (Playground.current model.playground) inner) (\page -> { model | serverLists = page }) ServerListsMsg model

        DataGridsMsg inner ->
            step model.dataGrids (DataGrids.update inner) (\page -> { model | dataGrids = page }) DataGridsMsg model

        WorkbenchMsg inner ->
            step model.workbench (Workbench.update inner) (\page -> { model | workbench = page }) WorkbenchMsg model

        NextComponentsMsg inner ->
            step model.nextComponents (NextComponents.update inner) (\page -> { model | nextComponents = page }) NextComponentsMsg model

        AiMsg inner ->
            step model.ai (Ai.update inner) (\page -> { model | ai = page }) AiMsg model

        ProcessesMsg inner ->
            step model.processes (Processes.update inner) (\page -> { model | processes = page }) ProcessesMsg model


{-| Runs a page's update on its model, if the page exists.
-}
step : Maybe page -> (page -> ( page, Cmd pageMsg )) -> (Maybe page -> Model) -> (pageMsg -> Msg) -> Model -> ( Model, Cmd Msg )
step existing change store toMsg model =
    case existing of
        Just page ->
            let
                ( next, cmd ) =
                    change page
            in
            ( store (Just next), Cmd.map toMsg cmd )

        Nothing ->
            ( model, Cmd.none )



-- VIEW


view : Settings -> Locale -> Maybe Section -> Model -> Html Msg
view settings locale maybeSection model =
    let
        content =
            viewContent settings locale maybeSection model
    in
    case maybeSection of
        Just (Component name) ->
            Playground.view PlaygroundMsg name (Catalog.title (Catalog.owner name)) model.playground content

        _ ->
            content


viewContent : Settings -> Locale -> Maybe Section -> Model -> Html Msg
viewContent settings locale maybeSection model =
    case maybeSection of
        Nothing ->
            Html.map IndexMsg (Index.view locale model.index)

        Just section ->
            case Catalog.group section of
                Component _ ->
                    Html.text ""

                Foundations ->
                    show FoundationsMsg Foundations.view (Playground.current model.playground) locale model.foundations

                Basics ->
                    show BasicsMsg Basics.view (Playground.current model.playground) locale model.basics

                Selects ->
                    show SelectsMsg Selects.view (Playground.current model.playground) locale model.selects

                Tables ->
                    show TablesMsg Tables.view (Playground.current model.playground) locale model.tables

                Forms ->
                    show FormsMsg Forms.view (Playground.current model.playground) locale model.forms

                FormModel ->
                    show FormModelMsg FormModel.view (Playground.current model.playground) locale model.formModel

                DateTime ->
                    show DateTimeMsg DateTime.view (Playground.current model.playground) locale model.dateTime

                Scheduling ->
                    show SchedulingMsg TimeGrid.view (Playground.current model.playground) locale model.scheduling

                Overlays ->
                    show OverlaysMsg Overlays.view (Playground.current model.playground) locale model.overlays

                Navigation ->
                    show NavigationMsg Navigation.view (Playground.current model.playground) locale model.navigation

                DataDisplay ->
                    showWithSettings DataDisplayMsg DataDisplay.view (Playground.current model.playground) settings locale model.dataDisplay

                Rules ->
                    show RulesMsg Rules.view (Playground.current model.playground) locale model.rules

                Arranging ->
                    show ArrangingMsg Arranging.view (Playground.current model.playground) locale model.arranging

                Actions ->
                    show ActionsMsg Actions.view (Playground.current model.playground) locale model.actions

                Flow ->
                    show FlowMsg Flow.view (Playground.current model.playground) locale model.flow

                Markdown ->
                    show MarkdownMsg Markdown.view (Playground.current model.playground) locale model.markdown

                Review ->
                    show ReviewMsg Review.view (Playground.current model.playground) locale model.review

                Structured ->
                    show StructuredMsg Structured.view (Playground.current model.playground) locale model.structured

                Picking ->
                    show PickingMsg Picking.view (Playground.current model.playground) locale model.picking

                Access ->
                    showWithSettings AccessMsg Access.view (Playground.current model.playground) settings locale model.access

                Recurring ->
                    show RecurringMsg Recurring.view (Playground.current model.playground) locale model.recurring

                StaleData ->
                    showWithSettings StaleDataMsg StaleData.view (Playground.current model.playground) settings locale model.staleData

                ServerLists ->
                    show ServerListsMsg ServerLists.view (Playground.current model.playground) locale model.serverLists

                DataGrids ->
                    showWithSettings DataGridsMsg DataGrids.view (Playground.current model.playground) settings locale model.dataGrids

                Examples ->
                    Examples.view

                Workbench ->
                    showWithSettings WorkbenchMsg Workbench.view (Playground.current model.playground) settings locale model.workbench

                NextComponents ->
                    showWithSettings NextComponentsMsg NextComponents.view (Playground.current model.playground) settings locale model.nextComponents

                Ai ->
                    showWithSettings AiMsg Ai.view (Playground.current model.playground) settings locale model.ai

                Processes ->
                    showWithSettings ProcessesMsg Processes.view (Playground.current model.playground) settings locale model.processes


show : (pageMsg -> Msg) -> (Config.Config -> Locale -> page -> Html pageMsg) -> Config.Config -> Locale -> Maybe page -> Html Msg
show toMsg viewPage config locale maybePage =
    case maybePage of
        Just page ->
            Html.map toMsg (Html.Lazy.lazy3 viewPage config locale page)

        Nothing ->
            Html.text ""


showWithSettings : (pageMsg -> Msg) -> (Config.Config -> Settings -> Locale -> page -> Html pageMsg) -> Config.Config -> Settings -> Locale -> Maybe page -> Html Msg
showWithSettings toMsg viewPage config settings locale maybePage =
    case maybePage of
        Just page ->
            Html.map toMsg (Html.Lazy.lazy4 viewPage config settings locale page)

        Nothing ->
            Html.text ""



-- SUBSCRIPTIONS


{-| Only the page on screen listens.
-}
compilerSubscriptions : Sub Msg
compilerSubscriptions =
    Sub.map PlaygroundMsg Playground.subscriptions


subscriptions : Maybe Section -> Model -> Sub Msg
subscriptions maybeSection model =
    case maybeSection of
        Nothing ->
            Sub.none

        Just section ->
            case Catalog.group section of
                Component _ ->
                    Sub.none

                Foundations ->
                    sub FoundationsMsg Foundations.subscriptions model.foundations

                Basics ->
                    sub BasicsMsg Basics.subscriptions model.basics

                Selects ->
                    sub SelectsMsg Selects.subscriptions model.selects

                Tables ->
                    sub TablesMsg Tables.subscriptions model.tables

                Forms ->
                    sub FormsMsg Forms.subscriptions model.forms

                FormModel ->
                    sub FormModelMsg FormModel.subscriptions model.formModel

                DateTime ->
                    sub DateTimeMsg DateTime.subscriptions model.dateTime

                Scheduling ->
                    sub SchedulingMsg TimeGrid.subscriptions model.scheduling

                Overlays ->
                    sub OverlaysMsg Overlays.subscriptions model.overlays

                Navigation ->
                    sub NavigationMsg Navigation.subscriptions model.navigation

                DataDisplay ->
                    sub DataDisplayMsg DataDisplay.subscriptions model.dataDisplay

                Rules ->
                    sub RulesMsg Rules.subscriptions model.rules

                Arranging ->
                    sub ArrangingMsg Arranging.subscriptions model.arranging

                Actions ->
                    sub ActionsMsg Actions.subscriptions model.actions

                Flow ->
                    sub FlowMsg (Flow.subscriptions (Playground.current model.playground)) model.flow

                Markdown ->
                    sub MarkdownMsg Markdown.subscriptions model.markdown

                Review ->
                    sub ReviewMsg Review.subscriptions model.review

                Structured ->
                    sub StructuredMsg Structured.subscriptions model.structured

                Picking ->
                    sub PickingMsg Picking.subscriptions model.picking

                Access ->
                    sub AccessMsg Access.subscriptions model.access

                Recurring ->
                    sub RecurringMsg Recurring.subscriptions model.recurring

                StaleData ->
                    sub StaleDataMsg StaleData.subscriptions model.staleData

                ServerLists ->
                    sub ServerListsMsg ServerLists.subscriptions model.serverLists

                DataGrids ->
                    Sub.none

                Examples ->
                    Sub.none

                Workbench ->
                    sub WorkbenchMsg Workbench.subscriptions model.workbench

                NextComponents ->
                    sub NextComponentsMsg NextComponents.subscriptions model.nextComponents

                Ai ->
                    sub AiMsg Ai.subscriptions model.ai

                Processes ->
                    sub ProcessesMsg Processes.subscriptions model.processes


sub : (pageMsg -> Msg) -> (page -> Sub pageMsg) -> Maybe page -> Sub Msg
sub toMsg subscriptionsOf maybePage =
    case maybePage of
        Just page ->
            Sub.map toMsg (subscriptionsOf page)

        Nothing ->
            Sub.none


leave : Model -> Model
leave model =
    { model | processes = Maybe.map Processes.leave model.processes }
