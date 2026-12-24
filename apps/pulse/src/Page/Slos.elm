module Page.Slos exposing (Model, Msg, init, update, urlChanged, view)

{-| Screen 28, the list: every SLO with its target, attainment, budget left (a `Progress`) and the two burn
rates. A segmented control filters by kind; New SLO opens the shared modal form.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Slos as Slos exposing (Slo)
import Context exposing (Context, Out(..))
import Copy.Slos as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Progress as Progress
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.SloForm as SloForm
import Route


type alias Model =
    { list : ServerList.State Int Slo
    , form : SloForm.Model
    }


type Msg
    = ListMsg (ServerList.Msg Slo)
    | GotSlos ServerList.Request (Result Api.Failure (ServerList.Answer Slo))
    | SetSli String
    | New
    | FormMsg SloForm.Msg


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "slos" []).state
                |> ServerList.setParamNames [ "sli", "service" ]

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx { list = base, form = SloForm.init } step


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    if query == ServerList.toQueryString model.list then
        ( model, Cmd.none, [] )

    else
        follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int Slo -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/slos?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/slos" request)
        (Catalogue.answerDecoder Slos.decoder)
        (GotSlos request)


sliOf : Model -> String
sliOf model =
    ServerList.params model.list
        |> List.filter (\( name, _ ) -> name == "sli")
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault ""


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotSlos request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        GotSlos request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetSli sli ->
            follow ctx model (ServerList.setParams [ ( "sli", sli ) ] model.list)

        New ->
            let
                ( form, cmd ) =
                    SloForm.open ctx Nothing model.form
            in
            ( { model | form = form }, Cmd.map FormMsg cmd, [] )

        FormMsg inner ->
            let
                ( form, cmd, event ) =
                    SloForm.update ctx inner model.form

                kept =
                    { model | form = form }
            in
            case event of
                SloForm.Done text ->
                    let
                        ( next, listCmd, outs ) =
                            follow ctx kept (ServerList.refresh model.list)
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, listCmd ], Notify Theme.Success text :: outs )

                SloForm.Conflicted ->
                    let
                        ( next, listCmd, outs ) =
                            follow ctx kept (ServerList.refresh model.list)
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, listCmd ], outs )

                SloForm.SessionOver ->
                    ( kept, Cmd.map FormMsg cmd, [ SessionEnded ] )

                SloForm.NoEvent ->
                    ( kept, Cmd.map FormMsg cmd, [] )


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "outOfBudget" ->
            Theme.Danger

        "burning" ->
            Theme.Warning

        "noData" ->
            Theme.Neutral

        _ ->
            Theme.Success


{-| The share of the budget that is left, 0 to 100.
-}
leftPercent : Slo -> Float
leftPercent slo =
    clamp 0 100 ((1 - slo.consumedShare) * 100)


burnText : Locale -> Maybe Float -> String
burnText l burn =
    case burn of
        Just b ->
            Format.decimal l 2 b ++ "x"

        Nothing ->
            "-"


columns : Context -> List (Table.Column Slo Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "name")
        (Copy.nameColumn l)
        (\slo -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Slo slo.id))) slo.name)
        [ Table.minWidth 180 ]
    , Table.custom (id "status")
        "Status"
        (\slo -> Badge.view [ Badge.tone (statusTone slo.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l slo.status))
        [ Table.width 140, Table.unsortable ]
    , Table.custom (id "service")
        (Copy.serviceColumn l)
        (\slo -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service slo.serviceKey))) slo.serviceName)
        [ Table.minWidth 150, Table.hiddenByDefault ]
    , Table.text (id "sli") (Copy.sliColumn l) (\slo -> Copy.sliName l slo.sli) [ Table.width 130, Table.unsortable, Table.hiddenByDefault ]
    , Table.text (id "target") (Copy.targetColumn l) (\slo -> Copy.targetText l slo.targetPpm) [ Table.width 100, Table.alignRight ]
    , Table.text (id "window") (Copy.windowColumn l) (\slo -> Copy.windowDays l slo.windowDays) [ Table.width 100 ]
    , Table.text (id "attainment")
        (Copy.attainmentColumn l)
        (\slo -> slo.sliValue |> Maybe.map (\v -> Format.decimal l 3 (v * 100) ++ " %") |> Maybe.withDefault "-")
        [ Table.width 105, Table.alignRight, Table.unsortable ]
    , Table.custom (id "budget")
        (Copy.budgetLeftColumn l)
        (\slo ->
            Layout.stack [ Layout.gap 1 ]
                [ Progress.view
                    [ Progress.ariaLabel (Copy.budgetLeft l ++ ": " ++ slo.name)
                    , Progress.value (leftPercent slo)
                    , Progress.tone (statusTone slo.status)
                    , Progress.size Theme.Small
                    , Progress.settings ctx.settings
                    ]
                , Html.text (Copy.budgetValue l slo.unit slo.remaining)
                ]
        )
        [ Table.width 150, Table.unsortable ]
    , Table.text (id "burn1h") (Copy.burn1hColumn l) (\slo -> burnText l slo.burn1h) [ Table.width 100, Table.alignRight, Table.unsortable ]
    , Table.text (id "burn6h") (Copy.burn6hColumn l) (\slo -> burnText l slo.burn6h) [ Table.width 100, Table.alignRight, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.slosTitle l)
            , PageHeader.subtitle (Copy.slosLead l)
            , PageHeader.actions
                (if ctx.can "slo.edit" then
                    [ Button.view [ Button.primary, Button.id "new-slo", Button.onClick New, Button.settings ctx.settings ] (Copy.newSlo l) ]

                 else
                    []
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ SegmentedControl.view
                [ SegmentedControl.id "slo-sli"
                , SegmentedControl.label (Copy.filterSli l)
                , SegmentedControl.labelHidden
                , SegmentedControl.options
                    [ SegmentedControl.option "" (Copy.pick l "All" "Alle")
                    , SegmentedControl.option "availability" (Copy.availability l)
                    , SegmentedControl.option "latency" (Copy.latency l)
                    ]
                , SegmentedControl.selected (sliOf model)
                , SegmentedControl.onChange SetSli
                , SegmentedControl.settings ctx.settings
                ]
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel .name
                , Table.ariaLabel (Copy.slosAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.pick l "Search SLOs" "Søk i tjenestemål")
                , Table.columnChooser
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = [ Overlay.map FormMsg (SloForm.view ctx model.form) ]
    }
