module Subs exposing (subscriptions)

{-| What `Main` listens to: the clock, the keys, the live poll and the pages that have a
subscription of their own (the issue page, the board, the selection keys of a list).
-}

import Klar.Shortcut as Shortcut
import Live
import Page.Board as Board
import Page.Issue as Issue
import Page.Issues as Issues
import Route exposing (Route(..))
import Time
import Types exposing (Model, Msg(..), context, sessionOf, shortcutsOf)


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
        , listKeysSub model
        , if sessionOf model == Nothing then
            Sub.none

          else
            Sub.map LiveMsg (Live.subscriptions model.live)
        ]


{-| The keys of a selection in a list (s, a, p, l open the bulk edit).
-}
listKeysSub : Model -> Sub Msg
listKeysSub model =
    case ( model.route, model.pages.issues, model.pages.my ) of
        ( BacklogRoute, Just page, _ ) ->
            Sub.map IssuesMsg (Issues.subscriptions (context model) page)

        ( MyRoute _, _, Just page ) ->
            Sub.map MyMsg (Issues.subscriptions (context model) page)

        _ ->
            Sub.none
