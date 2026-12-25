module Api.Sales exposing (Customer, Site, customerOf, getColleagues, getCustomer, send)

{-| The customer as the form and the detail page read it (H10): typed from the `data` of the
detail answer, and the commands that write it. Later typed kinds copy this file.

The server's names: `title`, `orgNumber`, `segment`, `email`, `paymentTerms` (days; `Nothing` is the standard),
`creditLimit` (NOK minor units, 0 is no limit), `accountManager`, `sites` (a list of
`{id, name, address, postcode, contact, access}`).

-}

import Api exposing (Failure)
import Api.Records exposing (Detail, Outcome)
import Dict
import Json.Decode as D
import Json.Encode as E


type alias Site =
    { id : String, name : String, address : String, postcode : String, contact : String, access : String }


type alias Customer =
    { id : String
    , revision : Int
    , status : String
    , title : String
    , orgNumber : String
    , segment : String
    , email : String
    , paymentTerms : Maybe Int
    , creditLimit : Int
    , accountManager : String
    , sites : List Site
    }


{-| The typed customer of a detail answer.
-}
customerOf : Detail -> Customer
customerOf detail =
    let
        record =
            detail.record

        value key decoder fallback =
            Dict.get key record.data |> Maybe.andThen (D.decodeValue decoder >> Result.toMaybe) |> Maybe.withDefault fallback

        text key =
            value key D.string ""

        int key =
            value key (D.oneOf [ D.int, D.map round D.float ]) 0
    in
    { id = record.id
    , revision = record.revision
    , status = record.status
    , title = record.title
    , orgNumber = text "orgNumber"
    , segment = text "segment"
    , email = text "email"
    , paymentTerms = value "paymentTerms" (D.map Just (D.oneOf [ D.int, D.map round D.float ])) Nothing
    , creditLimit = int "creditLimit"
    , accountManager = text "accountManager"
    , sites = value "sites" (D.list siteDecoder) []
    }


siteDecoder : D.Decoder Site
siteDecoder =
    let
        text key =
            D.oneOf [ D.field key D.string, D.succeed "" ]
    in
    D.map6 Site (text "id") (text "name") (text "address") (text "postcode") (text "contact") (text "access")


{-| The people of the organisation who may be made responsible for something.
-}
getColleagues : (String -> String) -> (Result Failure (List { id : String, label : String }) -> msg) -> Cmd msg
getColleagues scope toMsg =
    Api.get (scope "lookup/colleagues") (D.field "items" (D.list (D.map2 (\id label -> { id = id, label = label }) (D.field "id" D.string) (D.field "label" D.string)))) toMsg


getCustomer : (String -> String) -> String -> (Result Failure Detail -> msg) -> Cmd msg
getCustomer scope id toMsg =
    Api.get (scope ("customers/" ++ id)) Api.Records.detailDecoder toMsg


{-| One customer command: `create` (no id), `edit` or `set-sites`. The command id is also the
Idempotency-Key, so a retry after a lost answer changes nothing twice.
-}
send : (String -> String) -> { key : String, id : String, revision : Int, action : String, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope
            (if command.id == "" then
                "customers"

             else
                "customers/" ++ command.id ++ "/commands"
            )
        )
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg
