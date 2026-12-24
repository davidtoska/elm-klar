module Listing exposing (Model, Msg(..), Out, enter, init, param, search, update)

{-| The model and the messages of a list page over `P/{kind}`: a `ServerList` whose search, sort,
page and own parameters (`Narrowed.names`) live in the address. A page gives the row decoder and
the view; the pages from H30 on use it instead of a copy of `Page.Customers`.
-}

import Api exposing (Failure)
import Api.Records exposing (Action)
import Json.Decode as D exposing (Decoder)
import Klar.ServerList as ServerList
import Klar.Table as Table
import Narrowed
import Url.Builder


type alias Model row =
    { kind : String, list : ServerList.State String row, asked : Bool, create : Maybe Action }


type Msg row
    = ListMsg (ServerList.Msg row)
    | Answered ServerList.Request (Result Failure ( ServerList.Answer row, Maybe Action ))
    | SetParam String String
    | ClearFilters


{-| The query the address should carry now, or that the session ended.
-}
type alias Out =
    Result () (Maybe String)


init : String -> ( String, Table.Direction ) -> Model row
init kind ( column, direction ) =
    { kind = kind
    , list =
        (ServerList.init kind []).state
            |> ServerList.setParamNames (Narrowed.names kind)
            |> ServerList.setDefaultSort [ ( Table.columnId column, direction ) ]
            |> .state
    , asked = False
    , create = Nothing
    }


{-| The id of the search box.
-}
search : String -> String
search kind =
    kind ++ "-search"


enter : Decoder row -> (String -> String) -> String -> Model row -> ( Model row, Cmd (Msg row), Out )
enter row scope query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow row
        scope
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


update : Decoder row -> (String -> String) -> Msg row -> Model row -> ( Model row, Cmd (Msg row), Out )
update row scope msg model =
    case msg of
        ListMsg inner ->
            follow row scope model (ServerList.update inner model.list)

        Answered request (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Err () )

            else
                follow row scope model (ServerList.update (ServerList.got request (Err (Api.failureProblem failure))) model.list)

        Answered request (Ok ( answer, create )) ->
            follow row scope { model | create = create } (ServerList.update (ServerList.got request (Ok answer)) model.list)

        SetParam name value ->
            follow row scope model (ServerList.setParams (( name, value ) :: List.filter (\( n, _ ) -> n /= name) (ServerList.params model.list)) model.list)

        ClearFilters ->
            follow row scope model (ServerList.fromQueryString "" model.list)


follow : Decoder row -> (String -> String) -> Model row -> ServerList.Step String row -> ( Model row, Cmd (Msg row), Out )
follow row scope model step =
    ( { model | list = step.state, asked = model.asked || not (List.isEmpty step.requests) }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map (\request -> Api.get (scope (requestPath model.kind request)) (answerDecoder row) (Answered request)) step.requests
        )
    , Ok
        (if List.isEmpty step.requests then
            Nothing

         else
            Just (ServerList.toQueryString step.state)
        )
    )


requestPath : String -> ServerList.Request -> String
requestPath kind request =
    case Narrowed.parameters request.params of
        [] ->
            Api.listUrl kind request.query

        own ->
            Api.listUrl kind request.query ++ "&" ++ String.dropLeft 1 (Url.Builder.toQuery own)


answerDecoder : Decoder row -> Decoder ( ServerList.Answer row, Maybe Action )
answerDecoder row =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (D.field "items" (D.list row))
        (D.field "total" D.int)
        (D.maybe (D.field "create" Api.Records.actionDecoder))


{-| The value of one of the page's own parameters, "" when it is not set.
-}
param : String -> Model row -> String
param name model =
    ServerList.params model.list |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
