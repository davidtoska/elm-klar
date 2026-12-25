module OrderConflictTest exposing (suite)

import Api.Orders exposing (Detail)
import Expect
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.Form as Form
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.TimePicker as TimePicker
import Page.OrderForm.Conflict as Conflict
import Page.OrderForm.Declaration as Declaration exposing (fields, form)
import Test exposing (Test, describe, test)
import Time


loaded : Detail
loaded =
    { id = 12
    , number = "NF-100012"
    , customerId = 4
    , customer = "Nordlys AS"
    , city = "Oslo"
    , depotId = 1
    , depotName = "Oslo"
    , address = { id = 7, kind = "site", label = "", street = "Storgata 1", postalCode = "0155", city = "Oslo", accessNote = "" }
    , recipientName = "Kari"
    , recipientPhone = "111"
    , language = "nb"
    , service = "delivery"
    , status = "new"
    , dueOn = "2026-12-14"
    , windowFromMin = 480
    , windowToMin = 720
    , priority = "normal"
    , weightG = 12500
    , volumeL = 60
    , parcels = 2
    , cooled = False
    , needsTailLift = False
    , podRequired = True
    , codeRequired = False
    , codMinor = 0
    , priceMinor = 12900
    , reference = "REF-1"
    , instructions = ""
    , attempts = 0
    , attemptsMade = 0
    , maxAttempts = 3
    , routeId = Nothing
    , routeCode = Nothing
    , version = 1
    , deliveryCode = Nothing
    , createdAt = Time.millisToPosix 0
    , stop = Nothing
    , tracking = []
    , standing = Nothing
    , deliveredAt = Nothing
    , attemptList = []
    , files = []
    , messages = []
    , exceptions = []
    , trail = []
    }


draft : Form.State ()
draft =
    Form.init form
        |> Declaration.fill (Declaration.valuesOf loaded (Date.fromIso loaded.dueOn |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))))
        |> Form.markClean


input : Form.State () -> Detail -> Conflict.Input
input yours theirs =
    { locale = Locale.nb, base = loaded, draft = yours, theirs = theirs, customers = [ ( 9, "Fjord AS" ) ], addresses = [ ( 8, "Havnegata 3, 0150 Oslo" ) ] }


none : ConflictResolver.State
none =
    ConflictResolver.init "order-conflict"


open : Conflict.Input -> Result (List String) ()
open given =
    ConflictResolver.resolved Conflict.ids (Conflict.conflictFields given) none |> Result.map (always ())


suite : Test
suite =
    describe "The order form after a 409"
        [ test "every kind of field takes in what only the other person changed, and the draft's own change stays" <|
            \_ ->
                let
                    given =
                        input (Form.set fields.reference "MINE" draft)
                            { loaded | version = 2, dueOn = "2026-12-15", windowFromMin = 555, weightG = 1234, priceMinor = 9950, cooled = True, service = "pickup", recipientPhone = "222" }

                    merged =
                        Conflict.merge given none
                in
                { open = open given
                , dueOn = Form.get fields.dueOn merged |> Maybe.map Date.toIso
                , from = Form.get fields.windowFrom merged |> Maybe.map TimePicker.toMinutes
                , weight = Form.get fields.weight merged
                , price = Form.get fields.price merged |> Maybe.map Money.toMinor
                , cooled = Form.get fields.cooled merged
                , service = Form.get fields.service merged
                , phone = Form.get fields.recipientPhone merged
                , reference = Form.get fields.reference merged
                }
                    |> Expect.equal
                        { open = Ok ()
                        , dueOn = Just "2026-12-15"
                        , from = Just 555
                        , weight = Just 1.234
                        , price = Just 9950
                        , cooled = True
                        , service = Just "pickup"
                        , phone = "222"
                        , reference = "MINE"
                        }
        , test "their new address is not overwritten by a draft that never touched it" <|
            \_ ->
                let
                    address =
                        loaded.address

                    merged =
                        Conflict.merge (input (Form.set fields.reference "MINE" draft) { loaded | customerId = 5, customer = "Ny AS", address = { address | id = 9, street = "Kirkeveien 2" } }) none
                in
                ( Form.get fields.customer merged, Form.get fields.address merged )
                    |> Expect.equal ( Just 5, Just 9 )
        , test "an address both changed needs one choice for customer and address together" <|
            \_ ->
                let
                    address =
                        loaded.address

                    yours =
                        draft |> Form.set fields.customer (Just 9) |> Form.set fields.address (Just 8)
                in
                open (input yours { loaded | address = { address | id = 9, street = "Kirkeveien 2" } })
                    |> Expect.equal (Err [ "place" ])
        , test "a clash is left to the person and the draft stays until then" <|
            \_ ->
                let
                    given =
                        input (Form.set fields.instructions "mine" draft) { loaded | instructions = "theirs" }
                in
                ( open given, Form.get fields.instructions (Conflict.merge given none) )
                    |> Expect.equal ( Err [ "instructions" ], "mine" )
        ]
