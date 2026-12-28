module AiReviewTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.AiReview as Review
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = Inner Review.Msg
    | Save (List (Review.Decision String))
    | Retry


data : { id : String, revision : String, title : String, before : String, after : String, rationale : String, sources : List Review.Source }
data =
    { id = "delivery", revision = "v1", title = "Delivery", before = "Bergen", after = "Oslo", rationale = "Check the source", sources = [ Review.source { label = "Customer", url = "javascript:alert(1)", excerpt = "<script>no execution</script>" } ] }


remote : Remote (List (Review.Proposal String))
remote =
    Remote.Loaded [ Review.proposal data ]


widget : List (Review.Attribute String Msg) -> Remote (List (Review.Proposal String)) -> Review.State -> Html Msg
widget attrs proposals state =
    Review.view Inner ([ Review.onSubmit Save, Review.onRetry Retry ] ++ attrs) { label = "AI review", ids = Ids.string, proposals = proposals } state


local : Review.State -> Msg -> Result String Review.State
local state msg =
    case msg of
        Inner inner ->
            Ok (Tuple.first (Review.update inner state))

        _ ->
            Err "Expected local review interaction"


choose : Int -> Review.State -> Result String Review.State
choose index state =
    widget [] remote state |> Query.fromHtml |> Query.findAll [ S.tag "input" ] |> Query.index index |> Event.simulate (Event.check True) |> Event.toResult |> Result.andThen (local state)


note : String -> Review.State -> Result String Review.State
note text state =
    widget [] remote state |> Query.fromHtml |> Query.find [ S.tag "textarea" ] |> Event.simulate (Event.input text) |> Event.toResult |> Result.andThen (local state)


two : Remote (List (Review.Proposal String))
two =
    Remote.Loaded [ Review.proposal data, Review.proposal { data | id = "price", title = "Price" } ]


withSources : List ( String, String ) -> Remote (List (Review.Proposal String))
withSources pairs =
    Remote.Loaded [ Review.proposal { data | sources = List.map (\( label, url ) -> Review.source { label = label, url = url, excerpt = "" }) pairs } ]


{-| Checks the radio button at this index: three for each proposal (approve,
reject, decide later).
-}
chooseIn : Remote (List (Review.Proposal String)) -> Int -> Review.State -> Result String Review.State
chooseIn proposals index state =
    widget [] proposals state |> Query.fromHtml |> Query.findAll [ S.tag "input" ] |> Query.index index |> Event.simulate (Event.check True) |> Event.toResult |> Result.andThen (local state)


approvedState : Result String Review.State
approvedState =
    choose 0 (Review.init "review")


saveButton : Html Msg -> Query.Single Msg
saveButton html =
    html |> Query.fromHtml |> Query.find [ S.tag "button", S.containing [ S.text "Save review decisions" ] ]


suite : Test
suite =
    describe "AI review contract"
        [ test "nothing is approved automatically" <|
            \_ ->
                Expect.equal Nothing (Review.decisions Ids.string remote (Review.init "review"))
        , test "explicit approval yields the reviewed server revision" <|
            \_ ->
                approvedState |> Result.map (Review.decisions Ids.string remote) |> Expect.equal (Ok (Just [ { id = "delivery", revision = "v1", approved = True, reason = "" } ]))
        , test "any displayed content change invalidates approval, even without a revision bump" <|
            \_ ->
                approvedState
                    |> Result.map
                        (\state ->
                            [ { data | revision = "v2" }, { data | title = "Updated title" }, { data | before = "Trondheim" }, { data | after = "Stavanger" }, { data | rationale = "Different reason" }, { data | sources = [] } ]
                                |> List.map (\p -> Review.decisions Ids.string (Remote.Loaded [ Review.proposal p ]) state)
                        )
                    |> Expect.equal (Ok (List.repeat 6 Nothing))
        , test "duplicate ids block the entire review" <|
            \_ ->
                approvedState |> Result.map (Review.decisions Ids.string (Remote.Loaded [ Review.proposal data, Review.proposal data ])) |> Expect.equal (Ok Nothing)
        , test "unavailable, empty, refreshing and old data cannot be submitted" <|
            \_ ->
                approvedState
                    |> Result.map
                        (\state -> [ Remote.NotAsked, Remote.Loading, Remote.Failed (Remote.problem Remote.network), Remote.Loaded [], Remote.refresh remote, Remote.settle remote (Err (Remote.problem Remote.network)) ] |> List.map (\r -> Review.decisions Ids.string r state))
                    |> Expect.equal (Ok (List.repeat 6 Nothing))
        , test "reset invalidates the previous case's decisions" <|
            \_ ->
                approvedState |> Result.map (Review.reset >> Review.decisions Ids.string remote) |> Expect.equal (Ok Nothing)
        , test "rejection requires a nonblank reason and preserves raw notes" <|
            \_ ->
                let
                    rejected =
                        choose 1 (Review.init "review")

                    readWithNote text =
                        rejected |> Result.andThen (note text) |> Result.map (Review.decisions Ids.string remote)
                in
                Expect.all
                    [ \_ -> Expect.equal (Ok Nothing) (rejected |> Result.map (Review.decisions Ids.string remote))
                    , \_ -> Expect.equal (Ok Nothing) (readWithNote "   ")
                    , \_ -> Expect.equal (Ok (Just [ { id = "delivery", revision = "v1", approved = False, reason = "  Missing evidence  " } ])) (readWithNote "  Missing evidence  ")
                    ]
                    ()
        , test "saving locks submission" <|
            \_ ->
                case approvedState of
                    Ok state ->
                        widget [ Review.saving True ] remote state |> saveButton |> Query.has [ S.disabled True ]

                    Err error ->
                        Expect.fail error
        , test "write errors leave decisions available for retry" <|
            \_ ->
                case approvedState of
                    Ok state ->
                        widget [ Review.errorMaybe (Just "Save failed") ] remote state |> saveButton |> Query.has [ S.disabled False ]

                    Err error ->
                        Expect.fail error
        , test "unsafe evidence markup is inert" <|
            \_ ->
                widget [] remote (Review.init "review") |> Query.fromHtml |> Query.findAll [ S.tag "script" ] |> Query.count (Expect.equal 0)
        , test "unsafe evidence never becomes a link" <|
            \_ ->
                widget [] remote (Review.init "review") |> Query.fromHtml |> Query.findAll [ S.tag "a" ] |> Query.count (Expect.equal 0)
        , test "a decided subset is saved; undecided proposals are left out" <|
            \_ ->
                chooseIn two 0 (Review.init "review")
                    |> Result.map (Review.decisions Ids.string two)
                    |> Expect.equal (Ok (Just [ { id = "delivery", revision = "v1", approved = True, reason = "" } ]))
        , test "the save button says how many of the shown proposals it saves" <|
            \_ ->
                case chooseIn two 0 (Review.init "review") of
                    Ok state ->
                        widget [] two state |> saveButton |> Query.has [ S.containing [ S.text "Save review decisions (1 of 2)" ], S.disabled False ]

                    Err error ->
                        Expect.fail error
        , test "Decide later takes a decision back" <|
            \_ ->
                approvedState |> Result.andThen (chooseIn remote 2) |> Result.map (Review.decisions Ids.string remote) |> Expect.equal (Ok Nothing)
        , test "a rejection without a reason blocks the save of the others" <|
            \_ ->
                chooseIn two 0 (Review.init "review")
                    |> Result.andThen (chooseIn two 4)
                    |> Result.map (Review.decisions Ids.string two)
                    |> Expect.equal (Ok Nothing)
        , test "an application path and a fragment route become links" <|
            \_ ->
                let
                    html =
                        widget [] (withSources [ ( "Ticket 12", "/tickets/12" ), ( "Ticket 13", "#/tickets/13" ) ]) (Review.init "review") |> Query.fromHtml
                in
                html
                    |> Expect.all
                        [ Query.findAll [ S.tag "a" ] >> Query.count (Expect.equal 2)
                        , Query.find [ S.tag "a", S.attribute (Attr.href "/tickets/12") ] >> Query.has [ S.containing [ S.text "Ticket 12" ] ]
                        , Query.find [ S.tag "a", S.attribute (Attr.href "#/tickets/13") ] >> Query.has [ S.containing [ S.text "Ticket 13" ] ]
                        ]
        , test "a protocol-relative address stays text" <|
            \_ ->
                widget [] (withSources [ ( "Elsewhere", "//evil.example" ), ( "Also", "/\\evil.example" ) ]) (Review.init "review") |> Query.fromHtml |> Query.findAll [ S.tag "a" ] |> Query.count (Expect.equal 0)
        , test "an empty url shows the label alone and an empty excerpt no quote" <|
            \_ ->
                widget [] (withSources [ ( "Macro: refund", "" ) ]) (Review.init "review")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "li" ] >> Query.has [ S.containing [ S.text "Macro: refund" ] ]
                        , Query.find [ S.tag "li" ] >> Query.hasNot [ S.containing [ S.text "·" ] ]
                        , Query.findAll [ S.tag "blockquote" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a proposal says that a model made it, unless notAi says that none did" <|
            \_ ->
                let
                    shows text attributes proposals =
                        \_ -> widget attributes proposals (Review.init "review") |> Query.fromHtml |> Query.has [ S.text text ]

                    nb =
                        Review.settings (Settings.withLocale Locale.nb Settings.default)
                in
                Expect.all
                    [ shows "AI proposal · Revision v1" [] remote
                    , shows "Proposal · Revision v1" [ Review.notAi ] remote
                    , shows "Forslag · Versjon v1" [ Review.notAi, nb ] remote
                    , shows "No AI proposals to review" [] (Remote.Loaded [])
                    , shows "No proposals to review" [ Review.notAi ] (Remote.Loaded [])
                    , shows "Ingen forslag å vurdere" [ Review.notAi, nb ] (Remote.Loaded [])
                    , shows "Loading proposals" [ Review.notAi ] Remote.Loading
                    , shows "Laster forslag" [ Review.notAi, nb ] Remote.Loading
                    , \_ -> widget [ Review.notAi ] remote (Review.init "review") |> Query.fromHtml |> Query.hasNot [ S.text "AI proposal" ]
                    ]
                    ()
        , test "Norwegian loading text remains inside the retry focus target" <|
            \_ ->
                widget [ Review.settings (Settings.withLocale Locale.nb Settings.default) ] Remote.Loading (Review.init "review") |> Query.fromHtml |> Query.has [ S.id "review", S.containing [ S.text "Laster AI-forslag" ] ]
        ]
