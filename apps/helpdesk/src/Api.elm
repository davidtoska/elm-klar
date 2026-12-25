module Api exposing
    ( Customer
    , CustomerDetail
    , Failure
    , Organisation
    , Page
    , SlaPreview
    , customer
    , customerDetail
    , empty
    , error
    , expired
    , fieldProblem
    , get
    , listUrl
    , maybeMoment
    , moment
    , organisation
    , page
    , slaPreview
    , toProblem
    , toSubmission
    , upload
    , write
    )

{-| The HTTP boundary: the requests to the Go server, the shared decoders and the list
address. Every failure becomes one `Failure`; a write always carries an `Idempotency-Key`;
every request carries `Accept-Language` from the person's locale, so the server's
messages come back in the language the screen shows. The tickets are in `Api.Tickets`,
the people in `Api.Session`.
-}

import Copy.Names as Names
import Dict exposing (Dict)
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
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


{-| What a failed request tells: the status, the stable code, a message and the
messages of fields, keyed by the JSON field name.
-}
type alias Failure =
    { status : Int
    , code : String
    , message : String
    , fields : Dict String String
    , problem : Remote.Problem
    }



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


{-| A read. The locale goes out as `Accept-Language`.
-}
get : Locale -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
get l path decoder receive =
    send l "GET" [] path Http.emptyBody decoder receive


{-| A write (POST, PUT, DELETE). The key lets the server answer a repeat with the first
reply. Sign-in passes an empty key: it is the one write the server takes without one.
-}
write : Locale -> String -> String -> String -> E.Value -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
write l method key path body decoder receive =
    send l
        method
        (if key == "" then
            []

         else
            [ Http.header "Idempotency-Key" key ]
        )
        path
        (Http.jsonBody body)
        decoder
        receive


{-| Send files: a multipart form with its own key. The tracker names the request, for
`Http.track` (the bytes sent) and `Http.cancel`. A file gets two minutes, not the fifteen
seconds of the other requests.
-}
upload : Locale -> String -> String -> String -> List Http.Part -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
upload l key tracker path parts decoder receive =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Accept-Language" (Locale.toCode l), Http.header "Idempotency-Key" key ]
        , url = path
        , body = Http.multipartBody parts
        , expect = Http.expectStringResponse receive (resolve l decoder)
        , timeout = Just 120000
        , tracker = Just tracker
        }


{-| The problem of a failure that has no form field to stand on: with the server's text for
that field when it refused one, else as it is.
-}
fieldProblem : String -> Failure -> Remote.Problem
fieldProblem name failed =
    case Dict.get name failed.fields of
        Just text ->
            Remote.withDetail text failed.problem

        Nothing ->
            failed.problem


{-| The session is gone: the page hands the person back to the sign-in screen.
-}
expired : Failure -> Bool
expired failed =
    failed.status == 401


send : Locale -> String -> List Http.Header -> String -> Http.Body -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
send l method headers path body decoder receive =
    Http.request
        { method = method
        , headers = Http.header "Accept-Language" (Locale.toCode l) :: headers
        , url = path
        , body = body
        , expect = Http.expectStringResponse receive (resolve l decoder)
        , timeout = Just 15000
        , tracker = Nothing
        }


failure : Remote.Kind -> Int -> String -> String -> Dict String String -> Failure
failure kind status code text fields =
    { status = status
    , code = code
    , message = text
    , fields = fields
    , problem =
        Remote.problem kind
            |> Remote.withDetail text
            |> (if status >= 500 then
                    -- What a person reads aloud to support; "notFound" says nothing the text does not.
                    Remote.withCode code

                else
                    identity
               )
    }


{-| Keep the answer's JSON in the failure's problem, so a screen can read the server's own
members (`Remote.extension "current"`) without asking again.
-}
withBody : String -> Failure -> Failure
withBody body failed =
    case D.decodeString D.value body of
        Ok value ->
            { failed | problem = Remote.withBody value failed.problem }

        Err _ ->
            failed


{-| A 422 is the server's message per field; anything else is a failure of the whole request.
-}
toSubmission : Failure -> Submission.Error
toSubmission cause =
    if cause.status == 422 then
        Submission.Rejected (Dict.toList cause.fields |> List.map (\( name, text ) -> { field = name, message = text }))

    else
        Submission.Failed cause.problem


{-| The problem the library's views show for this failure.
-}
toProblem : Failure -> Remote.Problem
toProblem failed =
    failed.problem


error : Remote.Kind -> String -> Failure
error kind text =
    failure kind 0 "client" text Dict.empty


{-| The address of a server list: the server's own parameters for a `ServerList.Request`.
Search, sort, page and size are the same for every list; `fields` are the filter bar's
fields and `filterIds` the ones sent as a parameter of the same name.
-}
listUrl : String -> List (Rule.Field row) -> List String -> List Builder.QueryParameter -> ServerList.Request -> String
listUrl path fields filterIds extra request =
    let
        query =
            request.query

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Builder.string "q" (String.trim query.search) ]

        sort =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Builder.string "sort" (Table.columnName column)
                    , Builder.string "dir"
                        (if direction == Table.Ascending then
                            "asc"

                         else
                            "desc"
                        )
                    ]

                [] ->
                    []

        filter name =
            case Rule.valuesOf fields name request.rule of
                Just ((_ :: _) as values) ->
                    [ Builder.string name (String.join "," values) ]

                _ ->
                    []
    in
    Builder.absolute [ "api", path ]
        (Builder.int "page" query.page
            :: Builder.int "pageSize" query.pageSize
            :: search
            ++ sort
            ++ List.concatMap filter filterIds
            ++ extra
        )


{-| A refusal names the permission the role lacks by its code; the reader gets its name.
-}
permissionInWords : Locale -> Int -> String -> String
permissionInWords l status text =
    if status == 403 then
        List.foldl (\code -> String.replace (" " ++ code ++ ".") (Locale.pick l { nb = " «" ++ Names.permission l code ++ "».", en = " \"" ++ Names.permission l code ++ "\"." })) text Names.permissions

    else
        text


resolve : Locale -> Decoder a -> Http.Response String -> Result Failure a
resolve l decoder response =
    let
        say nb en =
            Locale.pick l { nb = nb, en = en }
    in
    case response of
        Http.BadUrl_ _ ->
            Err (failure Remote.unknown 0 "badUrl" (say "Adressen til forespørselen er ugyldig." "The request address is invalid.") Dict.empty)

        Http.Timeout_ ->
            Err (failure Remote.timeout 0 "timeout" (say "Tjeneren brukte for lang tid på å svare." "The server took too long to answer.") Dict.empty)

        Http.NetworkError_ ->
            Err (failure Remote.network 0 "network" (say "Fikk ikke kontakt med Helpdesk-tjeneren." "Could not reach the Helpdesk server.") Dict.empty)

        Http.BadStatus_ metadata body ->
            let
                parsed =
                    D.decodeString
                        (D.map3 (\a b c -> ( a, b, c ))
                            (D.field "code" D.string)
                            (D.field "message" D.string)
                            (D.oneOf [ D.field "fields" (D.dict D.string), D.succeed Dict.empty ])
                        )
                        body
                        |> Result.withDefault ( "unknown", say "Tjeneren kunne ikke gjøre det." "The server could not do that.", Dict.empty )

                ( code, text, fields ) =
                    parsed

                kind =
                    case metadata.statusCode of
                        401 ->
                            Remote.unauthorized

                        403 ->
                            Remote.forbidden

                        404 ->
                            Remote.notFound

                        409 ->
                            Remote.conflict

                        422 ->
                            Remote.validation

                        429 ->
                            Remote.tooManyRequests

                        _ ->
                            Remote.server
            in
            Err (withBody body (failure kind metadata.statusCode code (permissionInWords l metadata.statusCode text) fields))

        Http.GoodStatus_ metadata body ->
            D.decodeString decoder
                (if metadata.statusCode == 204 then
                    "null"

                 else
                    body
                )
                |> Result.mapError (\_ -> failure Remote.unknown 0 "badReply" (say "Tjeneren sendte et uventet svar." "The server sent an unexpected reply.") Dict.empty)
