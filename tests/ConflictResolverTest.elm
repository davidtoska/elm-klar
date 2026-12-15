module ConflictResolverTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ConflictResolver as Conflict
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = Apply (List ( String, Maybe String ))
    | ConflictMsg Conflict.Msg


same : Conflict.Field String
same =
    Conflict.field "code" "Code" { base = Just "A1", yours = Just "A1", theirs = Just "A1" }


theirsOnly : Conflict.Field String
theirsOnly =
    Conflict.field "city" "City" { base = Just "Oslo", yours = Just "Oslo", theirs = Just "Bergen" }


conflicting : Conflict.Field String
conflicting =
    Conflict.field "name" "Name" { base = Just "Aurora", yours = Just "Aurora AS", theirs = Just "Aurora Ltd" }


mixed : List (Conflict.Field String)
mixed =
    [ same, theirsOnly, conflicting ]


resolver : List (Conflict.Attribute String Msg) -> List (Conflict.Field String) -> Conflict.State -> Html Msg
resolver attributes fields state =
    Conflict.view ConflictMsg (Conflict.onApply Apply :: attributes) { label = "Resolve", ids = Ids.string, fields = Remote.Loaded fields } state


norwegian : Conflict.Attribute String Msg
norwegian =
    Conflict.settings (Settings.withLocale Locale.nb Settings.default)


legends : Query.Single Msg -> Query.Multiple Msg
legends =
    Query.findAll [ S.tag "legend" ]


chooseYours : List (Conflict.Field String) -> Conflict.State -> Result String Conflict.State
chooseYours fields state =
    resolver [] fields state
        |> Query.fromHtml
        |> Query.findAll [ S.tag "input", S.attribute (Attr.type_ "radio") ]
        |> Query.first
        |> Event.simulate (Event.check True)
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    ConflictMsg inner ->
                        Ok (Tuple.first (Conflict.update inner state))

                    Apply _ ->
                        Err "expected a choice"
            )


suite : Test
suite =
    describe "ConflictResolver"
        [ describe "Only differing fields by default"
            [ test "a field equal in all three versions is not shown" <|
                \_ ->
                    resolver [] mixed (Conflict.init "c")
                        |> Query.fromHtml
                        |> Expect.all
                            [ legends >> Query.count (Expect.equal 2)
                            , Query.hasNot [ S.tag "legend", S.containing [ S.text "Code" ] ]
                            , Query.has [ S.tag "legend", S.containing [ S.text "City" ] ]
                            ]
            , test "the count covers the shown fields and says how many are not shown" <|
                \_ ->
                    resolver [] mixed (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.has [ S.text "1 unresolved of 2, 1 unchanged field hidden" ]
            , test "several hidden fields are counted in the plural" <|
                \_ ->
                    resolver [] (Conflict.field "note" "Note" { base = Nothing, yours = Nothing, theirs = Nothing } :: mixed) (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.has [ S.text "1 unresolved of 2, 2 unchanged fields hidden" ]
            , test "the Norwegian count is singular for one" <|
                \_ ->
                    resolver [ norwegian ] mixed (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.has [ S.text "1 uløst av 2, 1 uendret felt skjult" ]
            , test "the Norwegian count is plural for two" <|
                \_ ->
                    resolver [ norwegian ]
                        (Conflict.field "note" "Note" { base = Nothing, yours = Nothing, theirs = Nothing }
                            :: Conflict.field "zip" "Zip" { base = Just "1", yours = Just "2", theirs = Just "3" }
                            :: mixed
                        )
                        (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.has [ S.text "2 uløste av 3, 2 uendrede felt skjult" ]
            , test "when nothing differs the status region says so" <|
                \_ ->
                    resolver [] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.findAll [ S.attribute (Attr.attribute "role" "status"), S.containing [ S.text "No differences: every field is the same in all three versions." ] ]
                        |> Query.count (Expect.atLeast 1)
            , test "the status has no count when nothing differs" <|
                \_ ->
                    resolver [] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.hasNot [ S.text "unresolved of" ]
            , test "showUnchangedFields with nothing hidden draws the plain count and no no-differences text" <|
                \_ ->
                    resolver [ Conflict.showUnchangedFields ] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Expect.all
                            [ legends >> Query.count (Expect.equal 1)
                            , Query.has [ S.text "0 unresolved of 1" ]
                            , Query.hasNot [ S.text "No differences" ]
                            , Query.hasNot [ S.text "hidden" ]
                            ]
            , test "showUnchangedFields lists every field" <|
                \_ ->
                    resolver [ Conflict.showUnchangedFields ] mixed (Conflict.init "c")
                        |> Query.fromHtml
                        |> Expect.all
                            [ legends >> Query.count (Expect.equal 3)
                            , Query.has [ S.text "1 unresolved of 3" ]
                            ]
            , test "when nothing differs the resolver says so" <|
                \_ ->
                    resolver [] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Expect.all
                            [ legends >> Query.count (Expect.equal 0)
                            , Query.has [ S.text "No differences: every field is the same in all three versions." ]
                            ]
            , test "the no-differences text is in Norwegian with a Norwegian locale" <|
                \_ ->
                    resolver [ norwegian ] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.has [ S.text "Ingen forskjeller: alle feltene er like i alle tre versjonene." ]
            , test "applying with nothing different returns the unchanged values" <|
                \_ ->
                    resolver [] [ same ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.find [ S.tag "button", S.containing [ S.text "Apply resolved values" ] ]
                        |> Event.simulate Event.click
                        |> Event.expect (Apply [ ( "code", Just "A1" ) ])
            , test "applying carries hidden unchanged fields in input order" <|
                \_ ->
                    chooseYours mixed (Conflict.init "c")
                        |> Result.map (Conflict.resolved Ids.string mixed)
                        |> Expect.equal (Ok (Ok [ ( "code", Just "A1" ), ( "city", Just "Bergen" ), ( "name", Just "Aurora AS" ) ]))
            , test "the apply button sends hidden fields too" <|
                \_ ->
                    chooseYours mixed (Conflict.init "c")
                        |> Result.map (resolver [] mixed >> Query.fromHtml >> Query.find [ S.tag "button", S.containing [ S.text "Apply resolved values" ] ] >> Event.simulate Event.click >> Event.toResult)
                        |> Expect.equal (Ok (Ok (Apply [ ( "code", Just "A1" ), ( "city", Just "Bergen" ), ( "name", Just "Aurora AS" ) ])))
            , test "absent in all three versions counts as unchanged" <|
                \_ ->
                    resolver [] [ Conflict.field "note" "Note" { base = Nothing, yours = Nothing, theirs = Nothing }, theirsOnly ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> legends
                        |> Query.count (Expect.equal 1)
            , test "the same edit on both sides is still shown" <|
                \_ ->
                    resolver [] [ Conflict.field "city" "City" { base = Just "Oslo", yours = Just "Bergen", theirs = Just "Bergen" } ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> legends
                        |> Query.count (Expect.equal 1)
            , test "hidden fields leave no controls behind" <|
                \_ ->
                    resolver [] mixed (Conflict.init "c")
                        |> Query.fromHtml
                        |> Query.findAll [ S.tag "input" ]
                        |> Query.count (Expect.equal 2)
            ]
        , describe "Repeating rows as one field per row"
            [ test "a row added on one side and removed on the other are both kept automatically" <|
                \_ ->
                    Conflict.resolved Ids.string
                        [ Conflict.field "row-1" "Contact 1" { base = Just "Ada", yours = Just "Ada", theirs = Nothing }
                        , Conflict.field "row-2" "Contact 2" { base = Nothing, yours = Just "Bo", theirs = Nothing }
                        ]
                        (Conflict.init "c")
                        |> Expect.equal (Ok [ ( "row-1", Nothing ), ( "row-2", Just "Bo" ) ])
            , test "a row edited on one side and removed on the other needs a choice" <|
                \_ ->
                    Conflict.resolved Ids.string
                        [ Conflict.field "row-1" "Contact 1" { base = Just "Ada", yours = Just "Ada L.", theirs = Nothing } ]
                        (Conflict.init "c")
                        |> Expect.equal (Err [ "row-1" ])
            ]
        ]
