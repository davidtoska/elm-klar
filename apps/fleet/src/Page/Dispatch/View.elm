module Page.Dispatch.View exposing (overlays, view)

{-| The dispatch board as the person sees it: the header with the day and depot, the two boards in
tabs, the route drawer and the context menu of the cards.
-}

import Api.Board as Board
import Context exposing (Context)
import Copy.Dispatch as Words
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Kanban as Kanban
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Page.Dispatch.Cards as Cards
import Page.Dispatch.Columns as Columns
import Page.Dispatch.Lane as Lane
import Page.Dispatch.Types exposing (Model, Msg(..), Section(..), dispatchPath, editsDepot, shiftDay)
import Ui
import Ui.DayControls as DayControls


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        word =
            Words.word ctx.locale

        route =
            model.opened |> Maybe.andThen (\id -> Remote.toMaybe model.data |> Maybe.andThen (\data -> Columns.routeOf data id))
    in
    [ Drawer.view DrawerMsg
        [ Drawer.subtitle (Maybe.map (\r -> Maybe.withDefault (word "noDriver") r.driverName) route |> Maybe.withDefault "")
        , Drawer.footer [ Button.view [ Button.secondary, Button.id "dispatch-drawer-close", Button.onClick CloseDrawer, Button.settings ctx.settings ] (word "close") ]
        , Drawer.settings ctx.settings
        ]
        model.drawer
        (Maybe.map .code route |> Maybe.withDefault (word "title"))
        (case route of
            Just r ->
                [ Layout.stack [ Layout.gap 3 ]
                    [ Cards.summary ctx r
                    , Layout.stack [ Layout.gap 2 ]
                        [ Ui.link ctx.settings ("/routes/" ++ String.fromInt r.id) (word "open")
                        , Ui.link ctx.settings ("/routes/" ++ String.fromInt r.id ++ "/sequence") (word "sequence")
                        , Ui.link ctx.settings ("/print/run-sheet/" ++ String.fromInt r.id) (word "print")
                        ]
                    ]
                ]

            Nothing ->
                []
        )
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    ]


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        depot =
            case Select.value model.depot of
                Just d ->
                    Just d

                Nothing ->
                    model.wanted

        mine =
            editsDepot model.depotIds depot

        canDispatch =
            List.member "route.dispatch" permissions && mine

        canPlan =
            List.member "route.plan" permissions && mine

        link day label =
            Ui.link ctx.settings (dispatchPath day depot) label

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.alignCenter, Layout.wrap ]
            [ Text.title (word "title" ++ " · " ++ Ui.dateText ctx.settings model.date)
            , Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ link (shiftDay -1 model.date) (Words.word ctx.locale "previous")
                , link (Date.toIso today) (Words.word ctx.locale "today")
                , link (shiftDay 1 model.date) (Words.word ctx.locale "next")
                , Html.map ControlsMsg (DayControls.view ctx model.controls)
                ]
            ]
        , depotSelect ctx model
        , if canDispatch then
            Text.caption (word "helpA")

          else
            Alert.view [ Alert.tone Theme.Info, Alert.settings ctx.settings ] (word "readOnly")
        , problem ctx (Lane.problemText ctx.locale model.routes)
        , problem ctx (Lane.problemText ctx.locale model.orders)
        , Html.div [] (RemoteView.view [ RemoteView.id "dispatch-load", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.data (\data -> [ boards ctx canDispatch canPlan model data ]))
        , ContextMenu.view MenuMsg
            [ ContextMenu.ariaLabel (word "menu"), ContextMenu.settings ctx.settings ]
            (menuItems ctx canPlan)
            model.menu
        ]


problem : Context -> Maybe String -> Html Msg
problem ctx text =
    case text of
        Just t ->
            Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings ctx.settings ] (Words.word ctx.locale "problem" ++ ": " ++ t)

        Nothing ->
            Html.text ""


depotSelect : Context -> Model -> Html Msg
depotSelect ctx model =
    Select.view DepotMsg
        [ Select.label (Words.word ctx.locale "depot")
        , Select.options (Remote.toMaybe model.depots |> Maybe.withDefault [] |> List.map (\d -> Select.option d.id d.name))
        , Select.settings ctx.settings
        ]
        model.depot


menuItems : Context -> Bool -> Int -> List (Menu.Item Msg)
menuItems ctx canPlan id =
    let
        word =
            Words.word ctx.locale

        path =
            "/routes/" ++ String.fromInt id
    in
    List.concat
        [ [ Menu.item (word "openMenu") (OpenCard id) |> Menu.withIcon Icon.externalLink ]
        , if canPlan then
            [ Menu.item (word "sequence") (GoTo (path ++ "/sequence")) |> Menu.withIcon Icon.edit ]

          else
            []
        , [ Menu.item (word "print") (GoTo ("/print/run-sheet/" ++ String.fromInt id)) |> Menu.withIcon Icon.print ]
        ]


boards : Context -> Bool -> Bool -> Model -> Board.Data -> Html Msg
boards ctx canDispatch canPlan model data =
    let
        word =
            Words.word ctx.locale
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (word "title")
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab RoutesTab (word "boardA") |> Tabs.withPanel (\() -> routesBoard ctx canDispatch model data)
            , Tabs.tab OrdersTab (word "boardB")
                |> Tabs.withCount (List.length data.unassigned)
                |> Tabs.withPanel (\() -> ordersBoard ctx canPlan model data)
            ]
        ]
        model.tabs


routesBoard : Context -> Bool -> Model -> Board.Data -> Html Msg
routesBoard ctx canDispatch model data =
    let
        validate change =
            let
                code =
                    List.concatMap Kanban.cards model.routes.columns
                        |> List.filter (\r -> r.id == Kanban.cardId change)
                        |> List.head
                        |> Maybe.map .code
                        |> Maybe.withDefault ""

                from =
                    Kanban.source change

                to =
                    Kanban.target change
            in
            if from /= to && Columns.allowed from to then
                Nothing

            else
                Just (Words.refusedMove ctx.locale code from to)
    in
    Kanban.view RoutesBoard
        [ Kanban.onOpen OpenCard
        , Kanban.disabled (not canDispatch)
        , Kanban.headingLevel 3
        , Kanban.saves (Lane.saves model.routes)
        , Kanban.onRetrySave RetryRoute
        , Kanban.validateMove Columns.columnIds validate
        , Kanban.onRetry Reload
        , Kanban.settings ctx.settings
        ]
        { label = Words.word ctx.locale "boardA" ++ " · " ++ data.depotName
        , columns = Remote.Loaded model.routes.columns
        , columnIds = Columns.columnIds
        , cardIds = Ids.int
        , cardId = .id
        , title = .code
        , content = Cards.routeContent ctx MenuMsg model.menu
        }
        model.routes.state


ordersBoard : Context -> Bool -> Model -> Board.Data -> Html Msg
ordersBoard ctx canPlan model data =
    Layout.stack [ Layout.gap 2 ]
        [ Text.caption (Words.word ctx.locale "helpB")
        , Kanban.view OrdersBoard
            [ Kanban.onOpen OpenOrder
            , Kanban.disabled (not canPlan)
            , Kanban.headingLevel 3
            , Kanban.saves (Lane.saves model.orders)
            , Kanban.onRetrySave RetryOrder
            , Kanban.validateMove Columns.columnIds
                (\change ->
                    if Kanban.source change == Kanban.target change then
                        Just (Words.word ctx.locale "keepsPlace")

                    else
                        Nothing
                )
            , Kanban.onRetry Reload
            , Kanban.settings ctx.settings
            ]
            { label = Words.word ctx.locale "boardB" ++ " · " ++ data.depotName
            , columns = Remote.Loaded model.orders.columns
            , columnIds = Columns.columnIds
            , cardIds = Ids.int
            , cardId = .id
            , title = .number
            , content = Cards.orderContent ctx
            }
            model.orders.state
        ]
