module Api exposing
    ( Customer
    , CustomerDetail
    , Organisation
    , Page
    , SlaPreview
    , behind
    , customer
    , customerDetail
    , empty
    , filterParams
    , get
    , maybeMoment
    , message
    , moment
    , newKeys
    , organisation
    , page
    , parts
    , query
    , settle
    , slaPreview
    , write
    , writeAnew
    )

{-| What the requests to the Go server share: the decoders of the records that many pages show, and
`Klar.Api` in the language of the settings. A page keeps a `Klar.Api.Keys` in its state for the writes
it makes; `write` and `writeAnew` give the next one back with the command. The tickets are in
`Api.Tickets`, the people in `Api.Session`.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Rule)
import Time
import Transport
import Url.Builder as Builder


type alias Customer =
    { id : Int, orgId : Int, org : String, name : String, email : String, phone : String, language : String, tickets : Int, open : Int, notes : String, blocked : Bool, version : Int, createdAt : Time.Posix, lastContactAt : Maybe Time.Posix }


{-| The customer page: the row and the numbers of its tiles (average rating, how many ratings, the share of tickets reopened).
-}
type alias CustomerDetail =
    { customer : Customer, csatAverage : Maybe Float, csatCount : Int, reopenRate : Float }


type alias Organisation =
    { id : Int
    , name : String
    , plan : String
    , domain : String
    , customers : Int
    , tickets : Int
    , open : Int
    , mrr : Money
    , breached : Int
    , csat : Maybe Float
    , accountManagerId : Maybe Int
    , accountManager : Maybe String
    }


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }



-- DECODERS


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    D.map2 (|>) (D.field name decoder)


{-| A moment: Unix milliseconds in a field named `at` or ending in `At` (COMMON 1.11).
-}
moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


maybeMoment : Decoder (Maybe Time.Posix)
maybeMoment =
    D.nullable moment


customer : Decoder Customer
customer =
    D.succeed Customer
        |> field "id" D.int
        |> field "orgId" D.int
        |> field "org" D.string
        |> field "name" D.string
        |> field "email" D.string
        |> field "phone" D.string
        |> field "language" D.string
        |> field "tickets" D.int
        |> field "open" D.int
        |> field "notes" D.string
        |> field "blocked" D.bool
        |> field "version" D.int
        |> field "createdAt" moment
        |> field "lastContactAt"
            (moment
                |> D.map
                    (\t ->
                        if Time.posixToMillis t == 0 then
                            Nothing

                        else
                            Just t
                    )
            )


customerDetail : Decoder CustomerDetail
customerDetail =
    D.map4 CustomerDetail
        customer
        (D.field "csatAverage" (D.nullable D.float))
        (D.field "csatCount" D.int)
        (D.field "reopenRate" D.float)


{-| What `GET /api/sla/preview` says: the plan that would apply and the first response due time
(or that it is met at creation, for phone and chat).
-}
type alias SlaPreview =
    { planName : String
    , calendar : String
    , firstResponseDueAt : Maybe Time.Posix
    , firstResponseMet : Bool
    , resolutionDueAt : Time.Posix
    }


slaPreview : Decoder SlaPreview
slaPreview =
    D.succeed SlaPreview
        |> field "planName" D.string
        |> field "calendar" D.string
        |> field "firstResponseDueAt" maybeMoment
        |> field "firstResponseMet" D.bool
        |> field "resolutionDueAt" moment


organisation : Decoder Organisation
organisation =
    D.field "currency" D.string
        |> D.andThen
            (\code ->
                D.succeed Organisation
                    |> field "id" D.int
                    |> field "name" D.string
                    |> field "plan" D.string
                    |> field "domain" D.string
                    |> field "customers" D.int
                    |> field "tickets" D.int
                    |> field "open" D.int
                    |> field "mrrMinor" (Money.minorDecoder (Money.currency code |> Maybe.withDefault Money.nok))
                    |> field "breached" D.int
                    |> field "csat" (D.nullable D.float)
                    |> field "accountManagerId" (D.nullable D.int)
                    |> field "accountManager" (D.nullable D.string)
            )


page : Decoder a -> Decoder (Page a)
page item =
    D.map4 Page (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


empty : Decoder ()
empty =
    D.succeed ()



-- REQUESTS


get : Locale -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get l url decoder =
    Transport.send l (KlarApi.get url decoder)


{-| A question that needs a body, and the two sign-ins: `POST` without a key.
-}
query : Locale -> String -> E.Value -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
query l url body decoder =
    Transport.send l (KlarApi.query url body decoder)


{-| A write that adds something, or that carries the version its own change raises, with the keys of a
page's state. The same write sent again after a lost answer keeps its key.
-}
write : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
write l what decoder toMsg state =
    KlarApi.write what decoder state.keys
        |> Tuple.mapBoth (\keys -> { state | keys = keys }) (\request -> Transport.send l request toMsg)


{-| A write that says how something shall be and may be done twice: a new key at every press.
-}
writeAnew : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Cmd msg )
writeAnew l what decoder toMsg state =
    KlarApi.writeAnew what decoder state.keys
        |> Tuple.mapBoth (\keys -> { state | keys = keys }) (\request -> Transport.send l request toMsg)


{-| The answer to a write, and the state with the keys that go on.
-}
settle : KlarApi.Reply a -> { state | keys : KlarApi.Keys } -> ( { state | keys : KlarApi.Keys }, Result Remote.Problem a )
settle reply state =
    KlarApi.settle reply state.keys |> Tuple.mapFirst (\keys -> { state | keys = keys })


{-| A write of the page behind a dialog, or the answer to it, with the keys of `forms`: `newKeys` leaves
them alone, so a write whose answer was lost is still the same write after a dialog was opened.

    Api.behind (Api.write l what decoder toMsg) state

    Api.behind (Api.settle reply) state

-}
behind : ({ keys : KlarApi.Keys } -> ( { keys : KlarApi.Keys }, a )) -> { state | forms : KlarApi.Keys } -> ( { state | forms : KlarApi.Keys }, a )
behind act state =
    act { keys = state.forms } |> Tuple.mapFirst (\behindIt -> { state | forms = behindIt.keys })


{-| Keys that no write has had, for a form that is opened again: what is saved there is a new wish, also
when it reads as the one before. `forms` gives them their names, and keeps the keys of the page behind.
-}
newKeys : { state | keys : KlarApi.Keys, forms : KlarApi.Keys } -> { state | keys : KlarApi.Keys, forms : KlarApi.Keys }
newKeys state =
    let
        ( forms, part ) =
            parts state.forms
    in
    { state | keys = part "form", forms = forms }


{-| Keys for each page of the application or each part of a page, by a short word of its own, so that no
two of them ever send the same key. The first part takes the place of the keys that were given.
-}
parts : KlarApi.Keys -> ( KlarApi.Keys, String -> KlarApi.Keys )
parts keys =
    KlarApi.newKey keys
        |> Tuple.mapSecond
            (\name word ->
                if name == "" then
                    -- no seed: still no key, which the server refuses out loud
                    KlarApi.keys ""

                else
                    KlarApi.keys (name ++ "-" ++ word)
            )


{-| What a failure says in one line: the server's own words, else the title of its kind.
-}
message : Locale -> Remote.Problem -> String
message l problem =
    Remote.detail l problem |> Maybe.withDefault (Remote.title l problem)


{-| The filters of a list for `Klar.Api.listParams`: of the filter bar's `fields`, the ones the server
takes as a parameter of the same name.
-}
filterParams : List (Rule.Field row) -> List String -> Rule -> List Builder.QueryParameter
filterParams fields filterIds rule =
    List.filterMap
        (\name ->
            case Rule.valuesOf fields name rule of
                Just ((_ :: _) as values) ->
                    Just (Builder.string name (String.join "," values))

                _ ->
                    Nothing
        )
        filterIds
