module Page.ListKit exposing (answered, enter, follow, frame, link, queryOf)

{-| What the list screens share: asking the server for a page and writing the list's query
into the address (`/students?sort=number&page=2`), and the page frame.
-}

import Api
import Api.Json
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Route exposing (Route)
import Ui exposing (Effect(..))
import Url


{-| The list where an address says, when the page has filters of its own (`names`, declared with
`ServerList.setParamNames`). `filters` are those filters as the page read them, with the defaults in and unknown
values out, so the server never gets what the controls cannot show.
-}
enter : List String -> List ( String, String ) -> String -> ServerList.State Int row -> ServerList.Step Int row
enter names filters query list =
    let
        others =
            query |> String.split "&" |> List.filter (\part -> part /= "" && not (List.member (part |> String.split "=" |> List.head |> Maybe.withDefault "") names))
    in
    ServerList.fromQueryString (String.join "&" (others ++ List.map (\( name, value ) -> name ++ "=" ++ Url.percentEncode value) filters)) list


{-| Turn a step of the list into a command and, when the step asks the server, into the
address that describes the list now. `params` is what the page adds to the request and the address itself;
filters named with `ServerList.setParamNames` are in the list already.
-}
follow :
    { language : String
    , path : String
    , route : Route
    , params : List ( String, String )
    , decoder : Decoder row
    , toList : ServerList.Msg row -> msg
    , toAnswer : ServerList.Request -> Result Api.Failure (ServerList.Answer row) -> msg
    }
    -> ServerList.Step Int row
    -> ( ServerList.State Int row, Cmd msg, Effect )
follow config step =
    ( step.state
    , Cmd.batch
        (Cmd.map config.toList step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { language = config.language
                        , method = "GET"
                        , path = Api.listUrlWith config.path config.params request
                        , key = ""
                        , body = Nothing
                        , decoder = Api.Json.answer config.decoder
                        , toMsg = config.toAnswer request
                        }
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        NoEffect

      else
        ReplaceUrl (Route.href config.route ++ queryOf config.params (ServerList.toQueryString step.state))
    )


queryOf : List ( String, String ) -> String -> String
queryOf params list =
    let
        own =
            params
                |> List.filter (\( _, value ) -> value /= "")
                |> List.map (\( name, value ) -> name ++ "=" ++ value)
                |> String.join "&"

        joined =
            [ list, own ] |> List.filter (not << String.isEmpty) |> String.join "&"
    in
    if String.isEmpty joined then
        ""

    else
        "?" ++ joined


{-| The step an answer of the server leads to; `Nothing` for a 401, which ends the session.
-}
answered :
    ServerList.Request
    -> Result Api.Failure (ServerList.Answer row)
    -> ServerList.State Int row
    -> Maybe (ServerList.Step Int row)
answered request result state =
    case result of
        Err failure ->
            if failure.status == 401 then
                Nothing

            else
                Just (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) state)

        Ok answer ->
            Just (ServerList.update (ServerList.got request (Ok answer)) state)


link : Settings -> Route -> String -> Html msg
link settings route label =
    Link.view [ Link.settings settings ] (Link.internal (Route.href route)) label


frame : { title : String, intro : String, actions : List (Html msg) } -> Html msg -> Html msg
frame config body =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader { title = config.title, subtitle = config.intro, back = Nothing, actions = config.actions, badges = [] }
        , body
        ]
