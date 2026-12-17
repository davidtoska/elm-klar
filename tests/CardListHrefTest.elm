module CardListHrefTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.CardList as CardList
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Remote as Remote
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Product =
    { id : Int, name : String }


type Msg
    = Open Int


products : List Product
products =
    [ { id = 1, name = "Steel bracket" }, { id = 2, name = "Hinge" } ]


cards : List (CardList.Attribute Product Int Msg) -> Html Msg
cards attributes =
    CardList.view attributes
        { label = "Products"
        , items = Remote.Loaded products
        , ids = Ids.int
        , id = .id
        , title = .name
        , fields = []
        }


toPage : Product -> Link.Target
toPage product =
    Link.internal ("/products/" ++ String.fromInt product.id)


suite : Test
suite =
    describe "CardList.href"
        [ test "makes every title a real link to the record's page" <|
            \_ ->
                cards [ CardList.href toPage ]
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "a" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.first >> Query.has [ S.attribute (Attr.href "/products/1"), S.text "Steel bracket" ]
                        ]
        , test "draws no title button" <|
            \_ ->
                cards [ CardList.href toPage ]
                    |> Query.fromHtml
                    |> Query.findAll [ S.tag "button" ]
                    |> Query.count (Expect.equal 0)
        , test "the last of href and onOpen wins: onOpen after href is a button" <|
            \_ ->
                cards [ CardList.href toPage, CardList.onOpen Open ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.tag "a" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.tag "button", S.containing [ S.text "Hinge" ] ]
                            >> Event.simulate Event.click
                            >> Event.expect (Open 2)
                        ]
        , test "the last of href and onOpen wins: href after onOpen is a link" <|
            \_ ->
                cards [ CardList.onOpen Open, CardList.href toPage ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.tag "a" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ S.tag "button" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a page on another site opens in a new tab" <|
            \_ ->
                case Link.external "https://example.com/catalogue" of
                    Just target ->
                        cards [ CardList.href (always target) ]
                            |> Query.fromHtml
                            |> Query.findAll [ S.tag "a", S.attribute (Attr.target "_blank") ]
                            |> Query.count (Expect.equal 2)

                    Nothing ->
                        Expect.fail "the address is valid"
        ]
