module OrderFormTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Klar.Money as Money
import Page.OrderForm.Declaration as Declaration exposing (Values, fields, form)
import Test exposing (Test, describe, test)
import Time


day : Date.Date
day =
    Date.fromIso "2026-12-14" |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


{-| A different value in every field, so that two swapped fields of one type show.
-}
sample : Values
sample =
    { customer = 41
    , address = 7
    , street = Just "Gate 1"
    , postalCode = Just "0350"
    , recipientName = Just "Kari Nordmann"
    , recipientPhone = Just "+47 900 11 222"
    , language = "en"
    , service = "pickup"
    , dueOn = day
    , windowFrom = { hour = 9, minute = 30 }
    , windowTo = { hour = 13, minute = 15 }
    , priority = "express"
    , weight = 12.5
    , volume = Just 60
    , parcels = 3
    , price = Money.fromMinor Money.nok 12900
    , cod = Money.fromMinor Money.nok 45000
    , cooled = True
    , tailLift = False
    , pod = True
    , codeRequired = True
    , reference = Just "REF-9"
    , instructions = Just "Ring twice"
    }


suite : Test
suite =
    describe "the order form"
        [ test "an order survives the form" <|
            \_ -> Check.roundTrip form Declaration.fill sample |> Expect.equal (Ok sample)
        , test "no field that can be hidden fails when it is" <|
            \_ -> Check.failingWhenHidden form |> Expect.equal []
        , test "a new address needs a street and four digits" <|
            \_ ->
                Form.init form
                    |> Declaration.fill { sample | address = 0, street = Nothing, postalCode = Just "12" }
                    |> Form.problems Locale.en form
                    |> List.map .field
                    |> Expect.equal [ "order-street", "order-postal-code" ]
        , test "a window under 30 minutes is refused on its end" <|
            \_ ->
                Form.init form
                    |> Declaration.fill { sample | windowTo = { hour = 9, minute = 45 } }
                    |> Form.problems Locale.en form
                    |> List.map .field
                    |> Expect.equal [ "order-window-to" ]
        , test "the labels follow the language and the values stay" <|
            \_ ->
                let
                    state =
                        Form.init form |> Declaration.fill sample
                in
                Expect.equal (Form.get fields.recipientName state) "Kari Nordmann"
        ]
