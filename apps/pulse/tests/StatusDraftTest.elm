module StatusDraftTest exposing (suite)

import Api.Status as Status
import Dict
import Expect
import Json.Decode as D
import StatusDraft exposing (Draft, Part)
import Test exposing (Test, describe, test)
import Time


part : String -> String -> Part
part key group =
    { key = key, group = group, name = "Part " ++ key, description = "", services = [] }


draft : Draft
draft =
    { title = "Status", intro = "", parts = [ part "1" "Shop", part "2" "Shop", part "3" "Pay", part "4" "Mail" ] }


keys : Draft -> List String
keys =
    .parts >> List.map .key


page : Status.Page
page =
    { title = "Old"
    , intro = "Hello"
    , status = "operational"
    , now = Time.millisToPosix 0
    , components =
        [ Status.Component 1 "Shop" "Web" "" "degraded" 99.5 [ 0, 1 ] [ "web" ]
        , Status.Component 2 "Shop" "Cart" "" "operational" 100 [ 0, 0 ] []
        ]
    , active = []
    , scheduled = []
    , past = []
    , version = 3
    }


suite : Test
suite =
    describe "The draft of the status page"
        [ test "a group moves one place and takes its components along" <|
            \_ ->
                Expect.equal [ "3", "1", "2", "4" ] (keys (StatusDraft.moveGroup 1 "Shop" draft))
        , test "a group at the end stays" <|
            \_ ->
                Expect.equal ( keys draft, keys draft )
                    ( keys (StatusDraft.moveGroup -1 "Shop" draft), keys (StatusDraft.moveGroup 1 "Mail" draft) )
        , test "reordering one group leaves the others" <|
            \_ ->
                Expect.equal [ "2", "1", "3", "4" ] (keys (StatusDraft.reorderGroup "Shop" List.reverse draft))
        , test "a component that changes group goes last in the new one" <|
            \_ ->
                Expect.equal [ "2", "3", "1", "4" ] (keys (StatusDraft.setPart (part "1" "Pay") draft))
        , test "a new component joins its group, a new group comes last" <|
            \_ ->
                Expect.equal ( [ "1", "2", "9", "3", "4" ], [ "Shop", "Pay", "Mail", "New" ] )
                    ( keys (StatusDraft.setPart (part "9" "Shop") draft)
                    , List.map Tuple.first (StatusDraft.groups (StatusDraft.setPart (part "9" "New") draft))
                    )
        , test "a name is taken whatever its case, but not by the component itself" <|
            \_ ->
                Expect.equal ( True, False ) ( StatusDraft.nameTaken "2" " part 1 " draft, StatusDraft.nameTaken "1" "Part 1" draft )
        , test "a component the server does not know is sent without an id" <|
            \_ ->
                StatusDraft.encode (Dict.fromList [ ( "1", 7 ) ]) 3 { draft | parts = [ part "1" "Shop", part "new-1" "Shop" ] }
                    |> D.decodeValue (D.field "components" (D.list (D.field "id" (D.nullable D.int))))
                    |> Expect.equal (Ok [ Just 7, Nothing ])
        , test "after a save the ids follow the order that was sent" <|
            \_ ->
                Expect.equal (Dict.fromList [ ( "new-1", 1 ), ( "2", 2 ) ])
                    (StatusDraft.idsAfterSave { draft | parts = [ part "new-1" "Shop", part "2" "Shop" ] } page)
        , test "the preview keeps the live state and takes the words and the order of the draft" <|
            \_ ->
                let
                    seen =
                        StatusDraft.preview (StatusDraft.idsOf page) page { title = "New", intro = "", parts = [ part "new-1" "Pay", part "1" "Shop" ] }
                in
                Expect.equal ( "New", [ ( "Part new-1", "operational", [ 0, 0 ] ), ( "Part 1", "degraded", [ 0, 1 ] ) ] )
                    ( seen.title, List.map (\c -> ( c.name, c.status, c.days )) seen.components )
        ]
