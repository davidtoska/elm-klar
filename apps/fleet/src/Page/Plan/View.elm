module Page.Plan.View exposing (overlays, view)

{-| The day plan as the person sees it: the header, the cards with their chart, the pool.
-}

import Context exposing (Context)
import Copy.Plan as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Toast as Toast
import Page.Plan.Cards as Cards
import Page.Plan.Types exposing (Day, Model, Msg(..), currentDepot, editsDepot, planPath, shiftDay)
import Ui
import Ui.DayControls as DayControls
import Ui.MoveStops as MoveStops
import Ui.NewRoute as NewRoute


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        orders =
            Remote.toMaybe model.day |> Maybe.map .total |> Maybe.withDefault 0

        drafts =
            Remote.toMaybe model.day |> Maybe.map (.routes >> List.filter (\route -> route.status == "draft") >> List.length) |> Maybe.withDefault 0

        depotName =
            Remote.toMaybe model.depots
                |> Maybe.withDefault []
                |> List.filter (\d -> Just d.id == currentDepot model)
                |> List.head
                |> Maybe.map .name
                |> Maybe.withDefault ""

        word =
            Words.word ctx.locale
    in
    [ ConfirmDialog.view BuildMsg
        [ ConfirmDialog.message (Words.buildMessage ctx.locale (Ui.dateText ctx.settings model.date) orders)
        , ConfirmDialog.consequences (Words.buildConsequences ctx.locale)
        , ConfirmDialog.confirmLabel (word "buildConfirm")
        , ConfirmDialog.onConfirm RunBuild
        , ConfirmDialog.onCancel CancelDialogs
        , ConfirmDialog.settings ctx.settings
        ]
        model.build
        (word "build")
    , ConfirmDialog.view PublishMsg
        [ ConfirmDialog.message (Words.publishMessage ctx.locale { day = Ui.dateText ctx.settings model.date, depot = depotName, drafts = drafts })
        , ConfirmDialog.consequences (Words.publishConsequences ctx.locale)
        , ConfirmDialog.confirmLabel (word "publishConfirm")
        , ConfirmDialog.onConfirm RunPublish
        , ConfirmDialog.onCancel CancelDialogs
        , ConfirmDialog.settings ctx.settings
        ]
        model.publish
        (word "publish")
    , Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts
    , MoveStops.overlay ctx { toMsg = MoveMsg, onCancel = MoveCancel } model.move
    , NewRoute.overlay ctx
        { toMsg = NewRouteMsg
        , onCancel = NewRouteCancel
        , vehicles = Remote.toMaybe model.day |> Maybe.map .vehicles |> Maybe.withDefault []
        , drivers = Remote.toMaybe model.day |> Maybe.map .drivers |> Maybe.withDefault []
        }
        model.newRoute
    ]


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        depot =
            currentDepot model

        canPlan =
            List.member "route.plan" permissions && editsDepot model depot

        link day label =
            Ui.link ctx.settings (planPath day depot) label

        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        shift n =
            shiftDay n model.date
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.alignCenter, Layout.wrap ]
            [ Text.title (word "title" ++ " · " ++ Ui.dateText ctx.settings model.date)
            , Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ link (shift -1) (word "previous")
                , link (Date.toIso today) (word "today")
                , link (shift 1) (word "next")
                , Html.map ControlsMsg (DayControls.view ctx model.controls)
                ]
            ]
        , Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            (List.concat
                [ [ depotSelect ctx model ]
                , if canPlan then
                    [ Button.view [ Button.primary, Button.id "plan-build", Button.icon Icon.plus, Button.onClick AskBuild, Button.settings ctx.settings ] (word "build")
                    , Button.view [ Button.secondary, Button.id "plan-new-route", Button.onClick OpenNewRoute, Button.settings ctx.settings ] (word "newRoute")
                    , Button.view [ Button.secondary, Button.id "plan-publish", Button.onClick AskPublish, Button.settings ctx.settings ] (word "publish")
                    ]

                  else
                    []
                , [ Ui.link ctx.settings ("/print/run-sheets/" ++ model.date ++ "/" ++ String.fromInt (Maybe.withDefault 0 depot)) (word "printAll") ]
                ]
            )
        , Text.caption (word "keysHint")
        , if List.member "route.plan" permissions && not canPlan && depot /= Nothing then
            Text.muted (word "readOnly")

          else
            Html.text ""
        , case model.failed of
            Just f ->
                Ui.failureAlert ctx.settings f

            Nothing ->
                Html.text ""
        , Cards.outcomeView ctx Dismiss model.outcome
        , Html.div [] (RemoteView.view [ RemoteView.id "plan-load", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.day (\day -> dayBody ctx canPlan model day))
        ]


depotSelect : Context -> Model -> Html Msg
depotSelect ctx model =
    Select.view DepotMsg
        [ Select.label (Words.word ctx.locale "depot")
        , Select.options (Remote.toMaybe model.depots |> Maybe.withDefault [] |> List.map (\d -> Select.option d.id d.name))
        , Select.settings ctx.settings
        ]
        model.depot


dayBody : Context -> Bool -> Model -> Day -> List (Html Msg)
dayBody ctx canPlan model day =
    let
        word =
            Words.word ctx.locale

        mine =
            canPlan && not (List.any (\r -> r.status == "x") day.routes)
    in
    [ Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4 ]
        [ Layout.stack [ Layout.gap 3 ]
            (Text.heading (word "routes")
                :: (if List.isEmpty day.routes then
                        [ Text.muted (word "noRoutes") ]

                    else
                        Cards.minutesChart ctx day.routes :: List.map (Cards.card ctx mine MoveClick) day.routes
                   )
            )
        , Layout.stack [ Layout.gap 3 ]
            [ Text.heading (word "pool" ++ " (" ++ String.fromInt day.total ++ ")")
            , if canPlan then
                addBar ctx model day

              else
                Html.text ""
            , poolTable ctx model day
            ]
        ]
    ]


addBar : Context -> Model -> Day -> Html Msg
addBar ctx model day =
    let
        word =
            Words.word ctx.locale

        drafts =
            List.filter (\r -> r.status == "draft" || r.status == "published") day.routes

        selected =
            List.length (Table.selectedIds Ids.int model.pool)
    in
    if List.isEmpty drafts then
        Html.text ""

    else
        Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
            [ Select.view TargetMsg
                [ Select.label (word "addTo")
                , Select.options (List.map (\r -> Select.option r.id r.code) drafts)
                , Select.placeholder (word "chooseRoute")
                , Select.settings ctx.settings
                ]
                model.target
            , Button.view
                [ Button.primary
                , Button.id "plan-add-selected"
                , Button.onClick AddSelected
                , Button.ariaDisabled (selected == 0 || Select.value model.target == Nothing || model.busy)
                , Button.settings ctx.settings
                ]
                (word "addSelected" ++ " (" ++ String.fromInt selected ++ ")")
            ]


poolTable : Context -> Model -> Day -> Html Msg
poolTable ctx model day =
    let
        word =
            Words.word ctx.locale
    in
    Table.view PoolMsg
        [ Table.remote (Remote.Loaded day.unplanned)
        , Table.rowId Ids.int .id
        , Table.rowLabel .number
        , Table.columns
            [ Table.text (Table.columnId "order") (word "colOrder") .number [ Table.width 95 ]
            , Table.text (Table.columnId "customer") (word "colCustomer") .customer [ Table.minWidth 100 ]
            , Table.text (Table.columnId "window") (word "colWindow") (\o -> Ui.windowMinutes o.windowFromMin o.windowToMin) [ Table.width 115 ]
            , Table.int (Table.columnId "weight") (word "colWeight") (.weightG >> Ui.kilos) [ Table.width 105, Table.alignRight, Table.footerSum ]
            , Table.text (Table.columnId "city") (word "colCity") .city [ Table.minWidth 100 ]
            ]
        , Table.selectable
        , Table.ariaLabel (word "pool")
        , Table.emptyState [ EmptyState.title (word "poolEmpty") ]
        , Table.settings ctx.settings
        ]
        model.pool
