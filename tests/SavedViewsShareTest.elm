module SavedViewsShareTest exposing (suite)

{-| `SavedViews.shareable`: a "Shared" toggle per view that is not locked, with
`aria-pressed`, in both languages; it flips `isShared` and `changes` reports it.
-}

import Expect
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


closed : SavedViews.State
closed =
    SavedViews.init "views"
        |> SavedViews.setViews
            [ SavedViews.savedView "Open" Rule.emptyGroup |> SavedViews.withKey "1"
            , SavedViews.savedView "Team" Rule.emptyGroup |> SavedViews.withKey "2" |> SavedViews.asShared |> SavedViews.asLocked
            ]


{-| The list opened with a click on its button, as a user opens it.
-}
state : SavedViews.State
state =
    draw [] closed
        |> Query.find [ Selector.id "views-trigger" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> SavedViews.update msg closed |> Tuple.first)
        |> Result.withDefault closed


button : String -> List Selector
button name =
    [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-label" name) ]


draw : List (SavedViews.Attribute SavedViews.Msg) -> SavedViews.State -> Query.Single SavedViews.Msg
draw attributes current =
    SavedViews.view identity (SavedViews.currentRule Rule.emptyGroup :: attributes) current
        |> Query.fromHtml


{-| The state after a press on the "Shared" toggle of the named view.
-}
press : String -> SavedViews.State -> Result String SavedViews.State
press name current =
    draw [ SavedViews.shareable ] current
        |> Query.find (button ("Shared: " ++ name))
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> SavedViews.update msg current |> Tuple.first)


toggled : Result String SavedViews.State
toggled =
    press "Open" state


{-| An own view that the application already marked shared.
-}
startsShared : SavedViews.State
startsShared =
    SavedViews.setViews [ SavedViews.savedView "Mine" Rule.emptyGroup |> SavedViews.withKey "3" |> SavedViews.asShared ] state


suite : Test
suite =
    describe "Klar.SavedViews.shareable"
        [ test "fixture check: the list is open" <|
            \_ -> Expect.equal (SavedViews.isOpen state) True
        , test "without shareable there is no toggle" <|
            \_ ->
                draw [] state
                    |> Query.findAll (button "Shared: Open")
                    |> Query.count (Expect.equal 0)
        , test "an own view gets a toggle, not pressed while not shared" <|
            \_ ->
                draw [ SavedViews.shareable ] state
                    |> Query.find (button "Shared: Open")
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-pressed" "false") ]
        , test "a locked view has no toggle" <|
            \_ ->
                draw [ SavedViews.shareable ] state
                    |> Query.findAll (button "Shared: Team")
                    |> Query.count (Expect.equal 0)
        , test "the toggle is named in Norwegian with nb settings" <|
            \_ ->
                draw [ SavedViews.shareable, SavedViews.settings (Settings.withLocale Locale.nb Settings.default) ] state
                    |> Query.findAll (button "Delt: Open")
                    |> Query.count (Expect.equal 1)
        , test "pressing it shares the view and it reads pressed" <|
            \_ ->
                case toggled of
                    Ok after ->
                        Expect.all
                            [ \s -> Expect.equal (SavedViews.views s |> List.map .isShared) [ True, True ]
                            , \s ->
                                draw [ SavedViews.shareable ] s
                                    |> Query.find (button "Shared: Open")
                                    |> Query.has [ Selector.attribute (Attr.attribute "aria-pressed" "true") ]
                            ]
                            after

                    Err why ->
                        Expect.fail why
        , test "changes reports the shared view as Updated" <|
            \_ ->
                toggled
                    |> Result.map (\after -> SavedViews.changes (SavedViews.views state) (SavedViews.views after) |> List.map changeName)
                    |> Expect.equal (Ok [ "updated Open" ])
        , test "pressing it again unshares the view, reported as Updated again" <|
            \_ ->
                toggled
                    |> Result.andThen (\once -> press "Open" once |> Result.map (\twice -> ( once, twice )))
                    |> Result.map
                        (\( once, twice ) ->
                            ( SavedViews.views twice |> List.map .isShared
                            , SavedViews.changes (SavedViews.views once) (SavedViews.views twice) |> List.map changeName
                            )
                        )
                    |> Expect.equal (Ok ( [ False, True ], [ "updated Open" ] ))
        , test "an own view that starts shared reads pressed" <|
            \_ ->
                draw [ SavedViews.shareable ] startsShared
                    |> Query.find (button "Shared: Mine")
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-pressed" "true") ]
        , test "the default star keeps its own class, the share toggle does not have it" <|
            \_ ->
                draw [ SavedViews.shareable ] state
                    |> Expect.all
                        [ Query.find (button "Default view: Open") >> Query.has [ Selector.class "klar-savedviews__star" ]
                        , Query.find (button "Shared: Open") >> Query.hasNot [ Selector.class "klar-savedviews__star" ]
                        ]
        ]


changeName : SavedViews.Change -> String
changeName change =
    case change of
        SavedViews.Created saved ->
            "created " ++ saved.name

        SavedViews.Updated saved ->
            "updated " ++ saved.name

        SavedViews.Deleted key ->
            "deleted " ++ key
