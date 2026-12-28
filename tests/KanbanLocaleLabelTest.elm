module KanbanLocaleLabelTest exposing (suite)

{-| Stage titles are read from the columns at view time: one `State`, two languages,
and the headings follow the settings' locale with no re-init.
-}

import Expect
import Html exposing (Html)
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Stage
    = Todo
    | Done


stageIds : Ids Stage
stageIds =
    Ids.list
        (\stage ->
            case stage of
                Todo ->
                    "todo"

                Done ->
                    "done"
        )
        [ Todo, Done ]


cardIds : Ids Int
cardIds =
    Ids.make { toKey = String.fromInt, fromKey = String.toInt }


columns : Locale -> List (Kanban.Column Stage Int)
columns locale =
    [ Kanban.column Todo (Locale.pick locale { en = "To do", nb = "Å gjøre" }) [ 1 ]
    , Kanban.column Done (Locale.pick locale { en = "Done", nb = "Ferdig" }) []
    ]


board : Locale -> Kanban.State -> Html Kanban.Msg
board locale state =
    Kanban.view identity
        [ Kanban.settings (Settings.withLocale locale Settings.default) ]
        { label = "Orders"
        , columns = Remote.Loaded (columns locale)
        , columnIds = stageIds
        , cardIds = cardIds
        , cardId = identity
        , title = \n -> "Order " ++ String.fromInt n
        , content = always (Html.text "")
        }
        state


suite : Test
suite =
    describe "Klar.Kanban stage titles follow the locale"
        [ test "the same State draws the English and then the Norwegian headings" <|
            \_ ->
                let
                    state =
                        Kanban.init "board"
                in
                Expect.all
                    [ \_ -> board Locale.en state |> Query.fromHtml |> Query.has [ Selector.text "To do", Selector.text "Done" ]
                    , \_ -> board Locale.nb state |> Query.fromHtml |> Query.has [ Selector.text "Å gjøre", Selector.text "Ferdig" ]
                    , \_ -> board Locale.nb state |> Query.fromHtml |> Query.hasNot [ Selector.text "To do" ]
                    ]
                    ()
        ]
