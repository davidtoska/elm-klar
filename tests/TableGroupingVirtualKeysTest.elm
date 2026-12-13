module TableGroupingVirtualKeysTest exposing (suite)

{-| A grouped table that scrolls (`groupBy` with `virtual`): ArrowLeft on a row far
down a long group goes to the row of its group even when that row is scrolled out
of the drawn window: the table scrolls it into view and focuses it.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Table.Columns as Columns
import Klar.Table.Config as Config
import Klar.Table.DomIds exposing (rowDomId)
import Klar.Table.State as State
import Klar.Table.Types exposing (ColumnId(..), Msg, State(..))
import Klar.Table.Update as Update
import Klar.Table.View as View
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Order =
    { id : String, status : String }


{-| Two groups: Late (late-0) and Open (open-0 to open-1999). The visual rows are
the group row of Late, late-0, the group row of Open (at 2) and its rows.
-}
orders : List Order
orders =
    Order "late-0" "Late" :: List.map (\i -> Order ("open-" ++ String.fromInt i) "Open") (List.range 0 1999)


view : State String -> Html Msg
view state =
    View.view identity
        [ Config.columns
            [ Columns.text (ColumnId "id") "Order" .id []
            , Columns.text (ColumnId "status") "Status" .status []
            ]
        , Config.remote (Remote.Loaded orders)
        , Config.rowId Ids.string .id
        , Config.ariaLabel "Orders"
        , Config.groupBy (ColumnId "status")
        , Config.virtual
        ]
        state


{-| Scrolled so that visual row 1000 (open-997) is drawn, and focused on it.
-}
scrolled : State String
scrolled =
    let
        (State model) =
            State.init "orders"
    in
    State { model | scroll = 1000 * 36, activeRow = 1000 }


arrowLeft : String -> ( String, Encode.Value )
arrowLeft target =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "ArrowLeft" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            , ( "target", Encode.object [ ( "id", Encode.string target ) ] )
            ]
        )


suite : Test
suite =
    describe "ArrowLeft in a grouped table that scrolls"
        [ test "the group row is not drawn: it is out of the window" <|
            \_ ->
                view scrolled
                    |> Query.fromHtml
                    |> Query.findAll [ S.id (rowDomId "orders" 2) ]
                    |> Query.count (Expect.equal 0)
        , test "ArrowLeft on a row far down its group goes to the group row, scrolled into view" <|
            \_ ->
                view scrolled
                    |> Query.fromHtml
                    |> Query.find [ S.id (rowDomId "orders" 1000) ]
                    |> Event.simulate (arrowLeft (rowDomId "orders" 1000))
                    |> Event.toResult
                    |> Result.map (\msg -> Tuple.first (Update.update msg scrolled))
                    |> Result.map (\(State model) -> ( model.activeRow, model.scroll <= 2 * 36 ))
                    |> Expect.equal (Ok ( 2, True ))
        , test "then the group row is drawn" <|
            \_ ->
                view scrolled
                    |> Query.fromHtml
                    |> Query.find [ S.id (rowDomId "orders" 1000) ]
                    |> Event.simulate (arrowLeft (rowDomId "orders" 1000))
                    |> Event.toResult
                    |> Result.map (\msg -> Tuple.first (Update.update msg scrolled))
                    |> Result.map (\after -> view after |> Query.fromHtml |> Query.findAll [ S.id (rowDomId "orders" 2) ] |> Query.count (Expect.equal 1))
                    |> Result.withDefault (Expect.fail "ArrowLeft sent no message")
        ]
