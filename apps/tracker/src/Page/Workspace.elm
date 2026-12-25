module Page.Workspace exposing
    ( Model
    , Msg
    , init
    , isDirty
    , overlays
    , shortcuts
    , update
    , view
    )

{-| The screens that reach over the projects and have no page family of their own: the flow report,
the calendar, the triage queue, the import and the trash. One page model for them all, as
`Page.Admin` is for the administration. A person without
the permission of the screen sees the forbidden page, and nothing is asked of the server.
-}

import Context exposing (Context, Out)
import Copy.Admin as Admin
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.StatusPage as StatusPage
import Page.Calendar as Calendar
import Page.Import as Import
import Page.ReportFlow as Flow
import Page.Trash as Trash
import Page.Triage as Triage
import Route exposing (WorkspaceTarget(..))


type Model
    = FlowPage Flow.Model
    | CalendarPage Calendar.Model
    | TrashPage Trash.Model
    | TriagePage Triage.Model
    | ImportPage Import.Model
    | Forbidden


type Msg
    = FlowMsg Flow.Msg
    | CalendarMsg Calendar.Msg
    | TrashMsg Trash.Msg
    | TriageMsg Triage.Msg
    | ImportMsg Import.Msg


init : Context -> WorkspaceTarget -> ( Model, Cmd Msg )
init ctx target =
    if not (ctx.can (Route.workspacePermission target)) then
        ( Forbidden, Cmd.none )

    else
        case target of
            WorkspaceFlow ->
                Flow.init ctx |> Tuple.mapBoth FlowPage (Cmd.map FlowMsg)

            WorkspaceCalendar ->
                Calendar.init ctx |> Tuple.mapBoth CalendarPage (Cmd.map CalendarMsg)

            WorkspaceTrash ->
                Trash.init ctx |> Tuple.mapBoth TrashPage (Cmd.map TrashMsg)

            WorkspaceTriage ->
                Triage.init ctx |> Tuple.mapBoth TriagePage (Cmd.map TriageMsg)

            WorkspaceImport ->
                Import.init ctx |> Tuple.mapBoth ImportPage (Cmd.map ImportMsg)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case ( msg, model ) of
        ( FlowMsg inner, FlowPage page ) ->
            lift FlowPage FlowMsg (Flow.update inner page)

        ( CalendarMsg inner, CalendarPage page ) ->
            lift CalendarPage CalendarMsg (Calendar.update ctx inner page)

        ( TrashMsg inner, TrashPage page ) ->
            lift TrashPage TrashMsg (Trash.update ctx inner page)

        ( TriageMsg inner, TriagePage page ) ->
            lift TriagePage TriageMsg (Triage.update ctx inner page)

        ( ImportMsg inner, ImportPage page ) ->
            lift ImportPage ImportMsg (Import.update ctx inner page)

        _ ->
            ( model, Cmd.none, [] )


lift : (a -> Model) -> (am -> Msg) -> ( a, Cmd am, List Out ) -> ( Model, Cmd Msg, List Out )
lift wrap toMsg ( page, cmd, outs ) =
    ( wrap page, Cmd.map toMsg cmd, outs )


{-| Whether leaving the page would lose work.
-}
isDirty : Context -> Model -> Bool
isDirty ctx model =
    case model of
        ImportPage page ->
            Import.isDirty ctx page

        _ ->
            False


{-| The keys of the page itself.
-}
shortcuts : Locale -> Model -> List (Shortcut.Shortcut Msg)
shortcuts l model =
    case model of
        TriagePage page ->
            List.map (Shortcut.map TriageMsg) (Triage.shortcuts l page)

        _ ->
            []


{-| `keys` are the shortcuts of the whole application, for the queue that binds keys of its own.
-}
view : Context -> List (Shortcut.Shortcut any) -> WorkspaceTarget -> Model -> Html Msg
view ctx keys target model =
    case model of
        FlowPage page ->
            Flow.view ctx.settings page |> Html.map FlowMsg

        CalendarPage page ->
            Calendar.view ctx page |> Html.map CalendarMsg

        TrashPage page ->
            Trash.view ctx page |> Html.map TrashMsg

        TriagePage page ->
            Triage.view ctx keys page |> Html.map TriageMsg

        ImportPage page ->
            Import.view ctx page |> Html.map ImportMsg

        Forbidden ->
            let
                l =
                    Settings.locale ctx.settings

                permission =
                    Route.workspacePermission target
            in
            Layout.stack [ Layout.gap 4 ]
                [ PageHeader.view [ PageHeader.title (Route.title l (Route.WorkspaceRoute target)) ]
                , StatusPage.view
                    [ StatusPage.title (Admin.noAccessTitle l)
                    , StatusPage.description (Admin.needs l permission)
                    , StatusPage.reference permission
                    , StatusPage.settings ctx.settings
                    ]
                    StatusPage.forbidden
                ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model of
        CalendarPage page ->
            List.map (Overlay.map CalendarMsg) (Calendar.overlays ctx page)

        TrashPage page ->
            List.map (Overlay.map TrashMsg) (Trash.overlays ctx page)

        TriagePage page ->
            List.map (Overlay.map TriageMsg) (Triage.overlays ctx page)

        _ ->
            []
