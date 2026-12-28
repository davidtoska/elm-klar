module Api exposing
    ( Department
    , DepartmentDetail
    , DepartmentInfo
    , Page
    , andMap
    , choiceParams
    , departmentDecoder
    , departmentDetailDecoder
    , departmentsDecoder
    , download
    , get
    , listUrl
    , moment
    , optional
    , pageDecoder
    , rangeParams
    , upload
    , write
    , writeAnew
    )

{-| What the application asks the server for: `Klar.Api` in the language of the screen, the upload
of a file, the addresses of the lists, and JSON that several pages read.
-}

import Browser.Navigation as Nav
import Http
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time
import Transport
import Url.Builder


{-| A moment in JSON is Unix milliseconds, in a field named `at` or ending in `At`.
This is the one decoder for it; text is never turned into a moment.
-}
moment : Decoder Time.Posix
moment =
    D.map Time.millisToPosix D.int


type alias Page a =
    { items : List a, total : Int, page : Int, pageSize : Int }


type alias Department =
    { id : Int, name : String, parentId : Int, headName : String, employeeCount : Int, depth : Int }


type alias DepartmentInfo =
    { id : Int, name : String, parentId : Int, headId : Int, headName : String, costCenter : String, employeeCount : Int }


type alias DepartmentDetail =
    { department : DepartmentInfo, children : List DepartmentInfo }



-- Decoders


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


optional : String -> Decoder a -> Decoder (Maybe a)
optional name decoder =
    D.maybe (D.field name decoder)


pageDecoder : Decoder a -> Decoder (Page a)
pageDecoder item =
    D.map4 Page (D.field "items" (D.list item)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


departmentDecoder : Decoder Department
departmentDecoder =
    D.map6 Department
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "parentId" D.int)
        (D.field "headName" D.string)
        (D.field "employeeCount" D.int)
        (D.oneOf [ D.field "depth" D.int, D.succeed 0 ])


departmentsDecoder : Decoder (List Department)
departmentsDecoder =
    D.field "items" (D.list departmentDecoder)


departmentInfoDecoder : Decoder DepartmentInfo
departmentInfoDecoder =
    D.map7 DepartmentInfo
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "parentId" D.int)
        (D.field "headId" D.int)
        (D.field "headName" D.string)
        (D.field "costCenter" D.string)
        (D.field "employeeCount" D.int)


departmentDetailDecoder : Decoder DepartmentDetail
departmentDetailDecoder =
    D.map2 DepartmentDetail (D.field "department" departmentInfoDecoder) (D.field "children" (D.list departmentInfoDecoder))



-- Requests


{-| A read. Every request, this one too, says the language of the screen, so the server's messages
follow the chosen locale before any preference has reached it.
-}
get : Locale -> String -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
get locale path decoder =
    Transport.send locale (KlarApi.get path decoder)


{-| A write that must not run twice: the same body, sent again after an answer that was lost, is the same
write, and the server gives the first answer again. That holds until an answer comes, also when the state has
been set back in between. So what can be done, undone and done again needs something that tells the two apart:
the `event` or the `version` the person saw in the body, or `KlarApi.newKeys` when a dialog is opened. The page takes
the `KlarApi.Reply` in with `KlarApi.settle`.
-}
write : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
write locale what decoder toMsg keys =
    KlarApi.write what decoder keys |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| A write that says how things shall be and does no harm twice: every press is a new one.
-}
writeAnew : Locale -> { method : String, url : String, body : Maybe E.Value } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeAnew locale what decoder toMsg keys =
    KlarApi.writeAnew what decoder keys |> Tuple.mapSecond (\request -> Transport.send locale request toMsg)


{-| A file with its fields as `multipart/form-data`. `about` is what the server compares a repeated
key with, without the bytes. `tracker` names the transfer for its progress and for `Http.cancel`; the
time limit is longer than for the other requests, for a slow line.
-}
upload : Locale -> { url : String, about : E.Value, tracker : String, parts : List Http.Part } -> Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
upload locale file decoder toMsg keys =
    KlarApi.write { method = "POST", url = file.url, body = Just file.about } decoder keys
        |> Tuple.mapSecond
            (\request ->
                Http.request
                    { method = request.method
                    , headers = Http.header "Accept-Language" (Locale.toCode locale) :: List.map (\( name, value ) -> Http.header name value) request.headers
                    , url = request.url
                    , body = Http.multipartBody file.parts
                    , expect =
                        Http.expectStringResponse
                            (\result ->
                                case result of
                                    Ok reply ->
                                        toMsg reply

                                    Err reply ->
                                        toMsg reply
                            )
                            (Transport.answerOf >> request.read >> Ok)
                    , timeout = Just 120000
                    , tracker = Just file.tracker
                    }
            )


{-| A file the server sends with `Content-Disposition: attachment`: the page stays.
-}
download : String -> Cmd msg
download =
    Nav.load



-- Lists


{-| The address of one page of a server list: what `KlarApi.listParams` makes of the list's request,
and the filters the page took from the rule. An empty filter is left out.
-}
listUrl : String -> List ( String, String ) -> ServerList.Request -> String
listUrl path filters asked =
    Url.Builder.absolute [ "api", path ]
        (KlarApi.listParams
            (\_ ->
                List.filter (\( _, value ) -> value /= "") filters
                    |> List.map (\( name, value ) -> Url.Builder.string name value)
            )
            asked
        )


{-| One comma-separated parameter per choice field of the filter bar, read with `Rule.valuesOf`.
-}
choiceParams : List (Rule.Field row) -> List String -> ServerList.Request -> List ( String, String )
choiceParams fields names asked =
    List.filterMap
        (\name ->
            Rule.valuesOf fields name asked.rule
                |> Maybe.map (\values -> ( name, String.join "," values ))
        )
        names


{-| `from` and `to` of a date field limited by "between" in the filter bar. A half-typed
condition asks for nothing.
-}
rangeParams : String -> ServerList.Request -> List ( String, String )
rangeParams field asked =
    case conditionOn field asked.rule of
        Just condition ->
            case ( condition.operator, condition.values ) of
                ( Rule.Between, [ from, to ] ) ->
                    if String.length from == 10 && String.length to == 10 then
                        [ ( "from", from ), ( "to", to ) ]

                    else
                        []

                _ ->
                    []

        Nothing ->
            []


conditionOn : String -> Rule.Rule -> Maybe Rule.Condition
conditionOn field rule =
    case rule of
        Rule.ConditionRule condition ->
            if condition.field == field then
                Just condition

            else
                Nothing

        Rule.GroupRule group ->
            if group.negated then
                Nothing

            else
                List.filterMap (conditionOn field) group.children |> List.head
