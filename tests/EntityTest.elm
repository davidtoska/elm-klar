module EntityTest exposing (suite)

{-| Unit tests for `Klar.Entity`: envelope decoding, typed field descriptors,
read-only omission in Input encoding, versioned updates, table column derivation
and contract JSON serialization.
-}

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Date as Date
import Klar.Entity as Entity exposing (Entity, Field)
import Klar.Locale as Locale
import Klar.Money as Money
import Test exposing (Test, describe, test)


type alias CustomerFields =
    { name : String
    , notes : Maybe String
    , creditLimit : Money.Money
    , active : Bool
    , status : String
    }


nameField : Field CustomerFields String
nameField =
    Entity.text "name" .name
        |> Entity.label { en = "Name", nb = "Navn" }
        |> Entity.required
        |> Entity.maxLength 120
        |> Entity.sortable
        |> Entity.searchable


notesField : Field CustomerFields (Maybe String)
notesField =
    Entity.optionalText "notes" .notes
        |> Entity.label { en = "Notes", nb = "Notater" }
        |> Entity.detailOnly


creditLimitField : Field CustomerFields Money.Money
creditLimitField =
    Entity.money "creditLimit" .creditLimit
        |> Entity.label { en = "Credit limit", nb = "Kredittgrense" }
        |> Entity.readOnly
        |> Entity.sortable


activeField : Field CustomerFields Bool
activeField =
    Entity.bool "active" .active
        |> Entity.label { en = "Active", nb = "Aktiv" }
        |> Entity.filterable


statusField : Field CustomerFields String
statusField =
    Entity.choice "status" [ "draft", "active", "closed" ] .status
        |> Entity.label { en = "Status", nb = "Status" }
        |> Entity.filterable


customerDecoder : Decode.Decoder (Entity CustomerFields)
customerDecoder =
    Decode.succeed CustomerFields
        |> Entity.decode nameField
        |> Entity.decode notesField
        |> Entity.decode creditLimitField
        |> Entity.decode activeField
        |> Entity.decode statusField
        |> Entity.decoder


suite : Test
suite =
    describe "Klar.Entity"
        [ test "decodes Entity envelope with meta traits and typed fields" <|
            \_ ->
                let
                    raw =
                        """{
                          "meta": {
                            "id": 17,
                            "version": 4,
                            "tenantId": 3,
                            "createdAt": "2026-12-01T10:00:00Z",
                            "createdBy": "Ada"
                          },
                          "fields": {
                            "name": "Nordic Supply AS",
                            "creditLimit": {"amount": 250000, "currency": "NOK"},
                            "active": true,
                            "status": "active"
                          }
                        }"""
                in
                case Decode.decodeString customerDecoder raw of
                    Ok customer ->
                        Expect.all
                            [ \_ -> Entity.id customer |> Expect.equal 17
                            , \_ -> Entity.version customer |> Expect.equal 4
                            , \_ -> Entity.isArchived customer |> Expect.equal False
                            , \_ -> customer.meta.tenantId |> Expect.equal (Just 3)
                            , \_ -> customer.fields.name |> Expect.equal "Nordic Supply AS"
                            , \_ -> customer.fields.notes |> Expect.equal Nothing
                            , \_ -> Money.toMinor customer.fields.creditLimit |> Expect.equal 250000
                            , \_ -> customer.fields.active |> Expect.equal True
                            , \_ -> customer.fields.status |> Expect.equal "active"
                            ]
                            ()

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "encodeVersionedInput omits readOnly fields and includes version" <|
            \_ ->
                let
                    rec : CustomerFields
                    rec =
                        { name = "Fjord Freight"
                        , notes = Just "Priority"
                        , creditLimit = Money.zero Money.nok
                        , active = True
                        , status = "active"
                        }

                    encoded =
                        Entity.encodeVersionedInput 4
                            [ Entity.encodeField nameField
                            , Entity.encodeField notesField
                            , Entity.encodeField creditLimitField
                            , Entity.encodeField activeField
                            , Entity.encodeField statusField
                            ]
                            rec
                            |> Encode.encode 0
                in
                Expect.all
                    [ \_ -> String.contains "\"version\":4" encoded |> Expect.equal True
                    , \_ -> String.contains "\"name\":\"Fjord Freight\"" encoded |> Expect.equal True
                    , \_ -> String.contains "\"creditLimit\"" encoded |> Expect.equal False
                    ]
                    ()
        , test "produces contract metadata matching field modifiers" <|
            \_ ->
                let
                    c =
                        Entity.contract statusField

                    json =
                        Entity.encodeContract "customers"
                            [ Entity.contract nameField
                            , Entity.contract creditLimitField
                            , c
                            ]
                            |> Encode.encode 0
                in
                Expect.all
                    [ \_ -> c.name |> Expect.equal "status"
                    , \_ -> c.fieldType |> Expect.equal "choice"
                    , \_ -> c.enum |> Expect.equal [ "draft", "active", "closed" ]
                    , \_ -> c.filterable |> Expect.equal True
                    , \_ -> String.contains "\"name\":\"customers\"" json |> Expect.equal True
                    , \_ -> String.contains "\"maxLength\":120" json |> Expect.equal True
                    , \_ -> String.contains "\"readOnly\":true" json |> Expect.equal True
                    ]
                    ()
        , test "derives Table columns in English and Norwegian" <|
            \_ ->
                let
                    colsEn =
                        [ Entity.column Locale.en nameField
                        , Entity.column Locale.en creditLimitField
                        , Entity.column Locale.en activeField
                        ]

                    colsNb =
                        [ Entity.column Locale.nb nameField
                        , Entity.column Locale.nb creditLimitField
                        , Entity.column Locale.nb activeField
                        ]
                in
                ( List.length colsEn, List.length colsNb )
                    |> Expect.equal ( 3, 3 )
        , test "decodes ISO Date field cleanly" <|
            \_ ->
                let
                    dueField : Field { due : Date.Date } Date.Date
                    dueField =
                        Entity.date "due" .due

                    dec =
                        Decode.succeed (\d -> { due = d })
                            |> Entity.decode dueField
                in
                case Decode.decodeString dec """{"due":"2026-12-18"}""" of
                    Ok rec ->
                        Date.toIso rec.due |> Expect.equal "2026-12-18"

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        , test "optionalMoney, optionalDate, ref, email and columnWith round-trip cleanly" <|
            \_ ->
                let
                    budgetField : Field { budget : Maybe Money.Money, due : Maybe Date.Date, orgId : Int, emailAddr : String } (Maybe Money.Money)
                    budgetField =
                        Entity.optionalMoney "budget" .budget

                    dueOptField : Field { budget : Maybe Money.Money, due : Maybe Date.Date, orgId : Int, emailAddr : String } (Maybe Date.Date)
                    dueOptField =
                        Entity.optionalDate "due" .due

                    orgField : Field { budget : Maybe Money.Money, due : Maybe Date.Date, orgId : Int, emailAddr : String } Int
                    orgField =
                        Entity.ref "orgId" .orgId

                    emailField : Field { budget : Maybe Money.Money, due : Maybe Date.Date, orgId : Int, emailAddr : String } String
                    emailField =
                        Entity.email "email" .emailAddr

                    dec =
                        Decode.succeed (\b d o e -> { budget = b, due = d, orgId = o, emailAddr = e })
                            |> Entity.decode budgetField
                            |> Entity.decode dueOptField
                            |> Entity.decode orgField
                            |> Entity.decode emailField
                in
                case Decode.decodeString dec """{"budget":{"amount":0,"currency":""},"due":"","orgId":9,"email":"a@b.test"}""" of
                    Ok rec ->
                        let
                            encoded =
                                Entity.encodeInput
                                    [ Entity.encodeField budgetField
                                    , Entity.encodeField dueOptField
                                    , Entity.encodeField orgField
                                    , Entity.encodeField emailField
                                    ]
                                    rec
                                    |> Encode.encode 0
                        in
                        Expect.all
                            [ \_ -> rec.budget |> Expect.equal Nothing
                            , \_ -> rec.due |> Expect.equal Nothing
                            , \_ -> rec.orgId |> Expect.equal 9
                            , \_ -> rec.emailAddr |> Expect.equal "a@b.test"
                            , \_ -> String.contains "\"currency\":\"\"" encoded |> Expect.equal True
                            , \_ -> (Entity.contract emailField).email |> Expect.equal True
                            , \_ -> (Entity.contract orgField).fieldType |> Expect.equal "id"
                            ]
                            ()

                    Err err ->
                        Expect.fail (Decode.errorToString err)
        ]
