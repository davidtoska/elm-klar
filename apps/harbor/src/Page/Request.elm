module Page.Request exposing (Request, decoder, view)

{-| Screen 25, Request (H15): the original text of the customer's request next to the facts it
was understood as, and "Prepare quotation", which is the server's own `quote` action (a draft
with a line for each delivery site). When a quotation already came from the request, the page
links to it instead.
-}

import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Copy
import Copy.Portal as P
import Copy.Status as Status
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Theme as Theme
import Page.Portal exposing (andMap, money)
import Route
import Ui


type alias Request =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , original : String
    , number : String
    , quantity : Int
    , price : Int
    , currency : String
    , due : String
    , customerTitle : String
    , customerId : String
    , productTitle : String
    , sku : String
    , quotation : String
    , quotationStatus : String
    , quotationTitle : String
    }


decoder : Decoder Request
decoder =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]
    in
    D.succeed Request
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> andMap (D.at [ "view" ] (text "original"))
        |> andMap (D.at [ "view" ] (text "number"))
        |> andMap (D.at [ "view", "quantity" ] D.int)
        |> andMap (D.at [ "view", "price" ] D.int)
        |> andMap (D.at [ "view" ] (text "currency"))
        |> andMap (D.at [ "view" ] (text "due"))
        |> andMap (D.at [ "view" ] (text "customerTitle"))
        |> andMap (D.at [ "view" ] (text "customerId"))
        |> andMap (D.at [ "view" ] (text "productTitle"))
        |> andMap (D.at [ "view" ] (text "sku"))
        |> andMap (D.at [ "view" ] (text "quotation"))
        |> andMap (D.at [ "view" ] (text "quotationStatus"))
        |> andMap (D.at [ "view" ] (text "quotationTitle"))


type alias Config msg =
    { command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    }


view : Context -> Config msg -> Remote Request -> Html msg
view ctx config request =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Remote.toMaybe request |> Maybe.map .title |> Maybe.withDefault (Copy.kind locale "requests"))
            , PageHeader.backLink { href = Route.href (Route.forKind org "requests"), label = Copy.kind locale "requests" }
            , PageHeader.subtitle (P.requestIntro (Context.outside ctx) locale)
            , PageHeader.actions (Remote.toMaybe request |> Maybe.map (\r -> List.concatMap (\id -> List.filter (\a -> a.id == id) r.actions) [ "quote", "edit" ] |> List.map (actionButton ctx config)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "request-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] request (body ctx))
        ]


{-| What the request asks for can be put right for as long as nothing is quoted; preparing the quotation is
the way on.
-}
actionButton : Context -> Config msg -> Action -> Html msg
actionButton ctx config action =
    Button.view
        [ if action.id == "quote" then
            Button.primary

          else
            Button.secondary
        , Button.id ("action-" ++ action.id)
        , Button.disabled config.blocked
        , Button.onClick (config.command (Command.OpenAction action))
        , Button.settings ctx.settings
        ]
        action.label


body : Context -> Request -> List (Html msg)
body ctx request =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        outside =
            Context.outside ctx

        prepared =
            if outside then
                P.offerMade

            else
                P.preparedFrom
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Badge.status (Ui.statusTone request.status) (Copy.state locale ++ ": " ++ Status.name locale request.status) ]
    , if request.quotation /= "" then
        Alert.view [ Alert.tone Theme.Success, Alert.id "request-quotation", Alert.settings ctx.settings ]
            (prepared locale request.quotationTitle)
            |> (\alert -> Layout.stack [ Layout.gap 2 ] [ alert, Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forPerson ctx.user.actor.role org "quotations" request.quotation))) (Copy.kind locale "quotations" ++ ": " ++ Status.name locale request.quotationStatus) ])

      else
        Alert.view [ Alert.tone Theme.Info, Alert.id "request-not-prepared", Alert.settings ctx.settings ]
            (if outside then
                P.offerWaits { request = request.status, offer = request.quotationStatus } locale

             else
                P.workflowNotPrepared locale ++ " " ++ P.prepareHint locale
            )
    , Card.view [ Card.title (P.original outside locale), Card.id "request-original" ] [ Markdown.view [ Markdown.idPrefix "request-original-text", Markdown.settings ctx.settings ] request.original ]
    , Card.view [ Card.title (P.requestFacts locale), Card.id "request-facts" ]
        [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings ctx.settings ]
            [ DescriptionList.html (P.customerFact locale) (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.forRecord org "customers" request.customerId))) request.customerTitle)
            , DescriptionList.text (P.product locale) (request.productTitle ++ " (" ++ request.sku ++ ")")
            , DescriptionList.text (P.quantity locale) (String.fromInt request.quantity)
            , DescriptionList.text (P.price locale) (money ctx request.currency request.price)
            , DescriptionList.text (P.due locale) (Date.Text.short locale request.due)
            , DescriptionList.text (P.quotationFact locale) request.quotationTitle
            ]
        ]
    ]
