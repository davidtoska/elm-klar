module Page.ListKit exposing (answered, choice, daysOf, exportUrl, follow, followRule, frame, link, newButton, newDays, newPeriod, queryOfView, searchFrom, searchTo, showDays)

{-| What the four list screens share: asking the server for a page and writing the list's
query into the address (`/journal?sort=-date&page=2`), and the page frame.
-}

import Context exposing (Context)
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Route exposing (Route)
import Transport
import Ui exposing (Effect(..))
import Url
import Url.Builder


{-| Turn a step of the list into a command and, when the step asks the server, into the
address that describes the list now. `params` are the page's own filters.
-}
follow :
    { path : String
    , route : Route
    , params : List ( String, String )
    , decoder : Decoder row
    , toList : ServerList.Msg row -> msg
    , toAnswer : ServerList.Request -> Result Remote.Problem (ServerList.Answer row) -> msg
    }
    -> ServerList.Step Int row
    -> ( ServerList.State Int row, Cmd msg, Effect )
follow config step =
    followIn config.params config step


{-| The same for a list whose filters are the filter bar's rule: `params` go to the server, and the
address says the rule (the list writes it), not the parameters.
-}
followRule :
    { path : String
    , route : Route
    , params : List ( String, String )
    , decoder : Decoder row
    , toList : ServerList.Msg row -> msg
    , toAnswer : ServerList.Request -> Result Remote.Problem (ServerList.Answer row) -> msg
    }
    -> ServerList.Step Int row
    -> ( ServerList.State Int row, Cmd msg, Effect )
followRule config step =
    followIn [] config step


followIn :
    List ( String, String )
    ->
        { path : String
        , route : Route
        , params : List ( String, String )
        , decoder : Decoder row
        , toList : ServerList.Msg row -> msg
        , toAnswer : ServerList.Request -> Result Remote.Problem (ServerList.Answer row) -> msg
        }
    -> ServerList.Step Int row
    -> ( ServerList.State Int row, Cmd msg, Effect )
followIn inAddress config step =
    ( step.state
    , Cmd.batch
        (Cmd.map config.toList step.cmd
            :: List.map
                (\request ->
                    Transport.sendPlain
                        (KlarApi.get
                            ("/api/" ++ config.path ++ Url.Builder.toQuery (KlarApi.listParams (\_ -> own config.params) request))
                            (KlarApi.pageDecoder config.decoder)
                        )
                        (config.toAnswer request)
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        NoEffect

      else
        ReplaceUrl (Route.href config.route ++ queryOf inAddress (ServerList.toQueryString step.state))
    )


{-| The page's own filters as parameters; an empty one is not sent.
-}
own : List ( String, String ) -> List Url.Builder.QueryParameter
own params =
    params
        |> List.filter (\( _, value ) -> value /= "")
        |> List.map (\( name, value ) -> Url.Builder.string name value)


{-| The CSV of the list as it is: the same filters, search and order as on the screen, no page.
-}
exportUrl : String -> List ( String, String ) -> ServerList.State Int row -> String
exportUrl path params list =
    "/api/" ++ path ++ "/export.csv" ++ Url.Builder.toQuery (own params ++ KlarApi.queryParams (ServerList.query list))


queryOf : List ( String, String ) -> String -> String
queryOf params list =
    let
        pageOwn =
            params
                |> List.filter (\( _, value ) -> value /= "")
                |> List.map (\( name, value ) -> name ++ "=" ++ value)
                |> String.join "&"

        joined =
            [ list, pageOwn ] |> List.filter (not << String.isEmpty) |> String.join "&"
    in
    if String.isEmpty joined then
        ""

    else
        "?" ++ joined


{-| The search of a table whose rows are all here, from the address (`search=`, as a server list
writes it). A table that shows it already is left as it is.
-}
searchFrom : String -> Table.State id -> Table.State id
searchFrom query table =
    let
        wanted =
            pairs query |> List.filter (\( name, _ ) -> name == "search") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    if wanted == (Table.query table).search then
        table

    else
        Table.setSearch wanted table


{-| Writes the address when a step of such a table changed its search.
-}
searchTo : (String -> String) -> Table.State id -> Table.State id -> Effect
searchTo address before after =
    if (Table.query after).search == (Table.query before).search then
        NoEffect

    else
        ReplaceUrl (address (Table.query after).search)


{-| The value of a parameter in an address when it is one of these, else the first of them.
-}
choice : String -> String -> List String -> String -> String
choice name first others query =
    pairs query
        |> List.filter (\( n, value ) -> n == name && List.member value (first :: others))
        |> List.head
        |> Maybe.map Tuple.second
        |> Maybe.withDefault first


{-| The two days of a period field as they stand in an address, "" for one that is not given.
-}
daysOf : DateRangePicker.State -> ( String, String )
daysOf range =
    let
        day =
            Maybe.map Date.toIso >> Maybe.withDefault ""
    in
    ( day (DateRangePicker.from range), day (DateRangePicker.to range) )


{-| The days to filter by after a step of the period field, when they are others than `now`. One day
may stand alone; a period the field refuses (its message says why) filters nothing. The field takes
its refusal back at the first key in either day, so the order of the days is asked for here as well.
-}
newDays : ( String, String ) -> DateRangePicker.State -> Maybe ( String, String )
newDays now range =
    let
        ( from, to ) =
            daysOf range

        turned =
            from /= "" && to /= "" && from > to
    in
    if DateRangePicker.isValid range && not turned && ( from, to ) /= now then
        Just ( from, to )

    else
        Nothing


{-| `newDays` for a report, which always has both days: one alone waits for the other. `now` is the
period on the screen, which the address need not name.
-}
newPeriod : ( String, String ) -> DateRangePicker.State -> Maybe ( String, String )
newPeriod now range =
    case newDays now range of
        Just ( "", _ ) ->
            Nothing

        Just ( _, "" ) ->
            Nothing

        days ->
            days


{-| The field shows these days. One that does already is left as it is, since the address comes back
while the person is typing the other day; and the days go in as text, since one may stand alone.
-}
showDays : Settings -> ( String, String ) -> DateRangePicker.State -> DateRangePicker.State
showDays settings ( from, to ) range =
    if daysOf range == ( from, to ) then
        range

    else
        DateRangePicker.clear range
            |> DateRangePicker.setText { from = from, to = to }
            |> DateRangePicker.setLimits [ DateRangePicker.settings settings ]


pairs : String -> List ( String, String )
pairs text =
    text
        |> String.split "&"
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ name, value ] ->
                        Url.percentDecode value |> Maybe.map (Tuple.pair name)

                    _ ->
                        Nothing
            )


{-| The step an answer of the server leads to; `Nothing` for a 401, which ends the session.
-}
answered :
    ServerList.Request
    -> Result Remote.Problem (ServerList.Answer row)
    -> ServerList.State Int row
    -> Maybe (ServerList.Step Int row)
answered request result state =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
                Nothing

            else
                Just (ServerList.update (ServerList.got request result) state)

        Ok _ ->
            Just (ServerList.update (ServerList.got request result) state)


link : Settings -> Route -> String -> Html msg
link settings route label =
    Link.view [ Link.settings settings ] (Link.internal (Route.href route)) label


{-| The "New ..." button, when the user may post.
-}
newButton : Context -> String -> Route -> String -> List (Html msg)
newButton context permission route label =
    if Context.can context permission then
        [ Button.view
            [ Button.primary
            , Button.icon Icon.plus
            , Button.href (Link.internal (Route.href route))
            , Button.settings context.settings
            ]
            label
        ]

    else
        []


frame : Context -> { title : String, intro : String, actions : List (Html msg) } -> Html msg -> Html msg
frame context config body =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader context.settings { title = config.title, subtitle = config.intro, back = Nothing, actions = config.actions, badges = [] }
        , body
        ]


{-| What a saved view says about the table (search, sort, page size), as address parameters, for
the list that applies it; nothing for a view saved before views kept the query.
-}
queryOfView : Maybe SavedViews.SavedView -> ServerList.State Int row -> List ( String, String )
queryOfView active list =
    case active |> Maybe.andThen .query of
        Just query ->
            ServerList.mapTable (Table.setQuery { query | page = 1 }) list
                |> .state
                |> ServerList.toQueryString
                |> pairs

        Nothing ->
            []
