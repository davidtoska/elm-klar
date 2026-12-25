module Page.Exceptions.Facts exposing (facts, minutesLeft, rowMeta, rowSummary, rowTitle, severityTone)

{-| What the queue shows of an exception without asking anything: the row's title, summary and
clock, and the facts of the detail pane.
-}

import Api.Exceptions exposing (Detail, Row)
import Context exposing (Context)
import Copy
import Copy.Driver as DriverWords
import Copy.Exceptions as Words
import Html exposing (Html)
import Klar.DescriptionList as DescriptionList
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Theme as Theme
import Time
import Ui


rowTitle : Locale -> Row -> String
rowTitle locale row =
    Words.severity locale row.severity ++ " - " ++ Words.kind locale row.kind ++ " - " ++ subject row


subject : Row -> String
subject row =
    case ( row.orderNumber, row.routeCode ) of
        ( Just order, _ ) ->
            order

        ( Nothing, Just route ) ->
            route

        _ ->
            row.number


rowSummary : Locale -> Row -> String
rowSummary _ row =
    String.join " · " (List.filterMap identity [ row.customer, row.routeCode, Just row.depotName ])


minutesLeft : Context -> Row -> Int
minutesLeft ctx row =
    (Time.posixToMillis row.dueAt - Time.posixToMillis ctx.now) // 60000


rowMeta : Context -> Row -> List { text : String, tone : Maybe Theme.Tone }
rowMeta ctx row =
    let
        left =
            minutesLeft ctx row

        tone =
            if left < 0 then
                Just Theme.Danger

            else if left < 30 then
                Just Theme.Warning

            else
                Nothing
    in
    [ { text = Words.clock ctx.locale left, tone = tone }
    , { text = Words.status ctx.locale row.status, tone = Nothing }
    ]


severityTone : String -> Theme.Tone
severityTone severity =
    case severity of
        "high" ->
            Theme.Danger

        "medium" ->
            Theme.Warning

        _ ->
            Theme.Neutral


facts : Context -> Detail -> Html msg
facts ctx detail =
    let
        locale =
            ctx.locale

        row =
            detail.row

        orderItems =
            case detail.order of
                Just order ->
                    [ DescriptionList.html (Words.word locale "order")
                        (Link.view [ Link.id "exception-order", Link.settings ctx.settings ] (Link.internal ("/orders/" ++ orderId detail)) (order.number ++ " (" ++ Copy.status locale order.status ++ ")"))
                    , DescriptionList.text (Words.word locale "recipient") (order.customer ++ ", " ++ order.street ++ ", " ++ order.city)
                    , DescriptionList.text "" (order.recipientName ++ " " ++ order.recipientPhone ++ " · " ++ Ui.windowMinutes order.windowFromMin order.windowToMin)
                    , DescriptionList.text (Words.word locale "attempts") (String.fromInt order.attemptsMade ++ " / " ++ String.fromInt order.maxAttempts)
                    ]

                Nothing ->
                    []

        counted =
            Maybe.map (DriverWords.countedParcels locale) detail.stop |> Maybe.withDefault ""
    in
    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        (orderItems
            ++ (if String.isEmpty counted then
                    []

                else
                    [ DescriptionList.text (Words.word locale "parcels") counted ]
               )
            ++ [ DescriptionList.maybe (Words.word locale "route") row.routeCode
               , DescriptionList.text (Words.word locale "depot") row.depotName
               , DescriptionList.text (Words.word locale "assigned") (Maybe.withDefault (Words.word locale "nobody") row.assignedName)
               ]
            ++ (if row.status == "resolved" then
                    [ DescriptionList.text (Words.word locale "resolution") (Words.resolutionName locale row.resolution) ]

                else
                    []
               )
            ++ (if String.isEmpty row.note then
                    []

                else
                    [ DescriptionList.text (Words.word locale "note") row.note ]
               )
        )


orderId : Detail -> String
orderId detail =
    Maybe.map (.id >> String.fromInt) detail.order |> Maybe.withDefault ""
