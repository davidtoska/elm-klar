module Page.Logs.Patterns exposing (Model, Msg, init, names, picked, refilter, show, shown, update, view)

{-| The lines of the log explorer grouped by what wrote them (slice X9): "GET /api/v1/items/\* 200 in \*ms", how many,
since when. A row is a filter: the page puts the pattern in the rule and goes back to the lines.
-}

import Api
import Api.Logs as Logs exposing (Pattern)
import Context exposing (Context)
import Copy.Logs as LogCopy
import Copy.Tail as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Ids as Ids
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Page.Logs.Filter exposing (levelTone)
import Time
import Ui


type alias Model =
    { visible : Bool
    , rows : Remote (List Pattern)
    , rowsFor : String
    , path : String
    , table : Table.State String
    , names : Dict String String
    }


type Msg
    = Got String (Result Remote.Problem (List Pattern))
    | TableMsg Table.Msg
    | Picked Pattern
    | Retry


init : Model
init =
    { visible = False, rows = Remote.Loading, rowsFor = "", path = "", table = Table.init "log-patterns", names = Dict.empty }


shown : Model -> Bool
shown model =
    model.visible


{-| The patterns seen so far, number and text: what a chip of the filter bar is called.
-}
names : Model -> List ( String, String )
names model =
    Dict.toList model.names


show : Context -> Bool -> Model -> ( Model, Cmd Msg )
show ctx visible model =
    load ctx visible { model | visible = visible }


{-| The list's filter is another one; `needed` when the filter names a pattern whose text is not known yet.
-}
refilter : Context -> Bool -> String -> Model -> ( Model, Cmd Msg )
refilter ctx needed path model =
    load ctx (model.visible || (needed && Dict.isEmpty model.names)) { model | path = path }


load : Context -> Bool -> Model -> ( Model, Cmd Msg )
load ctx wanted model =
    if not wanted || model.path == "" || model.path == model.rowsFor then
        ( model, Cmd.none )

    else
        ( { model | rowsFor = model.path, rows = Remote.refresh model.rows }
        , Api.get (Settings.locale ctx.settings) model.path Logs.patternsDecoder (Got model.path)
        )


picked : Msg -> Maybe String
picked msg =
    case msg of
        Picked pattern ->
            Just pattern.pattern

        _ ->
            Nothing


{-| The third value is True when the session ended.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Got path result ->
            if path /= model.rowsFor then
                ( model, Cmd.none, False )

            else
                case Api.settle model.rows (unlessRefused result) of
                    ( rows, ended ) ->
                        ( { model
                            | rows = rows
                            , names = List.foldl (\p -> Dict.insert p.pattern p.text) model.names (Remote.withDefault [] rows)
                          }
                        , Cmd.none
                        , ended
                        )

        TableMsg inner ->
            Table.update inner model.table |> (\( t, cmd ) -> ( { model | table = t }, Cmd.map TableMsg cmd, False ))

        Picked _ ->
            ( { model | visible = False }, Cmd.none, False )

        Retry ->
            load ctx True { model | rowsFor = "" } |> (\( m, cmd ) -> ( m, cmd, False ))


{-| A search that was not understood has no patterns; the page says what is wrong with it.
-}
unlessRefused : Result Remote.Problem (List Pattern) -> Result Remote.Problem (List Pattern)
unlessRefused result =
    case result of
        Err failure ->
            if Remote.kind failure == Remote.validation then
                Ok []

            else
                result

        Ok _ ->
            result


view : Context -> Bool -> Model -> Html Msg
view ctx narrow model =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId

        moment =
            Time.millisToPosix >> Ui.timeText ctx.settings

        level =
            Table.badge (id "level") (LogCopy.columnLevel l) (\p -> ( levelTone p.level, p.level )) [ Table.width 96 ]

        pattern =
            Table.text (id "pattern") (Copy.columnPattern l) .text [ Table.minWidth 220 ]

        count =
            Table.int (id "count") (Copy.columnCount l) .count [ Table.width 90 ]
    in
    Table.view TableMsg
        [ Table.columns
            (if narrow then
                [ pattern, count ]

             else
                [ level
                , pattern
                , count
                , Table.text (id "last") (Copy.columnLast l) (.last >> moment) [ Table.width 150 ]
                , Table.text (id "first") (Copy.columnFirst l) (.first >> moment) [ Table.width 150 ]
                , Table.int (id "services") (Copy.columnServices l) .services [ Table.width 100 ]
                , Table.text (id "sample") (Copy.columnSample l) .sample [ Table.minWidth 260 ]
                ]
            )
        , Table.remote model.rows
        , Table.rowId Ids.string .pattern
        , Table.rowLabel .text
        , Table.ariaLabel (Copy.patternsAria l)
        , Table.onRowClick Picked
        , Table.onRetry Retry
        , Table.maxHeight 520
        , Table.settings ctx.settings
        ]
        model.table
