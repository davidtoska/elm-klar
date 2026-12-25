module Page.PortalOffer exposing (Offer, decoder, view)

{-| Screen 27, Portal offer (H15): the exact revision that was sent, its lines and totals with
VAT, what changed since the revision before it (`Diff.fields`), and the two answers the customer
has: accept, or ask for a change. Both are the server's own typed forms (`Command.OpenAction`),
and the revision number of the answer is the one on this page, so an offer that was replaced
meanwhile is refused by the server and never accepted by mistake.
-}

import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy
import Copy.Portal as P
import Copy.Quotation
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Portal exposing (andMap, money)
import Route
import Ui


type alias Line =
    { position : Int, product : String, sku : String, site : String, quantity : Int, price : Int, discount : Int, net : Int }


type alias Change =
    { label : String, before : String, after : String }


type alias Offer =
    { id : String
    , number : String
    , title : String
    , status : String
    , revision : Int
    , revisionNumber : Int
    , previousNumber : Int
    , currency : String
    , validUntil : String
    , paymentTerms : Int
    , remark : String
    , lines : List Line
    , net : Int
    , vat : List { rate : Int, vat : Int }
    , gross : Int
    , actions : List Action
    , changes : List Change
    , asked : Maybe String
    }


decoder : Decoder Offer
decoder =
    D.succeed Offer
        |> andMap (D.field "id" D.string)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "revision" D.int)
        |> andMap (D.field "revisionNumber" D.int)
        |> andMap (D.field "previousNumber" D.int)
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "validUntil" D.string)
        |> andMap (D.field "paymentTerms" D.int)
        |> andMap (D.field "remark" D.string)
        |> andMap (D.field "lines" (D.list lineDecoder))
        |> andMap (D.field "net" D.int)
        |> andMap (D.field "vat" (D.list (D.map2 (\r v -> { rate = r, vat = v }) (D.field "rate" D.int) (D.field "vat" D.int))))
        |> andMap (D.field "gross" D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> andMap (D.field "changes" (D.list (D.map3 Change (D.field "label" D.string) (D.field "before" D.string) (D.field "after" D.string))))
        |> andMap (D.maybe (D.field "asked" D.string))


lineDecoder : Decoder Line
lineDecoder =
    D.succeed Line
        |> andMap (D.field "position" D.int)
        |> andMap (D.field "product" D.string)
        |> andMap (D.field "sku" D.string)
        |> andMap (D.field "site" D.string)
        |> andMap (D.field "quantity" D.int)
        |> andMap (D.field "price" D.int)
        |> andMap (D.field "discount" D.int)
        |> andMap (D.field "net" D.int)


type alias Config msg =
    { command : Command.Msg -> msg
    , noOp : msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , discussion : Html msg
    }


view : Context -> Config msg -> Remote Offer -> Html msg
view ctx config offer =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            ([ PageHeader.title (Remote.toMaybe offer |> Maybe.map (\o -> Page.Portal.numbered o.number o.title) |> Maybe.withDefault (Copy.kind locale "quotations"))
             , PageHeader.backLink { href = Route.href (Route.forKind ctx.user.actor.org "portal"), label = P.back locale }
             , PageHeader.actions (Remote.toMaybe offer |> Maybe.map (\o -> List.map (actionButton ctx config) o.actions) |> Maybe.withDefault [])
             ]
                ++ (if (Remote.toMaybe offer |> Maybe.andThen .asked) == Nothing then
                        [ PageHeader.subtitle (P.offerIntro locale) ]

                    else
                        []
                   )
            )
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "portal-offer", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] offer (body ctx config))
        ]


actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view
        ((if action.id == "accept" then
            Button.primary

          else
            Button.secondary
         )
            :: [ Button.id ("portal-" ++ action.id), Button.disabled config.blocked, Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ]
        )
        action.label


body : Context -> Config msg -> Offer -> List (Html msg)
body ctx config offer =
    let
        locale =
            ctx.locale

        cash =
            money ctx offer.currency
    in
    case offer.asked of
        Just text ->
            [ Alert.view [ Alert.tone Theme.Info, Alert.id "portal-withdrawn", Alert.title (P.withdrawnTitle locale), Alert.settings ctx.settings ] (P.changeAsked locale)
            , Card.view [ Card.title (P.youAsked locale) ] [ Text.paragraph text ]
            ]

        Nothing ->
            offerBody ctx config offer cash


offerBody : Context -> Config msg -> Offer -> (Int -> String) -> List (Html msg)
offerBody ctx config offer cash =
    let
        locale =
            ctx.locale
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone offer.status) (Copy.state locale ++ ": " ++ Status.name locale offer.status)
        , Text.caption (P.offerOf locale offer.revisionNumber)
        , Text.caption (P.paymentTerms locale offer.paymentTerms)
        ]
    , if List.any (\a -> a.id == "accept") offer.actions then
        Alert.view [ Alert.tone Theme.Info, Alert.id "portal-accept-hint", Alert.settings ctx.settings ] (P.acceptHint locale)

      else
        Html.text ""
    , DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (P.validUntil locale) (Date.Text.short locale offer.validUntil)
        , DescriptionList.text (P.net locale) (cash offer.net)
        , DescriptionList.text (P.gross locale) (cash offer.gross)
        , DescriptionList.text (P.remark locale) offer.remark |> DescriptionList.fullWidth
        ]
        |> (\list -> Card.view [ Card.title (P.total locale), Card.id "portal-totals" ] [ list, Layout.stack [] (List.map (\v -> Text.caption (P.vat locale v.rate ++ ": " ++ cash v.vat)) offer.vat) ])
    , Card.view [ Card.title (P.offerLines locale), Card.flush, Card.id "portal-lines" ] [ linesTable ctx config offer ]
    , changesView ctx offer
    , config.discussion
    ]


linesTable : Context -> Config msg -> Offer -> Html msg
linesTable ctx config offer =
    let
        locale =
            ctx.locale

        cash =
            money ctx offer.currency

        text id label read =
            Table.text (Table.columnId id) label read [ Table.unsortable, Table.wrap ]
    in
    Table.view (\_ -> config.noOp)
        [ Table.rowId Ids.int .position
        , Table.remote (Remote.Loaded offer.lines)
        , Table.columns
            [ text "product" (P.product locale) .product
            , text "site" (P.site locale) .site
            , text "quantity" (P.quantity locale) (.quantity >> String.fromInt)
            , text "price" (P.price locale) (.price >> cash)
            , text "discount" (P.discount locale) (.discount >> discountText locale)
            , text "net" (P.net locale) (.net >> cash)
            ]
        , Table.ariaLabel (P.offerLines locale)
        , Table.unpaged
        , Table.settings ctx.settings
        ]
        (Table.init "portal-lines-table")


{-| The basis points of a line's discount, "5 %"; nothing for a line at full price.
-}
discountText : Locale -> Int -> String
discountText locale bp =
    if bp == 0 then
        ""

    else
        Copy.Quotation.percent locale (toFloat bp / 100)


{-| What changed since the revision before this one, as a field diff: header values and each
line by product and site.
-}
changesView : Context -> Offer -> Html msg
changesView ctx offer =
    let
        locale =
            ctx.locale
    in
    if offer.previousNumber == 0 then
        Html.text ""

    else
        Card.view [ Card.title (P.changesTitle locale offer.previousNumber offer.revisionNumber), Card.id "portal-changes" ]
            [ if List.isEmpty offer.changes then
                Text.paragraph (P.noChanges locale)

              else
                Diff.viewStatic [ Diff.ariaLabel (P.changesTitle locale offer.previousNumber offer.revisionNumber), Diff.settings ctx.settings ]
                    (Diff.fields (List.map (changeField ctx offer.currency) offer.changes))
            ]


changeField : Context -> String -> Change -> { label : String, before : Maybe String, after : Maybe String }
changeField ctx currency change =
    let
        shown text =
            if text == "" then
                Nothing

            else if change.label == "total" then
                String.toInt text |> Maybe.map (money ctx currency)

            else if String.startsWith "line:" change.label then
                Just (lineText ctx currency text)

            else
                Just text
    in
    { label = P.changeLabel ctx.locale change.label, before = shown change.before, after = shown change.after }


{-| "10 x 200000 -500" from the server as "10 x 2 000,00 NOK, 5 % off".
-}
lineText : Context -> String -> String -> String
lineText ctx currency text =
    case String.words text of
        quantity :: "x" :: price :: rest ->
            quantity
                ++ " x "
                ++ (String.toInt price |> Maybe.map (money ctx currency) |> Maybe.withDefault price)
                ++ (case rest |> List.head |> Maybe.andThen (String.dropLeft 1 >> String.toInt) of
                        Just bp ->
                            if bp > 0 then
                                ", -" ++ String.fromInt (bp // 100) ++ " %"

                            else
                                ""

                        Nothing ->
                            ""
                   )

        _ ->
            text
