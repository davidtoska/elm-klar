module Page.PrintIncident exposing (Model, Msg, init, update, view)

{-| `/print/incident/:number` (COMMON 1.19): the incident as a document. No shell, light mode, the number and the
title, the four times, the services and the whole timeline as a table. Its own button calls the `printPage` port.
-}

import Api
import Api.Incidents as Incidents exposing (Detail, Event)
import Context exposing (Context, Out(..))
import Copy.Incidents as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Ui


type alias Model =
    { number : Int
    , detail : Remote Detail
    , events : Remote (List Event)
    }


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | GotEvents (Result Remote.Problem Incidents.EventsPage)
    | Retry
    | PrintClicked


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx number =
    ( { number = number, detail = Remote.Loading, events = Remote.Loading }, load ctx number Nothing, [] )


load : Context -> Int -> Maybe Int -> Cmd Msg
load ctx number before =
    let
        l =
            Settings.locale ctx.settings
    in
    Cmd.batch
        [ if before == Nothing then
            Api.get l ("/incidents/" ++ String.fromInt number) Incidents.detailDecoder GotDetail

          else
            Cmd.none
        , Api.get l (Incidents.eventsPath number before) Incidents.eventsDecoder GotEvents
        ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotDetail (Ok detail) ->
            ( { model | detail = Remote.Loaded detail }, Cmd.none, [] )

        GotDetail (Err failure) ->
            ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, onSession failure )

        GotEvents (Ok page) ->
            -- the pages are asked for one after the other until the oldest event is in
            let
                all =
                    Remote.withDefault [] model.events |> (\old -> old ++ page.items)
            in
            ( { model | events = Remote.Loaded all }
            , case page.nextBefore of
                Just id ->
                    load ctx model.number (Just id)

                Nothing ->
                    Cmd.none
            , []
            )

        GotEvents (Err failure) ->
            ( { model | events = Remote.settle model.events (Err failure) }, Cmd.none, onSession failure )

        Retry ->
            ( { model | detail = Remote.Loading, events = Remote.Loading }, load ctx model.number Nothing, [] )

        PrintClicked ->
            ( model, Cmd.none, [ PrintPage ] )


onSession : Remote.Problem -> List Out
onSession failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.container [ Layout.gap 4, Layout.padding 4 ]
        [ Html.div [ Attr.class "print-hide" ]
            [ Button.view [ Button.primary, Button.id "print-now", Button.onClick PrintClicked, Button.settings ctx.settings ] (Copy.print l) ]
        , Html.h1 [] [ Html.text (Copy.label model.number ++ (Remote.toMaybe model.detail |> Maybe.map (\d -> " " ++ d.row.title) |> Maybe.withDefault "")) ]
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "print-incident", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (\d -> [ facts ctx d, timeline ctx model ])
            )
        ]


facts : Context -> Detail -> Html msg
facts ctx d =
    let
        l =
            Settings.locale ctx.settings

        at =
            Maybe.map (Ui.timeText ctx.settings) >> Maybe.withDefault (Copy.none l)
    in
    DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (Copy.severityColumn l) (Copy.severityName l d.row.severity)
        , DescriptionList.text (Copy.statusColumn l) (Copy.statusName l d.row.status)
        , DescriptionList.text (Copy.openedColumn l) (Ui.timeText ctx.settings d.row.openedAt)
        , DescriptionList.text (Copy.ackedColumn l) (at d.row.ackedAt)
        , DescriptionList.text (Copy.mitigatedColumn l) (at d.row.mitigatedAt)
        , DescriptionList.text (Copy.resolvedColumn l) (at d.row.resolvedAt)
        , DescriptionList.text (Copy.servicesHeading l) (String.join ", " (List.map .name d.services))
        , DescriptionList.text (Copy.commanderColumn l) (Maybe.map .name d.row.commander |> Maybe.withDefault (Copy.none l))
        ]


timeline : Context -> Model -> Html msg
timeline ctx model =
    let
        l =
            Settings.locale ctx.settings

        row e =
            Html.tr [ Attr.class "print-row" ]
                [ Html.td [] [ Html.text (Ui.timeText ctx.settings e.at) ]
                , Html.td [] [ Html.text (Copy.kindName l e.kind) ]
                , Html.td [] [ Html.text (Maybe.map .name e.actor |> Maybe.withDefault "") ]
                , Html.td [] [ Html.text (Ui.eventText e) ]
                ]
    in
    Layout.stack [ Layout.gap 2 ]
        [ Html.h2 [ Attr.class "print-section" ] [ Html.text (Copy.timelineHeading l) ]
        , case model.events of
            Remote.Loaded events ->
                Html.table [ Attr.id "print-timeline", Attr.attribute "aria-label" (Copy.timelineHeading l), Attr.style "width" "100%", Attr.style "border-collapse" "collapse" ]
                    [ Html.thead [] [ Html.tr [] (List.map (\t -> Html.th [ Attr.style "text-align" "left" ] [ Html.text t ]) [ Copy.timeColumn l, Copy.kindColumn l, Copy.whoColumn l, Copy.textColumn l ]) ]
                    , Html.tbody [] (List.map row (List.reverse events))
                    ]

            _ ->
                Text.muted (Copy.loadingEvents l)
        ]
