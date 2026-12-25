module Page.Sequence.View exposing (view)

{-| The sequence editor's page (plan screen 11): a header with undo, redo, Save and Publish; the
crew; a `Splitter` with the stops as a `Sortable` beside the feasibility panel (totals, driving
time against the limit for a regulated vehicle, the rules the draft breaks, the schematic); and
the day's unplanned orders with "Add". The state and its messages are `Page.Sequence`.
-}

import Api.Routes exposing (Crew, Day, Detail, Plan, PlanStop)
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Proposal as ProposalWords
import Copy.Routes as RouteWords
import Copy.Sequence as Words
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.History as History
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Sortable as Sortable
import Klar.Splitter as Splitter
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Sequence as Page exposing (Model, Msg(..), Status(..))
import Sequence exposing (Draft, Item)
import Ui
import Ui.Detail as Detail
import Ui.Schematic as Schematic


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        back =
            { href = "/routes/" ++ String.fromInt model.id, label = Words.word ctx.locale "back" }
    in
    case Remote.toMaybe model.route of
        Just detail ->
            Detail.frame
                { back = back
                , title = Words.title ctx.locale detail.route.code
                , badges = badges ctx model detail
                , actions = actions ctx permissions model detail
                }
                (body ctx model detail)

        Nothing ->
            Detail.frame { back = back, title = Words.word ctx.locale "sequence", badges = [], actions = [] }
                (RemoteView.view [ RemoteView.id "sequence-route", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.route (\_ -> []))


editable : Context -> Detail -> Bool
editable ctx detail =
    Context.mayChange detail.route.depotId ctx && List.member detail.route.status [ "draft", "published", "loading", "out" ]


crewEditable : Context -> Detail -> Bool
crewEditable ctx detail =
    Context.mayChange detail.route.depotId ctx && List.member detail.route.status [ "draft", "published" ]


badges : Context -> Model -> Detail -> List (Html msg)
badges ctx model detail =
    Badge.status (Ui.routeTone detail.route.status) (RouteWords.statusName ctx.locale detail.route.status)
        :: (if Page.dirty model then
                [ Badge.status Theme.Warning (Words.word ctx.locale "unsaved") ]

            else
                []
           )


hardCodes : Model -> List String
hardCodes model =
    Remote.toMaybe (Page.plan model)
        |> Maybe.map (.violations >> List.filter .hard >> List.map .code)
        |> Maybe.withDefault []
        |> List.foldr
            (\code acc ->
                if List.member code acc then
                    acc

                else
                    code :: acc
            )
            []


publishReason : Context -> List String -> Model -> Detail -> Maybe String
publishReason ctx permissions model detail =
    -- at another dispatcher's depot nothing can be changed, and the notice below the header says so
    if not (Context.mayChange detail.route.depotId ctx) then
        Nothing

    else
        Words.publishBlocked ctx.locale
            { status = detail.route.status
            , dirty = Page.dirty model
            , hard = List.map (RouteWords.violationName ctx.locale) (hardCodes model)
            , canDispatch = List.member "route.dispatch" permissions
            , crew = detail.route.driverId /= Nothing && detail.route.vehicleId /= Nothing
            }


proposeReason : Context -> Model -> Detail -> Maybe String
proposeReason ctx model detail =
    if not (Context.mayChange detail.route.depotId ctx) then
        Nothing

    else if not (editable ctx detail) then
        Just (Words.word ctx.locale "readOnly")

    else if Page.dirty model then
        Just (ProposalWords.word ctx.locale "proposeSave")

    else if List.length (List.filter (not << .recorded) (Page.draft model).items) < 2 then
        Just (ProposalWords.word ctx.locale "proposeFew")

    else
        Nothing


actions : Context -> List String -> Model -> Detail -> List (Html Msg)
actions ctx permissions model detail =
    let
        reason =
            publishReason ctx permissions model detail

        elsewhere =
            not (Context.mayChange detail.route.depotId ctx)
    in
    [ History.controls [ History.settings ctx.settings, History.showShortcuts ] { onUndo = Undo, onRedo = Redo } model.history
    , Button.view
        [ Button.secondary
        , Button.id "sequence-propose"
        , Button.onClick Propose
        , Button.ariaDisabled (elsewhere || proposeReason ctx model detail /= Nothing)
        , Button.title (Maybe.withDefault "" (proposeReason ctx model detail))
        , Button.settings ctx.settings
        ]
        (ProposalWords.word ctx.locale "propose")
    , Button.view
        [ Button.primary
        , Button.id "sequence-save"
        , Button.icon Icon.save
        , Button.onClick Save
        , Button.loading (model.status == Saving)
        , Button.ariaDisabled (not (Page.dirty model) || not (editable ctx detail))
        , Button.settings ctx.settings
        ]
        (Words.word ctx.locale "save")
    , if detail.route.status == "draft" then
        Layout.stack [ Layout.gap 1 ]
            [ Button.view
                [ Button.secondary
                , Button.id "sequence-publish"
                , Button.onClick Publish
                , Button.loading (model.status == Publishing)
                , Button.ariaDisabled (elsewhere || reason /= Nothing)
                , Button.title (Maybe.withDefault "" reason)
                , Button.settings ctx.settings
                ]
                (Words.word ctx.locale "publish")
            , case reason of
                Just text ->
                    Html.p [ Attr.id "publish-reason" ] [ Text.muted text ]

                Nothing ->
                    Html.text ""
            ]

      else
        Html.text ""
    ]


body : Context -> Model -> Detail -> List (Html Msg)
body ctx model detail =
    let
        draft =
            Page.draft model
    in
    [ statusAlert ctx model
    , if editable ctx detail then
        Html.text ""

      else if not (Context.mayChange detail.route.depotId ctx) then
        Ui.otherDepot ctx detail.route.depotName

      else
        Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.settings ctx.settings ] (Words.word ctx.locale "readOnly")
    , crew ctx model detail draft
    , Splitter.view SplitMsg
        [ Splitter.height 620, Splitter.stackBelow 700, Splitter.settings ctx.settings ]
        model.split
        [ Splitter.pane (Words.word ctx.locale "stops") (stops ctx model detail draft) |> Splitter.minPixels 320
        , Splitter.pane (Words.word ctx.locale "feasibility") (feasibility ctx model draft) |> Splitter.minPixels 280
        ]
    , Detail.card ctx (Words.word ctx.locale "pool") [ pool ctx model detail ]
    ]


statusAlert : Context -> Model -> Html Msg
statusAlert ctx model =
    case model.status of
        Conflict ->
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.title (Words.word ctx.locale "conflictTitle")
                , Alert.actions
                    [ Button.view [ Button.secondary, Button.small, Button.id "sequence-theirs", Button.onClick LoadTheirs, Button.settings ctx.settings ] (Words.word ctx.locale "loadTheirs")
                    , Button.view [ Button.primary, Button.small, Button.id "sequence-mine", Button.onClick SaveOver, Button.settings ctx.settings ] (Words.word ctx.locale "saveMine")
                    ]
                , Alert.settings ctx.settings
                ]
                (Words.word ctx.locale "conflictTitle")

        Failed f ->
            Alert.view [ Alert.tone Theme.Danger, Alert.title (Words.word ctx.locale "saveFailed"), Alert.settings ctx.settings ] (Failure.text ctx.locale f)

        PublishFailed f ->
            Alert.view [ Alert.tone Theme.Danger, Alert.title (Words.word ctx.locale "publishFailed"), Alert.settings ctx.settings ] (Failure.text ctx.locale f)

        _ ->
            Html.text ""


crew : Context -> Model -> Detail -> Draft -> Html Msg
crew ctx model detail draft =
    let
        day =
            Remote.toMaybe model.day

        weight =
            Sequence.weightG draft

        options list =
            list
                |> List.sortBy (Sequence.crewRank detail.route.code weight)
                |> List.map
                    (\c ->
                        let
                            rank =
                                Sequence.crewRank detail.route.code weight c

                            meta =
                                Words.crewMeta ctx.locale
                                    { reason = c.reason
                                    , route = c.route
                                    , capacityG = c.capacityG
                                    , cooled = c.cooled
                                    , tailLift = c.tailLift
                                    , tooSmall = rank == 1
                                    }

                            option =
                                Select.option c.id c.name
                                    |> (if String.isEmpty meta then
                                            identity

                                        else
                                            Select.withMeta meta
                                       )
                        in
                        if rank == 2 then
                            Select.disabledOption option

                        else
                            option
                    )

        select toMsg label state list =
            Select.view toMsg
                [ Select.label label
                , Select.options (options list)
                , Select.clearable
                , Select.placeholder (Words.word ctx.locale "none")
                , Select.disabled (not (crewEditable ctx detail))
                , Select.settings ctx.settings
                ]
                state
    in
    Layout.row [ Layout.gap 4, Layout.wrap ]
        [ Layout.stack [ Layout.width 300 ] [ select DriverMsg (Words.word ctx.locale "driver") model.driver (Maybe.map .drivers day |> Maybe.withDefault []) ]
        , Layout.stack [ Layout.width 300 ] [ select VehicleMsg (Words.word ctx.locale "vehicle") model.vehicle (Maybe.map .vehicles day |> Maybe.withDefault []) ]
        ]


planStop : Model -> Int -> Maybe PlanStop
planStop model orderId =
    Remote.toMaybe (Page.plan model)
        |> Maybe.andThen (.stops >> List.filter (\s -> s.orderId == orderId) >> List.head)


stops : Context -> Model -> Detail -> Draft -> Html Msg
stops ctx model detail draft =
    Sortable.view SortableMsg
        [ Sortable.ariaLabel (Words.word ctx.locale "sequence")
        , Sortable.moveButtons
        , Sortable.disabled (not (editable ctx detail))
        , Sortable.emptyText (Words.word ctx.locale "noStops")
        , Sortable.settings ctx.settings
        ]
        model.sortable
        (List.indexedMap
            (\i item ->
                Sortable.item Ids.int item.orderId (item.number ++ " " ++ item.customer) (stopItem ctx model detail (i + 1) item)
                    |> (if item.recorded then
                            Sortable.fixed

                        else
                            identity
                       )
            )
            draft.items
        )


stopItem : Context -> Model -> Detail -> Int -> Item -> Html Msg
stopItem ctx model detail seq item =
    let
        word =
            Words.word ctx.locale

        timing =
            case planStop model item.orderId of
                Just p ->
                    [ Html.span [ Attr.attribute "data-arrival" item.number ] [ Text.text (word "arrives" ++ " " ++ Settings.time ctx.settings p.arrivalAt) ]
                    , if p.lateMin > 0 then
                        Badge.status Theme.Danger (RouteWords.durationText ctx.locale p.lateMin ++ " " ++ word "late")

                      else
                        Badge.status Theme.Success (RouteWords.durationText ctx.locale p.slackMin ++ " " ++ word "slack")
                    ]

                Nothing ->
                    [ Text.muted (word "calculating") ]
    in
    Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter, Layout.justifyBetween ]
        [ Layout.stack [ Layout.gap 1 ]
            [ Text.text (String.fromInt seq ++ ". " ++ item.number ++ " · " ++ item.customer)
            , Text.muted (item.city ++ " · " ++ Ui.windowMinutes item.windowFromMin item.windowToMin ++ " · " ++ Ui.weight ctx.settings item.weightG)
            ]
        , Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
            (timing
                ++ [ if item.recorded then
                        Badge.status Theme.Neutral (word "recorded")

                     else if editable ctx detail then
                        Button.iconOnly
                            [ Button.ghost
                            , Button.small
                            , Button.id ("remove-" ++ item.number)
                            , Button.onClick (Remove item.orderId)
                            , Button.settings ctx.settings
                            ]
                            Icon.trash
                            (word "remove" ++ " " ++ item.number)

                     else
                        Html.text ""
                   ]
            )
        ]


feasibility : Context -> Model -> Draft -> Html Msg
feasibility ctx model draft =
    Layout.stack [ Layout.gap 4, Layout.padding 2 ]
        (RemoteView.view [ RemoteView.id "sequence-plan", RemoteView.settings ctx.settings ]
            (Page.plan model)
            (\p -> planPanel ctx model draft p)
        )


planPanel : Context -> Model -> Draft -> Plan -> List (Html Msg)
planPanel ctx model draft p =
    let
        word =
            RouteWords.word ctx.locale

        tile label value =
            Stat.view [ Stat.label label, Stat.value value, Stat.settings ctx.settings ]
    in
    [ Stat.row
        [ Stat.view [ Stat.label (word "kilometres"), Stat.decimal 1 (toFloat p.kmX10 / 10), Stat.unit "km", Stat.settings ctx.settings ]
        , tile (word "tileDriving") (RouteWords.durationText ctx.locale p.driveMin)
        , tile (word "lateStops") (String.fromInt p.lateStops)
        , tile (word "returns") (Settings.time ctx.settings p.returnsAt)
        , tile (word "loadWeight") (Ui.weight ctx.settings p.peakG)
        ]
    , drivingMeter ctx model draft p
    , violationList ctx p
    , Schematic.view ctx { id = "sequence-schematic", extentKm = p.extentKm, points = p.points }
    ]


{-| Driving time against the daily limit, for a vehicle the driving rules apply to.
-}
drivingMeter : Context -> Model -> Draft -> Plan -> Html msg
drivingMeter ctx model draft p =
    case Remote.toMaybe model.day of
        Just day ->
            if List.any (\v -> Just v.id == draft.vehicle && v.regulated) day.vehicles then
                let
                    limit =
                        toFloat day.maxDailyDriveMin
                in
                Chart.meter
                    [ Chart.title (Words.word ctx.locale "driving")
                    , Chart.range 0 (limit * 1.25)
                    , Chart.unit "min"
                    , Chart.thresholds
                        [ { upTo = limit * 0.9, label = Words.word ctx.locale "normal", tone = Theme.Success }
                        , { upTo = limit, label = Words.word ctx.locale "near", tone = Theme.Warning }
                        , { upTo = limit * 1.25, label = Words.word ctx.locale "over", tone = Theme.Danger }
                        ]
                    , Chart.settings ctx.settings
                    ]
                    (toFloat p.driveMin)

            else
                Html.text ""

        Nothing ->
            Html.text ""


violationList : Context -> Plan -> Html msg
violationList ctx p =
    if List.isEmpty p.violations then
        Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.settings ctx.settings ] (Words.word ctx.locale "noViolations")

    else
        Html.div [ Attr.id "sequence-violations" ]
            [ Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\v ->
                        Alert.view
                            [ Alert.tone
                                (if v.hard then
                                    Theme.Danger

                                 else
                                    Theme.Warning
                                )
                            , Alert.polite
                            , Alert.title (RouteWords.violationTitle ctx.locale v.hard ++ " · " ++ RouteWords.violationName ctx.locale v.code)
                            , Alert.settings ctx.settings
                            ]
                            (RouteWords.violationText ctx.locale v)
                    )
                    p.violations
                )
            ]


pool : Context -> Model -> Detail -> Html Msg
pool ctx model detail =
    let
        word =
            Words.word ctx.locale

        rows =
            Remote.map (\_ -> Page.poolRows model) model.day
    in
    Table.view PoolMsg
        [ Table.remote rows
        , Table.rowId Ids.int .orderId
        , Table.rowLabel .number
        , Table.columns
            [ Table.text (Table.columnId "order") (word "colOrder") .number [ Table.width 105 ]
            , Table.text (Table.columnId "customer") (word "colCustomer") .customer [ Table.minWidth 130 ]
            , Table.text (Table.columnId "window") (word "colWindow") (\i -> Ui.windowMinutes i.windowFromMin i.windowToMin) [ Table.width 115 ]
            , Table.int (Table.columnId "weight") (word "colWeight") (.weightG >> Ui.kilos) [ Table.width 105, Table.alignRight ]
            , Table.custom (Table.columnId "add")
                (word "add")
                (\i ->
                    Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id ("add-" ++ i.number)
                        , Button.icon Icon.plus
                        , Button.onClick (Add i.orderId)
                        , Button.ariaDisabled (not (editable ctx detail))
                        , Button.ariaLabel (word "add" ++ " " ++ i.number)
                        , Button.settings ctx.settings
                        ]
                        (word "add")
                )
                []
            ]
        , Table.searchable
        , Table.ariaLabel (word "pool")
        , Table.emptyState [ EmptyState.title (word "poolEmpty") ]
        , Table.settings ctx.settings
        ]
        model.pool
