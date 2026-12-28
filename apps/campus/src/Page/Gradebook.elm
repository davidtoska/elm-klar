module Page.Gradebook exposing (init, isDirty, save, update, view)

{-| Screen 21, the scores and the final grades of one section (S16, S17, 5.3, 5.5). This module loads, updates and
saves; `Page.GradebookModel` holds the state and the pure functions, `Page.GradebookView` the view.
-}

import Api
import Api.Scores as Scores exposing (Book, Cell, Row)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.ConflictResolver as ConflictResolver
import Klar.DataGrid as Grid
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Splitter as Splitter
import Klar.Tabs as Tabs
import Page.GradebookConflict as Conflict exposing (Conflict)
import Page.GradebookFinal as Final
import Page.GradebookModel exposing (..)
import Page.GradebookView as View
import Page.TimetableLesson exposing (text)
import Plural
import Ui exposing (Effect(..))


init : Context -> String -> Int -> ( Model, Cmd Msg )
init context nonce id =
    let
        ( final, finalCmd ) =
            Final.init context nonce id
    in
    ( { id = id
      , book = Remote.Loading
      , rows = []
      , grid = Grid.init "gradebook-grid"
      , filter = Nothing
      , unsaved = 0
      , invalid = 0
      , busy = False
      , changed = False
      , failure = Nothing
      , sent = []
      , keys = KlarApi.keys nonce
      , tab = Tabs.init "gradebook-tabs" ScoresTab
      , final = final
      , finalSeen = False
      , split = Splitter.init "gradebook-split" [ Splitter.percent 72, Splitter.percent 28 ]
      , pending = Dict.empty
      , conflict = Nothing
      , resolver = ConflictResolver.init "gradebook-conflict"
      }
    , Cmd.batch [ load context id, Cmd.map FinalMsg finalCmd ]
    )


load : Context -> Int -> Cmd Msg
load context id =
    Ui.get context.settings ("/api/sections/" ++ String.fromInt id ++ "/gradebook") Scores.bookDecoder Got


{-| The application's `LeaveGuard` asks when this is true.
-}
isDirty : Model -> Bool
isDirty model =
    hasTyped model || (model.finalSeen && Final.isDirty model.final)


save : Msg
save =
    Save


startSave : Context -> Model -> ( Model, Cmd Msg, Effect )
startSave context model =
    if canSave context model then
        let
            ( keys, sending ) =
                Api.write
                    { language = Context.language context.settings
                    , method = "PUT"
                    , path = "/api/sections/" ++ String.fromInt model.id ++ "/scores"
                    , body = Just (Encode.object [ ( "cells", Encode.list identity (cellsToSend context model) ) ])
                    , decoder = Scores.bookDecoder
                    , toMsg = Saved
                    }
                    model.keys
        in
        ( { model | busy = True, failure = Nothing, sent = unsavedKeys context model, keys = keys }
        , sending
        , ClearNotices
        )

    else
        ( model, Cmd.none, NoEffect )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    let
        ( next, cmd, effect ) =
            step context msg model
    in
    ( refresh context next, cmd, effect )


step : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
step context msg model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case msg of
        Got result ->
            let
                ( remote, effect ) =
                    Ui.settle model.book result

                loaded =
                    Remote.toMaybe remote
            in
            ( { model | book = remote, rows = loaded |> Maybe.map .rows |> Maybe.withDefault model.rows, changed = False }
            , if loaded /= Nothing && model.rows == [] then
                Cmd.map GridMsg (Grid.focus model.grid)

              else
                Cmd.none
            , effect
            )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    Grid.update inner model.grid
            in
            ( unflagTyped context { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        Retry ->
            ( { model | book = Remote.refresh model.book }, load context model.id, NoEffect )

        Dismiss ->
            ( { model | failure = Nothing }, Cmd.none, NoEffect )

        Filter category ->
            if hasTyped model then
                ( model, Cmd.none, NoEffect )

            else
                ( { model | filter = category }, Cmd.none, NoEffect )

        Discard ->
            ( { model
                | grid = Grid.revertAll model.grid
                , changed = False
                , failure = Nothing
                , pending = Dict.empty
                , conflict = Nothing
                , resolver = ConflictResolver.reset model.resolver
                , book = Remote.refresh model.book
              }
            , load context model.id
            , NoEffect
            )

        TabMsg inner ->
            let
                ( tab, cmd ) =
                    Tabs.update inner model.tab
            in
            ( { model | tab = tab, finalSeen = model.finalSeen || Tabs.active tab == FinalTab }, Cmd.map TabMsg cmd, NoEffect )

        FinalMsg inner ->
            let
                ( final, cmd, effect ) =
                    Final.update context inner model.final

                reload =
                    Final.justSubmitted model.final final
            in
            ( { model
                | final = final
                , book =
                    if reload then
                        Remote.refresh model.book

                    else
                        model.book
              }
            , Cmd.batch
                [ Cmd.map FinalMsg cmd
                , if reload then
                    load context model.id

                  else
                    Cmd.none
                ]
            , effect
            )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, NoEffect )

        PanelFlag flag ->
            ( chooseFlag context flag model, Cmd.none, NoEffect )

        PanelComment comment ->
            ( editPending context model (\p -> { p | comment = comment }), Cmd.none, NoEffect )

        ResolverMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner model.resolver
            in
            ( { model | resolver = resolver }, Cmd.map ResolverMsg cmd, NoEffect )

        ApplyConflict applied ->
            case model.conflict of
                Just conflict ->
                    let
                        theirs =
                            Conflict.keepTheirs (conflictEntries context model conflict) applied

                        dropped =
                            List.foldl (\e -> Dict.remove e.key) model.pending theirs

                        settled =
                            { model
                                | pending = dropped
                                , conflict = Nothing
                                , changed = False
                                , resolver = ConflictResolver.reset model.resolver
                                , grid =
                                    Grid.setCells (attributes context model)
                                        (List.map
                                            (\e ->
                                                { id = Tuple.first e.key
                                                , column = Grid.columnId ("a" ++ String.fromInt (Tuple.second e.key))
                                                , text = e.theirCell.points |> Maybe.map String.fromFloat |> Maybe.withDefault ""
                                                }
                                            )
                                            theirs
                                        )
                                        model.grid
                            }
                    in
                    startSave context (refresh context settled)

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Save ->
            if Tabs.active model.tab == FinalTab then
                let
                    ( final, cmd, effect ) =
                        Final.update context Final.save model.final
                in
                ( { model | final = final }, Cmd.map FinalMsg cmd, effect )

            else if canSave context model then
                startSave context model

            else
                ( model, Cmd.none, NoEffect )

        Saved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            saved context result { model | keys = keys }


saved : Context -> Result Remote.Problem Scores.Book -> Model -> ( Model, Cmd Msg, Effect )
saved context result model =
    let
        locale =
            Settings.locale context.settings
    in
    case result of
        Ok book ->
            let
                ( final, finalCmd ) =
                    Final.refresh context model.final

                done =
                    { model
                        | rows = book.rows
                        , final = final
                        , book = Remote.Loaded book
                        , busy = False
                        , changed = False
                        , pending = Dict.empty
                        , conflict = Nothing
                    }
            in
            ( { done | grid = Grid.accept (attributes context done) done.grid }
            , Cmd.map FinalMsg finalCmd
            , Notice (text locale "Poeng lagret" "Scores saved") (Plural.count locale (List.length model.sent) { nb = ( "celle", "celler" ), en = ( "cell", "cells" ) })
            )

        Err failure ->
            let
                late =
                    Remote.kind failure == Remote.conflict

                conflict =
                    late && KlarApi.code failure == "conflict"

                cells =
                    Api.current Scores.conflictDecoder failure |> Maybe.withDefault []

                refused =
                    refusals model (KlarApi.fields failure)

                -- the first refused cell gets the focus, so its panel is open beside the message
                ( grid, focusCmd ) =
                    case refused of
                        ( ( student, aid ), _ ) :: _ ->
                            Grid.focusCell (attributes context model) student (Grid.columnId ("a" ++ String.fromInt aid)) model.grid

                        [] ->
                            ( model.grid, Cmd.none )
            in
            ( { model
                | busy = False
                , grid = grid
                , changed = conflict && List.isEmpty cells
                , conflict =
                    if conflict && not (List.isEmpty cells) then
                        Just { base = model.rows, theirs = cells }

                    else
                        model.conflict
                , resolver = ConflictResolver.reset model.resolver
                , failure =
                    if conflict then
                        Nothing

                    else
                        -- the sentences of the cells say what is wrong, and where
                        Just
                            (if List.isEmpty refused then
                                Api.reason locale failure

                             else
                                String.join " " (List.map Tuple.second refused)
                            )
              }
            , if late then
                load context model.id

              else
                Cmd.map GridMsg focusCmd
            , Ui.ended result
            )


view : Context -> Model -> Html Msg
view =
    View.view
