module ConflictTest exposing (suite)

import Api.LeaveAdmin exposing (Policy)
import Api.Org exposing (Dept)
import Expect
import Klar.DataGrid as Grid
import Klar.Form as Form
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.LeavePolicies.Forms as PolicyForm
import Page.Org.Form as OrgForm
import Page.ReviewForm as ReviewForm
import Test exposing (Test, describe, test)
import Ui.Conflict as Conflict
import Ui.SheetConflict as SheetConflict


dept : Dept
dept =
    { id = 9
    , name = "Sales"
    , parentId = 1
    , headId = 4
    , headName = "Guro"
    , hrPartnerId = 5
    , hrPartnerName = "Kari"
    , costCenter = "CC180"
    , minCoveragePercent = 50
    , version = 1
    , people = 0
    , direct = 0
    }


policy : Policy
policy =
    { id = 6
    , code = "vacation"
    , country = "SE"
    , method = "yearly"
    , annualC = 2500
    , extraFromAge = 0
    , extraC = 0
    , carryCapC = 500
    , carryExpiry = ""
    , halfDays = True
    , minNoticeDays = 0
    , maxDays = 0
    , negativeLimitC = 0
    , statutoryMinC = 2500
    , version = 1
    }


type alias Row =
    { id : Int, rating : Int, note : String, version : Int }


rows : List Row
rows =
    [ Row 1 3 "" 1, Row 2 4 "" 1 ]


ratingColumn : Grid.ColumnId
ratingColumn =
    Grid.columnId "rating"


noteColumn : Grid.ColumnId
noteColumn =
    Grid.columnId "note"


attributes : List Row -> List (Grid.Attribute Int Row ())
attributes list =
    [ Grid.rowId Ids.int .id
    , Grid.remote (Remote.Loaded list)
    , Grid.columns
        [ Grid.number ratingColumn { header = "Rating", get = .rating >> toFloat >> Just, set = \v r -> { r | rating = v |> Maybe.map round |> Maybe.withDefault 0 } } |> Grid.required
        , Grid.text noteColumn { header = "Note", get = .note, set = \v r -> { r | note = v } }
        ]
    ]


sheet : SheetConflict.Sheet Row
sheet =
    { id = .id
    , name = \r -> "Person " ++ String.fromInt r.id
    , columns =
        [ { id = ratingColumn, label = "The rating", text = .rating >> String.fromInt }
        , { id = noteColumn, label = "The note", text = .note }
        ]
    }


{-| What the sheet is after a refused save: the typed cells and the row of somebody else.
-}
refused : List { id : Int, column : Grid.ColumnId, text : String } -> Row -> { grid : Grid.State Int, clashes : List SheetConflict.Clash, notice : String, after : List (Grid.Attribute Int Row ()), rows : List Row }
refused typed now =
    let
        fresh =
            List.map
                (\r ->
                    if r.id == now.id then
                        now

                    else
                        r
                )
                rows

        found =
            SheetConflict.resolve Locale.en sheet { before = attributes rows, after = attributes fresh, current = [ now ] } (Grid.setCells (attributes rows) typed (Grid.init "sheet"))
    in
    { grid = found.grid, clashes = found.clashes, notice = found.notice, after = attributes fresh, rows = fresh }


saved : { a | grid : Grid.State Int, after : List (Grid.Attribute Int Row ()) } -> List Row
saved state =
    Grid.changes state.after state.grid |> List.map .after


marks : { a | grid : Grid.State Int, after : List (Grid.Attribute Int Row ()) } -> List ( Int, String, String )
marks state =
    Grid.problems state.after state.grid |> List.map (\p -> ( p.id, Grid.columnName p.column, p.problem ))


suite : Test
suite =
    describe "a save that met a newer record"
        [ describe "a form"
            [ test "a department: what was typed stays, the rest is the current record, and the message says both" <|
                \_ ->
                    let
                        now =
                            { dept | costCenter = "CC777", minCoveragePercent = 60, headId = 8, headName = "Ola", version = 2 }

                        mine =
                            OrgForm.fill dept (Form.init OrgForm.form)
                                |> Form.set OrgForm.fields.costCenter "CC888"
                                |> Form.set OrgForm.fields.name "Sales North"

                        found =
                            Conflict.merge (OrgForm.conflictFields Locale.en (\id -> "Person " ++ id))
                                { base = OrgForm.fill dept (Form.init OrgForm.form), mine = mine, theirs = OrgForm.fill now mine }
                    in
                    ( ( Form.get OrgForm.fields.name found.merged, Form.get OrgForm.fields.costCenter found.merged )
                    , ( Form.get OrgForm.fields.coverage found.merged, Form.get OrgForm.fields.head found.merged, Form.isDirty found.merged )
                    , List.map (Conflict.line Locale.en) found.changes
                    )
                        |> Expect.equal
                            ( ( "Sales North", "CC888" )
                            , ( Just 60, Just "8", True )
                            , [ "Cost center is now CC777. Saving changes it to CC888."
                              , "Minimum coverage (%) is now 60."
                              , "Head is now Person 8."
                              ]
                            )
            , test "a policy: a field nobody else touched is said nothing about, and the same value from both is no change" <|
                \_ ->
                    let
                        start =
                            PolicyForm.policyState policy (Form.init PolicyForm.policyForm)

                        mine =
                            start |> Form.set PolicyForm.policyFields.carryCap (Just 7) |> Form.set PolicyForm.policyFields.notice (Just 3)

                        found =
                            Conflict.merge (PolicyForm.policyConflict Locale.nb)
                                { base = start, mine = mine, theirs = PolicyForm.policyState { policy | carryCapC = 700, halfDays = False } mine }
                    in
                    ( Form.get PolicyForm.policyFields.carryCap found.merged
                    , Form.get PolicyForm.policyFields.notice found.merged
                    , List.map (Conflict.line Locale.nb) found.changes
                    )
                        |> Expect.equal ( Just 7, Just 3, [ "Halve dager tillatt er nå nei." ] )
            , test "a policy: numbers are written as in the field, with decimals only when they have some" <|
                \_ ->
                    let
                        said locale =
                            Conflict.merge (PolicyForm.policyConflict locale)
                                { base = PolicyForm.policyState policy (Form.init PolicyForm.policyForm)
                                , mine = PolicyForm.policyState { policy | carryCapC = 1100 } (Form.init PolicyForm.policyForm)
                                , theirs = PolicyForm.policyState { policy | carryCapC = 700, annualC = 2650, extraFromAge = 60 } (Form.init PolicyForm.policyForm)
                                }
                                |> .changes
                                |> List.map (Conflict.line locale)
                    in
                    [ said Locale.en, said Locale.nb ]
                        |> Expect.equal
                            [ [ "Days a year is now 26.5.", "Extra from age is now 60.", "Largest carry-over (days) is now 7. Saving changes it to 11." ]
                            , [ "Dager i året er nå 26,5.", "Ekstra fra alder er nå 60.", "Største overføring (dager) er nå 7. Lagrer du, blir det 11." ]
                            ]
            , test "a review form: a comment written here and a rating saved elsewhere in the same competency are both kept" <|
                \_ ->
                    let
                        base =
                            { overall = Nothing, summary = Nothing, strengths = Nothing, growth = Nothing, competencies = [ { competency = "delivery", rating = Nothing, comment = Nothing } ] }

                        found =
                            Conflict.merge (ReviewForm.conflictFields Locale.en identity base)
                                { base = base
                                , mine = { base | summary = Just "Mine", competencies = [ { competency = "delivery", rating = Nothing, comment = Just "Good" } ] }
                                , theirs = { base | summary = Just "Theirs", competencies = [ { competency = "delivery", rating = Just 4, comment = Nothing } ] }
                                }
                    in
                    ( found.merged, List.map (Conflict.line Locale.en) found.changes )
                        |> Expect.equal
                            ( { base | summary = Just "Mine", competencies = [ { competency = "delivery", rating = Just 4, comment = Just "Good" } ] }
                            , [ "delivery, rating is now 4.", "Summary is now Theirs. Saving changes it to Mine." ]
                            )
            ]
        , describe "a sheet"
            [ test "a note both wrote is marked on the note, with the new value, and not on the rating" <|
                \_ ->
                    let
                        state =
                            refused [ { id = 2, column = noteColumn, text = "Mine" } ] (Row 2 4 "Theirs" 2)
                    in
                    ( marks state, Grid.canSave state.after state.grid )
                        |> Expect.equal ( [ ( 2, "note", "Changed by someone else. The note is now Theirs." ) ], False )
            , test "keeping the typed values frees the save, with the version of the current row" <|
                \_ ->
                    let
                        state =
                            refused [ { id = 1, column = ratingColumn, text = "5" }, { id = 2, column = noteColumn, text = "Mine" } ] (Row 2 1 "Theirs" 2)

                        kept =
                            { state | grid = SheetConflict.keepMine .id state.rows state.after state.clashes state.grid }
                    in
                    ( marks kept, saved kept )
                        |> Expect.equal ( [], [ Row 1 5 "" 1, Row 2 1 "Mine" 2 ] )
            , test "taking the new values leaves the other typed cells" <|
                \_ ->
                    let
                        state =
                            refused [ { id = 1, column = ratingColumn, text = "5" }, { id = 2, column = noteColumn, text = "Mine" } ] (Row 2 4 "Theirs" 2)

                        taken =
                            { state | grid = SheetConflict.takeTheirs state.after (SheetConflict.open state.after state.grid state.clashes) state.grid }
                    in
                    ( marks taken, saved taken )
                        |> Expect.equal ( [], [ Row 1 5 "" 1 ] )
            , test "a rating typed here and a note saved elsewhere are no clash: the save is free at once and names the news" <|
                \_ ->
                    let
                        state =
                            refused [ { id = 2, column = ratingColumn, text = "5" } ] (Row 2 4 "Theirs" 2)
                    in
                    ( ( marks state, state.clashes ), saved state, String.contains "Person 2: The note is now Theirs" state.notice )
                        |> Expect.equal ( ( [], [] ), [ Row 2 5 "Theirs" 2 ], True )
            , test "another value typed in a marked cell answers it" <|
                \_ ->
                    let
                        state =
                            refused [ { id = 2, column = noteColumn, text = "Mine" } ] (Row 2 4 "Theirs" 2)

                        typed =
                            Grid.setCells state.after [ { id = 2, column = noteColumn, text = "Both" } ] state.grid
                    in
                    ( SheetConflict.open state.after typed state.clashes, Grid.canSave state.after typed )
                        |> Expect.equal ( [], True )
            ]
        ]
