module Page.Order.Panels exposing (attempts, exceptions, history, messages, overview, proof, tracking)

{-| The panels of the order page's tabs: what an order holds, drawn read-only. The page keeps
the tabs, the actions and the dialogs.
-}

import Api.Orders as Orders exposing (Detail)
import Context exposing (Context)
import Copy
import Copy.Driver as DriverWords
import Copy.Exceptions as ExceptionWords
import Copy.OrderPage as Words
import Copy.Standing as StandingWords
import Copy.Trail as Trail
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Ui
import Ui.Detail as Detail


overview : Context -> Detail -> Html msg
overview ctx detail =
    let
        fact name =
            Words.fact ctx.locale name

        settings =
            ctx.settings

        list items =
            DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ] items

        kgText grams =
            Format.decimal ctx.locale 1 (toFloat grams / 1000) ++ " kg"

        requirements =
            List.concat
                [ flag detail.cooled (fact "cooled")
                , flag detail.needsTailLift (fact "tailLift")
                , flag detail.podRequired (fact "pod")
                ]

        flag on label =
            if on then
                [ Badge.status Theme.Info label ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ Detail.card ctx
            (Copy.orders ctx.locale)
            [ list
                [ DescriptionList.text (fact "customer") detail.customer
                , DescriptionList.text (fact "recipient") detail.recipientName
                , DescriptionList.text (fact "phone") detail.recipientPhone
                , DescriptionList.text (fact "address") (detail.address.street ++ ", " ++ detail.address.postalCode ++ " " ++ detail.address.city)
                , DescriptionList.maybe (fact "access") (nonEmpty detail.address.accessNote)
                , DescriptionList.text (fact "service") (Words.service ctx.locale detail.service)
                , DescriptionList.text (fact "due") (Ui.dateText settings detail.dueOn)
                , DescriptionList.text (fact "window") (Ui.windowMinutes detail.windowFromMin detail.windowToMin)
                , DescriptionList.text (fact "depot") detail.depotName
                , DescriptionList.text (fact "attempts") (String.fromInt detail.attemptsMade ++ " / " ++ String.fromInt detail.maxAttempts)
                ]
            ]
        , Detail.card ctx
            (fact "weight" ++ " / " ++ fact "volume")
            [ list
                [ DescriptionList.text (fact "weight") (kgText detail.weightG)
                , DescriptionList.text (fact "volume") (Format.int ctx.locale detail.volumeL ++ " l")
                , DescriptionList.text (fact "parcels") (String.fromInt detail.parcels)
                , DescriptionList.html (fact "requirements")
                    (if List.isEmpty requirements then
                        Text.muted (Detail.none ctx)

                     else
                        Layout.row [ Layout.gap 2, Layout.wrap ] requirements
                    )
                , DescriptionList.text (fact "price") (Detail.money ctx detail.priceMinor)
                , DescriptionList.text (fact "cod")
                    (if detail.codMinor > 0 then
                        Detail.money ctx detail.codMinor

                     else
                        Detail.none ctx
                    )
                , DescriptionList.maybe (StandingWords.word ctx.locale "one") (Maybe.map (\s -> StandingWords.rule ctx.locale s.startOn s.rrule) detail.standing)
                , DescriptionList.maybe (fact "reference") (nonEmpty detail.reference)
                , DescriptionList.maybe (fact "instructions") (nonEmpty detail.instructions)
                ]
            , deliveryCodeLine ctx detail
            ]
        , Detail.card ctx
            (fact "route")
            [ list
                [ DescriptionList.html (fact "route")
                    (case ( detail.routeId, detail.routeCode ) of
                        ( Just id, Just code ) ->
                            Ui.link settings ("/routes/" ++ String.fromInt id) code

                        _ ->
                            Text.muted (Words.notOnRoute ctx.locale)
                    )
                , DescriptionList.maybe (fact "planned") (Maybe.map (Settings.dateTime settings << .plannedArrivalAt) detail.stop)
                , DescriptionList.maybe (fact "eta") (Maybe.map (Settings.dateTime settings << .etaAt) detail.stop)
                , DescriptionList.maybe (fact "delivered") (Maybe.map (Settings.dateTime settings) detail.deliveredAt)
                ]
            ]
        ]


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty (String.trim text) then
        Nothing

    else
        Just text


{-| The code is read to the recipient on the phone by a person who may write orders; everyone
else sees only that the order needs one.
-}
deliveryCodeLine : Context -> Detail -> Html msg
deliveryCodeLine ctx detail =
    case ( detail.deliveryCode, detail.codeRequired ) of
        ( Just digits, _ ) ->
            Text.strong (Words.deliveryCode ctx.locale digits)

        ( Nothing, True ) ->
            Text.strong (Words.deliveryCodeRequired ctx.locale)

        _ ->
            Layout.stack [] []


tracking : Context -> Detail -> Html msg
tracking ctx detail =
    Timeline.view
        [ Timeline.settings ctx.settings
        , Timeline.ariaLabel (Words.trackingTitle ctx.locale)
        , Timeline.headingLevel 3
        , Timeline.ungrouped
        , Timeline.id "order-tracking"
        ]
        (List.indexedMap
            (\i e ->
                Timeline.event (String.fromInt i) e.at (trackingTitle ctx detail e.kind)
                    |> Timeline.withAuthor e.actor
                    |> Timeline.withDescription (Trail.sentence ctx.locale e.detail)
                    |> Timeline.withTone (trackingTone e.kind)
            )
            detail.tracking
        )


{-| What a driver recorded is named after the service: a pickup is collected, not delivered.
-}
trackingTitle : Context -> Detail -> String -> String
trackingTitle ctx detail kind =
    if detail.service == "pickup" && List.member kind [ "delivered", "partial" ] then
        DriverWords.outcome ctx.locale detail.service kind

    else
        Words.trackingKind ctx.locale kind


trackingTone : String -> Theme.Tone
trackingTone kind =
    case kind of
        "delivered" ->
            Theme.Success

        "failed" ->
            Theme.Danger

        "held" ->
            Theme.Warning

        "cancelled" ->
            Theme.Danger

        _ ->
            Theme.Neutral


{-| The attempts table; its sort state is the page's.
-}
attempts : Context -> (Table.Msg -> msg) -> Table.State Int -> Detail -> Html msg
attempts ctx toMsg state detail =
    let
        fact name =
            Words.fact ctx.locale name
    in
    Table.view toMsg
        [ Table.remote (Remote.Loaded detail.attemptList)
        , Table.rowId Ids.int .stopId
        , Table.rowLabel (\a -> fact "attempt" ++ " " ++ String.fromInt a.attempt)
        , Table.columns
            [ Table.int (Table.columnId "attempt") (fact "attempt") .attempt []
            , Table.link (Table.columnId "route")
                (fact "route")
                { text = .routeCode, target = \a -> Link.internal ("/routes/" ++ String.fromInt a.routeId) }
                [ Table.width 125 ]
            , Table.status (Table.columnId "outcome")
                (fact "outcome")
                (\a ->
                    ( Ui.stopTone a.status
                    , if a.service == "pickup" && List.member a.status [ "delivered", "partial", "failed" ] then
                        DriverWords.outcome ctx.locale a.service a.status

                      else
                        Copy.status ctx.locale a.status
                    )
                )
                []
            , Table.text (Table.columnId "counted") (fact "counted") (DriverWords.countedParcels ctx.locale) [ Table.width 130 ]
            , Table.text (Table.columnId "reason") (fact "reason") (.failureReason >> DriverWords.failureReason ctx.locale) [ Table.minWidth 110, Table.wrap ]
            , Table.int (Table.columnId "late") (fact "late") .lateMin [ Table.alignRight ]
            , Table.text (Table.columnId "recipient") (fact "recipient") .recipient [ Table.width 100, Table.wrap ]
            , Table.text (Table.columnId "completed") (fact "completed") (\a -> a.completedAt |> Maybe.map (Settings.dateTime ctx.settings) |> Maybe.withDefault "") [ Table.width 145 ]
            ]
        , Table.ariaLabel (Words.attemptsTitle ctx.locale)
        , Table.emptyState [ EmptyState.title (Words.noAttempts ctx.locale) ]
        , Table.settings ctx.settings
        ]
        state


proof : Context -> Detail -> Html msg
proof ctx detail =
    if List.isEmpty detail.files then
        EmptyState.view [ EmptyState.title (Words.noProof ctx.locale), EmptyState.settings ctx.settings ]

    else
        Layout.stack [ Layout.gap 3 ]
            (List.map (proofFile ctx) detail.files)


proofFile : Context -> Orders.File -> Html msg
proofFile ctx file =
    Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
        [ if String.startsWith "image/" file.contentType then
            Html.img [ Attr.src file.url, Attr.alt file.filename, Attr.width 160, Attr.height 120, Attr.class "proof-picture" ] []

          else
            Icon.view Icon.file
        , Layout.stack [ Layout.gap 1 ]
            [ Text.strong file.filename
            , Text.muted (Format.bytes ctx.locale file.size ++ " · " ++ file.uploadedBy ++ " · " ++ Settings.dateTime ctx.settings file.at)
            , Link.view [ Link.settings ctx.settings ] (Link.serverFile { url = file.url, fileName = file.filename }) (Words.fact ctx.locale "download")
            ]
        ]


messages : Context -> Detail -> Html msg
messages ctx detail =
    Layout.stack [ Layout.gap 3 ]
        [ Text.heading (Words.messagesTitle ctx.locale)
        , if List.isEmpty detail.messages then
            EmptyState.view [ EmptyState.title (Words.noMessages ctx.locale), EmptyState.settings ctx.settings ]

          else
            Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\m ->
                        Layout.stack [ Layout.gap 1 ]
                            [ Text.caption (Settings.dateTime ctx.settings m.at ++ " · " ++ String.toUpper m.channel ++ " · " ++ m.recipient)
                            , Text.text m.body
                            ]
                    )
                    detail.messages
                )
        ]


exceptions : Context -> Detail -> Html msg
exceptions ctx detail =
    if List.isEmpty detail.exceptions then
        EmptyState.view [ EmptyState.title (Words.noExceptions ctx.locale), EmptyState.settings ctx.settings ]

    else
        Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (Words.exceptionsTitle ctx.locale), Timeline.headingLevel 3, Timeline.ungrouped ]
            (List.map
                (\e ->
                    Timeline.event (String.fromInt e.id) e.openedAt (e.number ++ " · " ++ Words.exceptionKind ctx.locale e.kind ++ " · " ++ Copy.status ctx.locale e.status)
                        |> Timeline.withTone (Ui.exceptionTone e.status)
                        |> Timeline.withDescription (ExceptionWords.resolutionName ctx.locale e.resolution)
                )
                detail.exceptions
            )


history : Context -> Detail -> Html msg
history ctx detail =
    if not (Context.can "audit.read" ctx) then
        Text.muted (Copy.historyHidden ctx.locale)

    else if List.isEmpty detail.trail then
        EmptyState.view [ EmptyState.title (Words.noHistory ctx.locale), EmptyState.settings ctx.settings ]

    else
        Timeline.view [ Timeline.settings ctx.settings, Timeline.ariaLabel (Words.historyTitle ctx.locale), Timeline.headingLevel 3, Timeline.ungrouped ]
            (List.indexedMap
                (\i t -> Timeline.event (String.fromInt i) t.at (Trail.sentence ctx.locale t.summary) |> Timeline.withAuthor t.userName)
                detail.trail
            )
