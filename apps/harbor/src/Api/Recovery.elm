module Api.Recovery exposing (Line, Option, Plan, Suggestion, decoder)

{-| The recovery plan of an order (H41): `P/orders/{id}/recovery?line=`. Amounts are in NOK and absent for a
role that does not read margins.
-}

import Json.Decode as D exposing (Decoder)
import Klar.Money as Money exposing (Money)
import Page.Approval as Approval


type alias Line =
    { id : String, product : String, productTitle : String, site : String, open : Int, short : Int, due : String }


type alias Option =
    { id : String
    , possible : Bool
    , source : String
    , date : String
    , onTime : Int
    , late : Int
    , extra : Maybe Money
    , margin : Maybe Money
    , change : Bool
    }


type alias Suggestion =
    { id : String, revision : String, subject : String, before : String, refusal : String, sources : List { label : String, kind : String, id : String, excerpt : String } }


{-| `line` is the one the options are for; "" when nothing is missing.
-}
type alias Plan =
    { id : String
    , revision : Int
    , number : String
    , customer : String
    , exception : String
    , warehouse : String
    , missing : List Line
    , line : String
    , margin : Maybe Money
    , options : List Option
    , suggestions : List Suggestion
    , approval : Maybe Approval.Approval
    , change : String
    , changeStatus : String
    , canChange : Bool
    , canReview : Bool
    , canTransfer : Bool
    , canBuy : Bool
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


text : String -> Decoder String
text name =
    D.field name D.string


int : String -> Decoder Int
int name =
    D.field name D.int


bool : String -> Decoder Bool
bool name =
    D.field name D.bool


money : String -> Decoder (Maybe Money)
money name =
    D.field name (D.nullable (Money.minorDecoder Money.nok))


decoder : Decoder Plan
decoder =
    D.succeed Plan
        |> andMap (text "id")
        |> andMap (int "revision")
        |> andMap (text "number")
        |> andMap (text "customer")
        |> andMap (text "exception")
        |> andMap (text "warehouse")
        |> andMap (D.field "missing" (D.list (D.map7 Line (text "id") (text "product") (text "productTitle") (text "site") (int "quantity") (int "short") (text "due"))))
        |> andMap (text "line")
        |> andMap (money "margin")
        |> andMap (D.field "options" (D.list optionDecoder))
        |> andMap (D.field "suggestions" (D.list suggestionDecoder))
        |> andMap (D.field "approval" (D.nullable Approval.decoder))
        |> andMap (text "change")
        |> andMap (text "changeStatus")
        |> andMap (bool "canChange")
        |> andMap (bool "canReview")
        |> andMap (bool "canTransfer")
        |> andMap (bool "canBuy")


optionDecoder : Decoder Option
optionDecoder =
    D.succeed Option
        |> andMap (text "id")
        |> andMap (bool "possible")
        |> andMap (text "source")
        |> andMap (text "date")
        |> andMap (int "onTime")
        |> andMap (int "late")
        |> andMap (money "extra")
        |> andMap (money "margin")
        |> andMap (bool "change")


suggestionDecoder : Decoder Suggestion
suggestionDecoder =
    D.map6 Suggestion
        (text "id")
        (text "revision")
        (text "subject")
        (text "before")
        (text "refusal")
        (D.field "sources" (D.list (D.map4 (\label kind id excerpt -> { label = label, kind = kind, id = id, excerpt = excerpt }) (text "label") (text "kind") (text "id") (text "excerpt"))))
