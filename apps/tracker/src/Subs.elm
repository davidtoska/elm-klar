module Subs exposing (subscriptions)

{-| What `Main` listens to: the clock, the keys, the live poll and the pages that have a
subscription of their own (the issue page, the board).
-}

import Klar.Shortcut as Shortcut
import Live
import Page.Board as Board
import Page.Issue as Issue
import Route exposing (Route(..))
import Time
import Types exposing (Model, Msg(..), sessionOf, shortcutsOf)


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch
        [ Time.every 60000 Tick
        , Shortcut.subscription ShortcutMsg (shortcutsOf model) model.shortcuts
        , case ( model.route, model.pages.issue ) of
            ( IssueRoute _, Just page ) ->
                Sub.map IssueMsg (Issue.subscriptions page)

            ( BoardRoute, _ ) ->
                case model.pages.board of
                    Just page ->
                        Sub.map BoardMsg (Board.subscriptions page)

                    Nothing ->
                        Sub.none

            _ ->
                Sub.none
        , if sessionOf model == Nothing then
            Sub.none

          else
            Sub.map LiveMsg (Live.subscriptions model.live)
        ]
