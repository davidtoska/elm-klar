module SavedViewsWaitingTest exposing (suite)

{-| The list of saved views offers no change until the views have come: a save stores the
whole list, so one made before that would write over views nobody has seen.
-}

import Expect exposing (Expectation)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time


{-| An own view and a locked one, with a filter on the screen that differs from the active
view, so that "Update view" would be offered too.
-}
closed : SavedViews.State
closed =
    SavedViews.init "views"
        |> SavedViews.setViews
            [ SavedViews.savedView "Mine" Rule.emptyGroup
            , SavedViews.savedView "Team" Rule.emptyGroup |> SavedViews.asLocked
            ]
        |> SavedViews.setActive (Just "Mine")


attributes : List (SavedViews.Attribute SavedViews.Msg)
attributes =
    [ SavedViews.currentRule (Rule.is "status" "open"), SavedViews.shareable ]


draw : List (SavedViews.Attribute SavedViews.Msg) -> SavedViews.State -> Query.Single SavedViews.Msg
draw more state =
    SavedViews.view identity (attributes ++ more) state |> Query.fromHtml


send : ( String, Encode.Value ) -> List Selector -> List (SavedViews.Attribute SavedViews.Msg) -> SavedViews.State -> Result String SavedViews.State
send event selectors more state =
    draw more state
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (SavedViews.update msg state))


click : List Selector -> List (SavedViews.Attribute SavedViews.Msg) -> SavedViews.State -> Result String SavedViews.State
click =
    send Event.click


opened : SavedViews.State
opened =
    click [ Selector.id "views-trigger" ] [] closed |> Result.withDefault closed


isOpen : SavedViews.State -> Bool
isOpen state =
    (draw [] state
        |> Query.find [ Selector.id "views-trigger" ]
        |> Query.has [ Selector.attribute (Attr.attribute "aria-expanded" "true") ]
    )
        == Expect.pass


named : String -> List Selector
named name =
    [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" name) ]


changes : List ( String, List Selector )
changes =
    [ ( "save", [ Selector.id "views-save" ] )
    , ( "update", [ Selector.id "views-update" ] )
    , ( "default", named "Default view: Mine" )
    , ( "default of the locked view", named "Default view: Team" )
    , ( "share", named "Shared: Mine" )
    , ( "rename", named "Rename: Mine" )
    , ( "delete", named "Delete: Mine" )
    ]


{-| Every change is drawn this many times.
-}
offered : Int -> List (SavedViews.Attribute SavedViews.Msg) -> Expectation
offered count more =
    let
        drawn =
            draw more opened
    in
    Expect.equal
        (List.map (\( name, _ ) -> ( name, True )) changes)
        (List.map
            (\( name, selectors ) ->
                ( name
                , (drawn |> Query.findAll selectors |> Query.count (Expect.equal count)) == Expect.pass
                )
            )
            changes
        )


sources : List ( String, Remote () )
sources =
    [ ( "not asked for", Remote.NotAsked )
    , ( "on their way", Remote.Loading )
    , ( "failed", Remote.Failed (Remote.problem Remote.server) )
    , ( "failed and tried again", Remote.refresh (Remote.Failed (Remote.problem Remote.server)) )
    ]


loaded : List ( String, List (SavedViews.Attribute SavedViews.Msg) )
loaded =
    [ ( "without remote", [] )
    , ( "loaded", [ SavedViews.remote (Remote.Loaded ()) ] )
    , ( "refreshing", [ SavedViews.remote (Remote.refresh (Remote.Loaded ())) ] )
    , ( "old", [ SavedViews.remote (Remote.settle (Remote.Loaded ()) (Err (Remote.problem Remote.network))) ] )
    , ( "loaded, with a time", [ SavedViews.remote (Remote.refreshWith Remote.Loading (Ok ()) (Time.millisToPosix 0)) ] )
    ]


suite : Test
suite =
    describe "SavedViews: no change before the views have come"
        [ describe "nothing can be changed while the views are"
            (List.map (\( name, source ) -> test name <| \_ -> offered 0 [ SavedViews.remote source ]) sources)
        , describe "everything can be changed when the views are"
            (List.map (\( name, more ) -> test name <| \_ -> offered 1 more) loaded)
        , describe "a view can be picked, and Reset works, while the views are"
            (List.map
                (\( name, source ) ->
                    test name <|
                        \_ ->
                            Expect.equal
                                [ Ok 1, Ok 1 ]
                                [ click [ Selector.id "views-reset" ] [ SavedViews.remote source ] opened |> Result.map SavedViews.revision
                                , click [ Selector.class "klar-savedviews__apply", Selector.containing [ Selector.text "Team" ] ] [ SavedViews.remote source ] opened |> Result.map SavedViews.revision
                                ]
                )
                sources
            )
        , test "the elements keep their places when the views come" <|
            \_ ->
                -- the save area and the separator after it are empty texts, so Reset is the sixth child in both
                Expect.all
                    [ \_ -> draw [ SavedViews.remote Remote.Loading ] opened |> Query.find [ Selector.id "views-popup" ] |> Query.children [] |> Query.count (Expect.equal 6)
                    , \_ -> draw [] opened |> Query.find [ Selector.id "views-popup" ] |> Query.children [] |> Query.count (Expect.equal 6)
                    ]
                    ()
        , test "a rename that is open goes away when the load failed, and can not be confirmed" <|
            \_ ->
                case click (named "Rename: Mine") [] opened of
                    Ok renaming ->
                        draw [ SavedViews.remote (Remote.Failed (Remote.problem Remote.server)) ] renaming
                            |> Query.findAll [ Selector.tag "input" ]
                            |> Query.count (Expect.equal 0)

                    Err why ->
                        Expect.fail why
        , test "the form of startSave waits for the views" <|
            \_ ->
                let
                    saving =
                        Tuple.first (SavedViews.startSave closed)

                    nameFields source =
                        draw [ SavedViews.remote source ] saving |> Query.findAll [ Selector.id "views-name" ]
                in
                Expect.all
                    [ \_ -> nameFields Remote.Loading |> Query.count (Expect.equal 0)
                    , \_ -> nameFields (Remote.Loaded ()) |> Query.count (Expect.equal 1)
                    ]
                    ()
        , test "Escape closes the list while the form of startSave waits, and only the form when it is drawn" <|
            \_ ->
                let
                    openAfterEscape source =
                        Tuple.first (SavedViews.startSave closed)
                            |> send ( "keydown", Encode.object (( "key", Encode.string "Escape" ) :: List.map (\name -> ( name, Encode.bool False )) [ "ctrlKey", "metaKey", "altKey", "shiftKey", "isComposing" ]) )
                                [ Selector.class "klar-layer" ]
                                [ SavedViews.remote source ]
                            |> Result.map isOpen
                in
                Expect.equal [ Ok False, Ok True ]
                    [ openAfterEscape Remote.Loading, openAfterEscape (Remote.Loaded ()) ]
        ]
