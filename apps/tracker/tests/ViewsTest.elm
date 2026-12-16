module ViewsTest exposing (suite)

import Api.Views as Views exposing (Record)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Navigation
import Route exposing (MyTab(..), Route(..))
import Test exposing (Test, describe, test)


record : Int -> Int -> String -> E.Value -> Record
record id user name data =
    { id = id, userId = user, ownerName = "Someone", scope = "issues", name = name, data = data, shared = user /= 1, position = id, version = 1 }


seeded : E.Value
seeded =
    E.object [ ( "assignee", E.string "none" ), ( "category", E.string "open" ), ( "priority", E.string "urgent,high" ) ]


suite : Test
suite =
    describe "saved views"
        [ test "a seeded view with flat parameters becomes one condition per parameter" <|
            \_ ->
                let
                    saved =
                        Views.toSaved 1 (record 1 1 "Seeded" seeded)
                in
                Expect.all
                    [ \s -> Expect.equal 3 (Rule.conditionCount s.rule)
                    , \s -> Expect.equal (Just [ "urgent", "high" ]) (Rule.valuesOf [ Rule.bareField "priority" "" (Rule.choiceKind []) ] "priority" s.rule)
                    ]
                    saved
        , test "a view stored by Klar reads back with its rule" <|
            \_ ->
                let
                    original =
                        SavedViews.savedView "Mine" (Rule.is "type" "bug")

                    stored =
                        record 2 1 "Mine" (SavedViews.encode original)
                in
                Expect.equal (Rule.conditionCount original.rule) (Rule.conditionCount (Views.toSaved 1 stored).rule)
        , test "someone else's view is locked, the person's own is not, and the key is the id" <|
            \_ ->
                let
                    theirs =
                        Views.toSaved 1 (record 5 9 "Theirs" seeded)

                    mine =
                        Views.toSaved 1 (record 6 1 "Mine" seeded)
                in
                Expect.equal ( ( True, Just "5" ), ( False, Just "6" ) ) ( ( theirs.isLocked, theirs.key ), ( mine.isLocked, mine.key ) )
        , test "the name and the share flag come from the record, not the stored json" <|
            \_ ->
                let
                    saved =
                        Views.toSaved 1 (record 7 9 "Renamed" (SavedViews.encode (SavedViews.savedView "Old" Rule.emptyGroup)))
                in
                Expect.equal ( "Renamed", True ) ( saved.name, saved.isShared )
        , test "the navigation holds the first five own views of the issue scope" <|
            \_ ->
                let
                    own =
                        List.range 1 8 |> List.map (\i -> { id = i, userId = 1, ownerName = "Me", scope = "issues", name = "v" ++ String.fromInt i, data = E.null, shared = False, position = i, version = 1 })

                    others =
                        [ record 20 2 "Shared" E.null, { id = 21, userId = 1, ownerName = "Me", scope = "my", name = "My scope", data = E.null, shared = False, position = 0, version = 1 } ]
                in
                Expect.equal [ 1, 2, 3, 4, 5 ] (Views.navigation 1 (others ++ own) |> List.map .id)
        , test "My issues tabs have their own codes" <|
            \_ ->
                Expect.equal [ "assigned", "reported", "watching" ] (List.map Route.myCode [ MyAssigned, MyReported, MyWatching ])
        , test "the route of a tab and of the views page belong to their entries" <|
            \_ ->
                Expect.equal ( Just Navigation.EntryMy, Just Navigation.EntryViews ) ( Navigation.entryOf (MyRoute MyWatching), Navigation.entryOf ViewsRoute )
        , test "a decoded list answer keeps order and versions" <|
            \_ ->
                let
                    body =
                        """{"items":[{"id":3,"userId":1,"ownerName":"Mia","projectId":null,"scope":"my","name":"A","json":{},"shared":false,"position":0,"version":4,"createdAt":null}],"total":1}"""
                in
                case D.decodeString Views.listDecoder body of
                    Ok [ r ] ->
                        Expect.equal ( 3, 4, "my" ) ( r.id, r.version, r.scope )

                    _ ->
                        Expect.fail "the answer did not decode to one record"
        ]
