module Page.Portal exposing (Card, Home, andMap, decoder, money, view)

{-| Screen 26, Portal home (H15): what waits for this customer, from `P/portal`. Offers to answer
first, then orders on their way, each a card that links to its own page. A supplier has an empty
portal until H40.
-}

import Context exposing (Context)
import Copy
import Copy.Portal as P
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
        (D.field "cards"
            (D.list
                (D.succeed Card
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
                )
            )
        )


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
            [ PageHeader.title (Copy.kind locale "portal")
            , PageHeader.subtitle (P.homeIntro locale)
            ]
        , Layout.stack [] (RemoteView.view [ RemoteView.id "portal-home", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] home (body ctx org))
        ]


body : Context -> String -> Home -> List (Html msg)
body ctx org home =
    let
        locale =
            ctx.locale

        offers =
            List.filter (\c -> c.kind == "offer") home.cards

        orders =
            List.filter (\c -> c.kind == "order") home.cards
    in
    if List.isEmpty home.cards then
        [ EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.title (P.emptyTitle locale), EmptyState.description (P.emptyHint locale) ] ]

    else
        [ Text.caption home.customerName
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
                , title = \c -> c.number ++ " · " ++ c.title
                , fields = fields
                }
            ]


target : String -> Card -> Link.Target
target org card =
    Link.internal
        (Route.href
            (Route org
                (if card.kind == "offer" then
                    Route.PortalOffer card.id

                 else
                    Route.PortalOrder card.id
                )
            )
        )


offerFields : Context -> List (CardList.Field Card msg)
offerFields ctx =
    [ CardList.field (P.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total))
    , CardList.field (P.validUntil ctx.locale) (\c -> Html.text c.date)
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) c.status)
    ]


orderFields : Context -> List (CardList.Field Card msg)
orderFields ctx =
    [ CardList.field (P.total ctx.locale) (\c -> Html.text (money ctx c.currency c.total))
    , CardList.field (P.due ctx.locale) (\c -> Html.text c.date)
    , CardList.field (P.status ctx.locale) (\c -> Badge.status (Ui.statusTone c.status) (c.status ++ " · " ++ P.deliveredOf ctx.locale c.delivered c.ordered))
    ]
