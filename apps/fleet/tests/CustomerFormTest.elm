module CustomerFormTest exposing (suite)

import Expect
import Json.Decode as D
import Klar.Form as Form
import Klar.Form.Check as Check
import Page.CustomerForm.Declaration as Declaration exposing (Values, form)
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


{-| A different value in every field, so that two swapped fields of one type show.
-}
sample : Values
sample =
    { name = "Nordlys Apotek AS"
    , orgNo = Just "914778271"
    , segment = "pharmacy"
    , serviceClass = "priority"
    , contact = Just "Kari Nordmann"
    , phone = Just "+47 900 11 222"
    , email = Just "kari@example.test"
    , invoiceRef = Just "INV-00042"
    , note = Just "Ring på porten."
    , addresses =
        [ { rowId = Just "17", label = Just "Hovedlager", street = "Storgata 1", postalCode = "0350", depot = 2, accessNote = Just "Bakdør" }
        , { rowId = Nothing, label = Just "Filial", street = "Kirkeveien 9", postalCode = "5003", depot = 3, accessNote = Just "Port 4" }
        ]
    }


parse : String -> Route
parse text =
    Url.fromString ("http://localhost:8803" ++ text) |> Maybe.map Route.fromUrl |> Maybe.withDefault NotFound


suite : Test
suite =
    describe "The customer form"
        [ test "a customer with two address rows survives the form" <|
            \_ ->
                Check.roundTrip form Declaration.fill sample
                    |> Expect.equal (Ok sample)
        , test "a stored row keeps its id and a new row sends none" <|
            \_ ->
                Declaration.encode (Just 3) sample
                    |> D.decodeValue (D.field "addresses" (D.list (D.maybe (D.field "id" D.int))))
                    |> Expect.equal (Ok [ Just 17, Nothing ])
        , test "the version is sent only on an edit" <|
            \_ ->
                ( Declaration.encode Nothing sample |> D.decodeValue (D.maybe (D.field "version" D.int))
                , Declaration.encode (Just 3) sample |> D.decodeValue (D.maybe (D.field "version" D.int))
                )
                    |> Expect.equal ( Ok Nothing, Ok (Just 3) )
        , test "an empty optional text is sent as an empty string, not left out" <|
            \_ ->
                Declaration.encode Nothing { sample | contact = Nothing }
                    |> D.decodeValue (D.field "contact" D.string)
                    |> Expect.equal (Ok "")
        , test "a new customer is a standard customer with no addresses" <|
            \_ ->
                Declaration.emptyValues
                    |> (\v -> ( v.serviceClass, List.length v.addresses ))
                    |> Expect.equal ( "standard", 0 )
        , test "a form that nobody typed in is not dirty" <|
            \_ -> Form.init form |> Form.isDirty |> Expect.equal False
        , test "the customer addresses are paths, and the query of the list does not change the route" <|
            \_ ->
                [ parse "/customers", parse "/customers/4", parse "/customers/new", parse "/customers/4/edit", parse "/customers?segment=pharmacy&status=active", parse "/customers/x" ]
                    |> Expect.equal [ Customers, CustomerShow 4, CustomerNew, CustomerEdit 4, Customers, NotFound ]
        , test "toPath is the inverse of the parser for the customer routes" <|
            \_ ->
                [ Customers, CustomerShow 4, CustomerNew, CustomerEdit 4 ]
                    |> List.map (Route.toPath >> parse)
                    |> Expect.equal [ Customers, CustomerShow 4, CustomerNew, CustomerEdit 4 ]
        , test "all four customer routes share the navigation key" <|
            \_ ->
                List.map Route.key [ Customers, CustomerShow 4, CustomerNew, CustomerEdit 4 ]
                    |> Expect.equal [ "customers", "customers", "customers", "customers" ]
        ]
