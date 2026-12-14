module Page.Order exposing (Model, Msg, failure, init, update, view)

{-| One order: its facts, its stop on a route, its exceptions and its proof of delivery.
-}

import Api exposing (Failure, OrderDetail)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ui exposing (Ctx)


type alias Model =
    { id : Int
    , detail : Remote OrderDetail
    }


type Msg
    = Got Int (Result Failure OrderDetail)
    | Reload


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id, detail = Remote.Loading }, load id )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/orders/" ++ String.fromInt id) Api.orderDetailDecoder (Got id)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none )

            else
                ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )


{-| The failure of a reply, so that Main can end the session on a 401.
-}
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

        maybeOrder =
            Remote.toMaybe model.detail |> Maybe.map .order

        editable =
            Ui.staff ctx
                && (case maybeOrder of
                        Just order ->
                            order.status == "new" || order.status == "planned"

                        Nothing ->
                            False
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title (maybeOrder |> Maybe.map .number |> Maybe.withDefault (t OrderTitle))
             , PageHeader.backLink { href = "/orders", label = t BackToOrders }
             , PageHeader.actions
                (Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh)
                    :: (if editable then
                            [ Button.view [ Button.primary, Button.icon Icon.edit, Button.href (Link.internal ("/orders/" ++ String.fromInt model.id ++ "/edit")), Button.settings s ] (t Edit) ]

                        else
                            []
                       )
                )
             ]
                ++ (case maybeOrder of
                        Just order ->
                            [ PageHeader.badges
                                [ Badge.status (Ui.orderTone order.status) (Copy.status (Settings.locale s) order.status)
                                , Badge.status (Ui.priorityTone order.priority) (Copy.priority (Settings.locale s) order.priority)
                                ]
                            ]

                        Nothing ->
                            []
                   )
            )
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "order-detail", RemoteView.onRetry Reload, RemoteView.settings s ]
                model.detail
                (\detail -> sections ctx detail)
            )
        ]


sections : Ctx -> OrderDetail -> List (Html Msg)
sections ctx detail =
    let
        s =
            ctx.settings

        locale =
            Settings.locale s

        t =
            Ui.t s

        order =
            detail.order
    in
    [ Card.view [ Card.title (t Delivery), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings s ]
            [ DescriptionList.text (t Customer) order.customer
            , DescriptionList.text (t Address) (order.address ++ ", " ++ order.city)
            , DescriptionList.text (t Depot) order.depotName
            , DescriptionList.text (t Window) (Ui.windowText s order.windowStart order.windowEnd)
            , DescriptionList.text (t Weight) (Ui.kg s order.weightKg)
            , DescriptionList.html (t RouteLabel)
                (case ( order.routeId, order.routeCode ) of
                    ( Just id, Just code ) ->
                        Ui.link s ("/routes/" ++ String.fromInt id) code

                    _ ->
                        Text.muted (t NotOnRoute)
                )
            , DescriptionList.text (t Created) (Ui.dateTimeText s order.createdAt)
            , DescriptionList.text (t Updated) (Ui.dateTimeText s order.updatedAt)
            ]
        ]
    , Card.view [ Card.title (t StopTitle), Card.headingLevel 2 ]
        [ case detail.stop of
            Nothing ->
                EmptyState.view [ EmptyState.title (t NoStop), EmptyState.description (t NoStopHint), EmptyState.settings s ]

            Just stop ->
                DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings s ]
                    [ DescriptionList.text (t Sequence) (String.fromInt stop.seq)
                    , DescriptionList.html (t Status) (Badge.status (stopTone stop.status) (Copy.status locale stop.status))
                    , DescriptionList.text (t CompletedAt) (stop.completedAt |> Maybe.map (Ui.dateTimeText s) |> Maybe.withDefault "–")
                    , DescriptionList.text (t OnTime)
                        (case stop.onTime of
                            Just True ->
                                t Yes

                            Just False ->
                                t No

                            Nothing ->
                                "–"
                        )
                    , DescriptionList.maybe (t Note)
                        (if String.isEmpty stop.note then
                            Nothing

                         else
                            Just stop.note
                        )
                    ]
        ]
    , Card.view [ Card.title (t ExceptionsTitle), Card.headingLevel 2 ]
        [ if List.isEmpty detail.exceptions then
            EmptyState.view [ EmptyState.title (t NoExceptions), EmptyState.settings s ]

          else
            Timeline.view [ Timeline.settings s, Timeline.ariaLabel (t ExceptionsTitle), Timeline.headingLevel 3, Timeline.ungrouped ]
                (List.map
                    (\e ->
                        Timeline.event (String.fromInt e.id) (Ui.posixOr e.createdAt) (Copy.status locale e.kind ++ " · " ++ Copy.status locale e.status)
                            |> Timeline.withTone (Ui.exceptionTone e.status)
                            |> Timeline.withAuthor e.reportedBy
                            |> Timeline.withDescription
                                (if String.isEmpty e.resolution then
                                    e.note

                                 else
                                    e.note ++ " — " ++ e.resolution
                                )
                    )
                    detail.exceptions
                )
        ]
    , Card.view [ Card.title (t ProofTitle), Card.headingLevel 2 ]
        [ if List.isEmpty detail.files then
            EmptyState.view [ EmptyState.title (t NoProof), EmptyState.settings s ]

          else
            Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\file ->
                        Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                            [ Text.strong file.filename
                            , Text.muted (Format.bytes locale file.size ++ " · " ++ file.uploadedBy ++ " · " ++ Ui.dateTimeText s file.createdAt)
                            , Button.view
                                [ Button.secondary
                                , Button.small
                                , Button.icon Icon.download
                                , Button.href (Link.internal ("/api/files/" ++ String.fromInt file.id))
                                , Button.newTab
                                , Button.settings s
                                ]
                                (t Download)
                            ]
                    )
                    detail.files
                )
        ]
    ]


stopTone : String -> Theme.Tone
stopTone status =
    case status of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        _ ->
            Theme.Neutral
