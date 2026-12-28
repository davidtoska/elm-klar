module ServerListSaveLockedTest exposing (suite)

{-| The `save` of a `ServerList.Step` holds all the views: a locked view (a shared view
someone else owns) too, since it can be the user's default, and
`SavedViews.changes` from the views before to `save` gives nothing for it. The lock is
kept in the JSON of `SavedViews.encode`, so a list the server sends keeps it.
-}

import Expect
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type alias Order =
    { id : String }


mine : SavedViews.SavedView
mine =
    SavedViews.savedView "Mine" (Rule.allOf [ Rule.is "status" "open" ])
        |> SavedViews.withKey "k1"
        |> SavedViews.asDefault


team : SavedViews.SavedView
team =
    SavedViews.savedView "Team" (Rule.allOf [ Rule.is "status" "paid" ])
        |> SavedViews.withKey "k2"
        |> SavedViews.withNote "Kept by the team"
        |> SavedViews.asShared
        |> SavedViews.asLocked


list : ServerList.State String Order
list =
    (ServerList.init "orders" [ mine, team ]).state


button : String -> List Selector
button name =
    [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" name) ]


{-| The state after a click on the control of the saved views.
-}
click : List Selector -> ServerList.State String Order -> Result String (ServerList.Step String Order)
click selectors state =
    ServerList.viewSavedViews identity [] state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> ServerList.update msg state)


{-| The step after the user made the locked view the default.
-}
madeTeamDefault : Result String (ServerList.Step String Order)
madeTeamDefault =
    click [ Selector.id "orders-views-trigger" ] list
        |> Result.andThen (\opened -> click (button "Default view: Team") opened.state)


suite : Test
suite =
    describe "ServerList: save holds all the views, the locked ones too"
        [ test "a locked view is in save, as the default it was made" <|
            \_ ->
                case madeTeamDefault of
                    Ok step ->
                        Expect.equal
                            (Maybe.map (List.map (\saved -> ( saved.name, saved.isLocked, saved.isDefault ))) step.save)
                            (Just [ ( "Mine", False, False ), ( "Team", True, True ) ])

                    Err problem ->
                        Expect.fail problem
        , test "the user's own view is in save with its new default" <|
            \_ ->
                case madeTeamDefault of
                    Ok step ->
                        Expect.equal step.save (Just [ { mine | isDefault = False }, SavedViews.asDefault team ])

                    Err problem ->
                        Expect.fail problem
        , test "the list itself still has the locked view, now the default" <|
            \_ ->
                case madeTeamDefault of
                    Ok step ->
                        Expect.equal (Maybe.map .name (SavedViews.defaultView (savedViewsState step))) (Just "Team")

                    Err problem ->
                        Expect.fail problem
        , test "changes from the views before to save update the own view and do not delete the locked one" <|
            \_ ->
                case madeTeamDefault of
                    Ok step ->
                        Expect.equal
                            (SavedViews.changes (ServerList.savedViews list) (Maybe.withDefault [] step.save))
                            [ SavedViews.Updated { mine | isDefault = False } ]

                    Err problem ->
                        Expect.fail problem
        , test "the default's name, read from the list as the docs say, is the locked view" <|
            \_ ->
                case madeTeamDefault of
                    Ok step ->
                        ServerList.savedViews step.state
                            |> List.filter .isDefault
                            |> List.head
                            |> Maybe.map .name
                            |> Expect.equal (Just "Team")

                    Err problem ->
                        Expect.fail problem
        , test "a default moved from one locked view to another still gives save, with both" <|
            \_ ->
                let
                    board =
                        SavedViews.savedView "Board" Rule.emptyGroup |> SavedViews.withKey "k3" |> SavedViews.asLocked

                    start =
                        (ServerList.init "orders" [ { mine | isDefault = False }, SavedViews.asDefault team, board ]).state
                in
                case click [ Selector.id "orders-views-trigger" ] start |> Result.andThen (\opened -> click (button "Default view: Board") opened.state) of
                    Ok step ->
                        Expect.equal step.save (Just [ { mine | isDefault = False }, team, SavedViews.asDefault board ])

                    Err problem ->
                        Expect.fail problem
        , test "a locked view missing from the list after is not deleted; an own view is" <|
            \_ ->
                Expect.equal (SavedViews.changes [ mine, team ] []) [ SavedViews.Deleted "k1" ]
        , test "a locked view keeps every field through encode and decoder" <|
            \_ ->
                Encode.encode 0 (SavedViews.encode team)
                    |> Decode.decodeString SavedViews.decoder
                    |> Expect.equal (Ok team)
        , test "encode writes the lock as \"locked\"" <|
            \_ ->
                SavedViews.encode team
                    |> Decode.decodeValue (Decode.field "locked" Decode.bool)
                    |> Expect.equal (Ok True)
        ]


{-| The saved views of the step's list, as a `SavedViews.State` to ask for the default.
-}
savedViewsState : ServerList.Step String Order -> SavedViews.State
savedViewsState step =
    SavedViews.setViews (ServerList.savedViews step.state) (SavedViews.init "check")
