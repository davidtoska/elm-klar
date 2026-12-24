module Api.Pricing exposing
    ( Category
    , Change
    , Line
    , PriceChange
    , PriceList
    , answer
    , changeDecoder
    , changed
    , listDecoder
    , pricesOf
    , send
    )

{-| Price lists and price changes (H37): the two pages' `view` blocks, the rows of one category or of
all changed prices, and the commands the page itself sends.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Event, Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Page.Approval as Approval exposing (Approval)
import Url.Builder


{-| `changed` is how many of the products the change touches, 0 on the page of a list.
-}
type alias Category =
    { id : String, nameEn : String, nameNb : String, products : Int, changed : Int }


type alias Change =
    { id : String, number : String, status : String, validFrom : String, changed : Int, by : String }


type alias PriceList =
    { id : String, title : String, revision : Int, actions : List Action, currency : String, standard : Bool, categories : List Category, changes : List Change }


{-| `decrease` and `margin` are percent: the largest decrease and the lowest margin of the change.
-}
type alias PriceChange =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , list : String
    , listTitle : String
    , currency : String
    , validFrom : String
    , by : String
    , reviewReason : String
    , changed : Int
    , up : Int
    , down : Int
    , decrease : Float
    , margin : Float
    , categories : List Category
    , approval : Maybe Approval
    , history : List Event
    }


{-| Amounts are minor units of the list's currency. `next` is 0 for a price the change leaves alone;
`old` is the price before it.
-}
type alias Line =
    { product : String, sku : String, title : String, categoryEn : String, categoryNb : String, cost : Int, price : Int, next : Int, old : Int }


answer : (String -> String) -> String -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
answer scope kind id decoder toMsg =
    Api.get (scope (kind ++ "/" ++ id)) decoder toMsg


{-| The prices of one category, of a list or of a change.
-}
pricesOf : (String -> String) -> String -> String -> String -> (Result Failure (List Line) -> msg) -> Cmd msg
pricesOf scope kind id category toMsg =
    Api.get (scope (Url.Builder.relative [ kind, id, "prices" ] [ Url.Builder.string "category" category ])) lines toMsg


{-| Every price a change touches.
-}
changed : (String -> String) -> String -> (Result Failure (List Line) -> msg) -> Cmd msg
changed scope id toMsg =
    Api.get (scope (Url.Builder.relative [ "price-changes", id, "prices" ] [ Url.Builder.string "changed" "true" ])) lines toMsg


send : (String -> String) -> { key : String, id : String, revision : Int, action : String, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope ("price-changes/" ++ command.id ++ "/commands"))
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


listDecoder : Decoder PriceList
listDecoder =
    D.succeed PriceList
        |> inRecord "id" D.string
        |> inRecord "title" D.string
        |> inRecord "revision" D.int
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> inView "currency" D.string
        |> inView "default" D.bool
        |> inView "categories" (D.list categoryDecoder)
        |> inView "changes"
            (D.list
                (D.map6 Change
                    (D.field "id" D.string)
                    (D.field "number" D.string)
                    (D.field "status" D.string)
                    (D.field "validFrom" D.string)
                    (D.field "changed" D.int)
                    (D.field "by" D.string)
                )
            )


changeDecoder : Decoder PriceChange
changeDecoder =
    let
        percent =
            D.map (\points -> toFloat points / 100) D.int
    in
    D.succeed PriceChange
        |> inRecord "id" D.string
        |> andMap (D.map2 (\number title -> number ++ " · " ++ title) (D.at [ "view", "number" ] D.string) (D.at [ "record", "title" ] D.string))
        |> inRecord "status" D.string
        |> inRecord "revision" D.int
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> inView "list" D.string
        |> inView "listTitle" D.string
        |> inView "currency" D.string
        |> inView "validFrom" D.string
        |> inView "by" D.string
        |> inView "reviewReason" D.string
        |> inView "changed" D.int
        |> inView "up" D.int
        |> inView "down" D.int
        |> inView "decreaseBp" percent
        |> inView "marginBp" percent
        |> inView "categories" (D.list categoryDecoder)
        |> inView "approval" (D.nullable Approval.decoder)
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])


categoryDecoder : Decoder Category
categoryDecoder =
    D.map5 Category
        (D.field "id" D.string)
        (D.field "nameEn" D.string)
        (D.field "nameNb" D.string)
        (D.field "products" D.int)
        (D.field "changed" D.int)


lines : Decoder (List Line)
lines =
    D.field "items"
        (D.list
            (D.succeed Line
                |> andMap (D.field "product" D.string)
                |> andMap (D.field "sku" D.string)
                |> andMap (D.field "title" D.string)
                |> andMap (D.field "categoryEn" D.string)
                |> andMap (D.field "categoryNb" D.string)
                |> andMap (D.field "cost" D.int)
                |> andMap (D.field "price" D.int)
                |> andMap (D.field "next" D.int)
                |> andMap (D.field "old" D.int)
            )
        )


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


inRecord : String -> Decoder a -> Decoder (a -> b) -> Decoder b
inRecord key decoder =
    andMap (D.at [ "record", key ] decoder)


inView : String -> Decoder a -> Decoder (a -> b) -> Decoder b
inView key decoder =
    andMap (D.at [ "view", key ] decoder)
