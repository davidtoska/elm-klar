module Page.Driver exposing (Model, Msg, failure, init, update, view)

{-| One driver: contact facts and the latest routes with their progress.
-}

import Api exposing (DriverDetail, Failure)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Table as Table
import Ui exposing (Ctx)


type alias Model =
    { id : Int
    , detail : Remote DriverDetail
    , routes : Table.State Int
    }


type Msg
    = Got Int (Result Failure DriverDetail)
    | Reload
    | RoutesTable Table.Msg
    | OpenRoute Int


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id, detail = Remote.Loading, routes = Table.init "driver-routes" }, load id )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/drivers/" ++ String.fromInt id) Api.driverDetailDecoder (Got id)


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        RoutesTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.routes
            in
            ( { model | routes = table }, Cmd.map RoutesTable cmd )

        OpenRoute id ->
            ( model, Nav.pushUrl ctx.navKey ("/routes/" ++ String.fromInt id) )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        _ ->
            Nothing


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s

        locale =
            Settings.locale s

        maybeDriver =
            Remote.toMaybe model.detail |> Maybe.map .driver
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title (maybeDriver |> Maybe.map .name |> Maybe.withDefault (t DriverTitle))
             , PageHeader.backLink { href = "/drivers", label = t BackToDrivers }
             , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh) ]
             ]
                ++ (case maybeDriver of
                        Just d ->
                            [ PageHeader.badges
                                [ Badge.status (Ui.driverTone d.active)
                                    (if d.active then
                                        t Active

                                     else
                                        t Inactive
                                    )
                                ]
                            ]

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "driver-detail", RemoteView.onRetry Reload, RemoteView.settings s ]
                model.detail
                (\detail ->
                    [ Card.view [ Card.title (t DriverTitle), Card.headingLevel 2 ]
                        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings s ]
                            [ DescriptionList.text (t Depot) detail.driver.depotName
                            , DescriptionList.text (t Licence) detail.driver.licence
                            , DescriptionList.text (t Phone) detail.driver.phone
                            ]
                        ]
                    , Card.view [ Card.title (t RecentRoutes), Card.headingLevel 2 ]
                        [ Table.view RoutesTable
                            [ Table.rowId Ids.int .id
                            , Table.rowLabel .code
                            , Table.remote (Remote.map .routes model.detail)
                            , Table.columns
                                [ Table.text (Table.columnId "code") (t Number) .code []
                                , Table.maybeDate (Table.columnId "day") (t PlannedOn) (\r -> Date.fromIso r.plannedOn) []
                                , Table.text (Table.columnId "plate") (t VehicleLabel) .plate []
                                , Table.status (Table.columnId "status") (t Status) (\r -> ( Ui.routeTone r.status, Copy.status locale r.status )) []
                                , Table.progress (Table.columnId "progress")
                                    (t Progress)
                                    (\r ->
                                        if r.stops > 0 then
                                            toFloat r.doneStops * 100 / toFloat r.stops

                                        else
                                            0
                                    )
                                    []
                                ]
                            , Table.onRowClick (\r -> OpenRoute r.id)
                            , Table.ariaLabel (t RecentRoutes)
                            , Table.settings s
                            , Table.onRetry Reload
                            , Table.emptyState [ EmptyState.title (t NoRoutes) ]
                            ]
                            model.routes
                        ]
                    ]
                )
            )
        ]
