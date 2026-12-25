module Page.Portal exposing (Card, Home, andMap, cardDecoder, changeFields, decoder, money, numbered, section, view)

{-| Screen 26, Portal home (H15): what waits for this customer, from `P/portal`. Offers to answer
first, then orders on their way, each a card that links to its own page. A supplier sees requests to
answer, purchases to confirm and what it delivers (H40).
-}

import Context exposing (Context)
import Copy
import Copy.Portal as P
import Copy.Status as Status
import Copy.Vendor as V
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Badge as Badge
import Klar.CardList as CardList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Route exposing (Route)
import Ui


type alias Card =
    { kind : String
    , id : String
    , number : String
    , title : String
    , status : String
    , total : Int
    , currency : String
    , date : String
    , ordered : Int
    , delivered : Int
    , quantity : Int
    , before : String
    , reason : String
    }


type alias Home =
    { customerName : String, cards : List Card }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


decoder : Decoder Home
decoder =
    D.map2 Home
        (D.field "customerName" D.string)
        (D.field "cards" (D.list cardDecoder))


cardDecoder : Decoder Card
cardDecoder =
    D.succeed Card
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "total" D.int)
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "date" D.string)
        |> andMap (D.oneOf [ D.field "ordered" D.int, D.succeed 0 ])
        |> andMap (D.oneOf [ D.field "delivered" D.int, D.succeed 0 ])
        |> andMap (D.oneOf [ D.field "quantity" D.int, D.succeed 0 ])
        |> andMap (D.oneOf [ D.field "before" D.string, D.succeed "" ])
        |> andMap (D.oneOf [ D.field "reason" D.string, D.succeed "" ])


{-| "228 000,00 NOK": minor units of the document's currency, in the person's formatting.
-}
money : Context -> String -> Int -> String
money ctx currency minor =
    let
        code =
            Money.currency currency |> Maybe.withDefault Money.nok
    in
    Money.fromMinor code minor |> Maybe.map (Money.toAmountString ctx.locale) |> Maybe.withDefault "" |> (\text -> text ++ " " ++ currency)


view : Context -> { refresh : msg } -> String -> Remote Home -> Html msg
view ctx config org home =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            (if supplier ctx then
                [ PageHeader.title (V.portal locale), PageHeader.subtitle (V.intro locale) ]

             else
                [ PageHeader.title (Copy.kind locale "portal"), PageHeader.subtitle (P.homeIntro locale) ]
            )
        , Layout.stack [] (RemoteView.view [ RemoteView.id "portal-home", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] home (body ctx org))
        ]


supplier : Context -> Bool
supplier ctx =
    ctx.user.actor.role == "supplier"


body : Context -> String -> Home -> List (Html msg)
body ctx org home =
    let
        locale =
            ctx.locale

        offers =
            List.filter (\c -> c.kind == "offer") home.cards

        orders =
            List.filter (\c -> c.kind == "order") home.cards

        changes =
            List.filter (\c -> c.kind == "change") home.cards
    in
    if List.isEmpty home.cards then
        [ EmptyState.view
            [ EmptyState.settings ctx.settings
            , EmptyState.title (P.emptyTitle locale)
            , EmptyState.description
                (if supplier ctx then
                    V.emptyHint locale

                 else
                    P.emptyHint locale
                )
            ]
        ]

    else if supplier ctx then
        let
            of_ kind =
                List.filter (\c -> c.kind == kind) home.cards
        in
        [ Text.caption home.customerName
        , section ctx org "portal-requests" (V.toAnswer locale) (of_ "request") (requestFields ctx)
        , section ctx org "portal-confirm" (V.toConfirm locale) (of_ "confirm") (purchaseFields ctx)
        , section ctx org "portal-purchases" (V.toDeliver locale) (of_ "purchase") (purchaseFields ctx)
        , section ctx org "portal-answered" (V.answered locale) (of_ "answered") (answeredFields ctx)
        ]

    else
        [ Text.caption home.customerName
        , section ctx org "portal-delivery-changes" (P.deliveryChanges locale) changes (changeFields ctx)
        , section ctx org "portal-offers" (P.offersTitle locale) offers (offerFields ctx)
        , section ctx org "portal-orders" (P.ordersTitle locale) orders (orderFields ctx)
        ]


section : Context -> String -> String -> String -> List Card -> List (CardList.Field Card msg) -> Html msg
section ctx org id title cards fields =
    if List.isEmpty cards then
        Html.text ""

    else
        Layout.stack [ Layout.gap 3 ]
            [ Text.heading title
            , CardList.view [ CardList.id id, CardList.settings ctx.settings, CardList.href (target org) ]
                { label = title
                , items = Remote.Loaded cards
                , ids = Ids.string
                , id = .id
                , title = \c -> numbered c.number c.title
                , fields = fields
                }
            ]


target : String -> Card -> Link.Target
target org card =
    Link.internal
        (Route.href
            (case card.kind of
                "offer" ->
                    Route org (Route.PortalOffer card.id)

                "order" ->
                    Route org (Route.PortalOrder card.id)

                "change" ->
                    Route.forRecord org "order-changes" card.id

                "request" ->
                    Route.forRecord org "rfqs" card.id

                "answered" ->
                    Route.forRecord org "rfqs" card.id

                _ ->
                    Route.forRecord org "purchases" card.id
            )
        )


requestFields : Context -> List (CardList.Field Card msg)
requestFields ctx =
    [ CardList.field (V.quantity ctx.locale) (\c -> Html.text (String.fromInt c.ordered))
    , CardList.field (V.answerBy ctx.locale) (\c -> Html.text (Date.Text.short ctx.locale c.date))
    ]


answeredFields : Context -> List (CardList.Field Card msg)
answeredFields ctx =
    requestFields ctx ++ [ CardList.field (V.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total)) ]


purchaseFields : Context -> List (CardList.Field Card msg)
purchaseFields ctx =
    [ CardList.field (V.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total))
    , CardList.field (V.promised ctx.locale) (\c -> Html.text (Date.Text.short ctx.locale c.date))
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) (V.status ctx.locale c.status ++ " · " ++ P.deliveredOf ctx.locale c.delivered c.ordered))
    ]


{-| A new delivery day the seller asks for: how much, from which day to which, and why.
-}
changeFields : Context -> List (CardList.Field Card msg)
changeFields ctx =
    [ CardList.field (P.quantity ctx.locale) (\c -> Html.text (String.fromInt c.quantity))
    , CardList.field (P.newDay ctx.locale) (\c -> Html.text (P.insteadOf ctx.locale (Date.Text.short ctx.locale c.date) (Date.Text.short ctx.locale c.before)))
    , CardList.field (P.reason ctx.locale) (\c -> Html.text c.reason)
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) (P.waitsForAnswer ctx.locale))
    ]


offerFields : Context -> List (CardList.Field Card msg)
offerFields ctx =
    [ CardList.field (P.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total))
    , CardList.field (P.validUntil ctx.locale) (\c -> Html.text (Date.Text.short ctx.locale c.date))
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) (Status.name ctx.locale c.status))
    ]


orderFields : Context -> List (CardList.Field Card msg)
orderFields ctx =
    [ CardList.field (P.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total))
    , CardList.field (P.due ctx.locale) (\c -> Html.text (Date.Text.short ctx.locale c.date))
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) (Status.name ctx.locale c.status ++ " · " ++ P.deliveredOf ctx.locale c.delivered c.ordered))
    ]


{-| A title with its number first, once: most titles begin with the number already.
-}
numbered : String -> String -> String
numbered number title =
    if number == "" || String.startsWith number title then
        title

    else if title == "" then
        number

    else
        number ++ " · " ++ title
