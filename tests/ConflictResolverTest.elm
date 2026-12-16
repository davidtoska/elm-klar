module ConflictResolverTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.ConflictResolver as Conflict
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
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


chooseAll : String -> List (Conflict.Field String) -> Result String Conflict.State
chooseAll buttonText fields =
    resolver [] fields (Conflict.init "c")
        |> Query.fromHtml
        |> Query.find [ S.tag "button", S.containing [ S.text buttonText ] ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    ConflictMsg inner ->
                        Ok (Tuple.first (Conflict.update inner (Conflict.init "c")))

                    Apply _ ->
                        Err "expected a choice"
            )


type Service
    = Delivery
    | Pickup


serviceName : Service -> String
serviceName service =
    case service of
        Delivery ->
            "Delivery"

        Pickup ->
            "Pickup"


serviceVersions : { base : Maybe Service, yours : Maybe Service, theirs : Maybe Service }
serviceVersions =
    { base = Just Delivery, yours = Just Pickup, theirs = Nothing }


serviceField : Conflict.Field String
serviceField =
    Conflict.fieldWith serviceName "service" "Service" serviceVersions


cooledVersions : { base : Maybe Bool, yours : Maybe Bool, theirs : Maybe Bool }
cooledVersions =
    { base = Just False, yours = Just False, theirs = Just True }


cooledField : Conflict.Field String
cooledField =
    Conflict.fieldWith yesNo "cooled" "Cooled" cooledVersions


yesNo : Bool -> String
yesNo flag =
    if flag then
        "Yes"

    else
        "No"


priceVersions : { base : Maybe Money, yours : Maybe Money, theirs : Maybe Money }
priceVersions =
    { base = Money.fromMinor Money.nok 10000, yours = Money.fromMinor Money.nok 12550, theirs = Money.fromMinor Money.nok 9900 }


priceField : Conflict.Field String
priceField =
    Conflict.fieldWith (Money.toString Locale.en) "price" "Price" priceVersions


priceText : Int -> String
priceText minor =
    Money.fromMinor Money.nok minor |> Maybe.map (Money.toString Locale.en) |> Maybe.withDefault ""


podVersions : { base : Maybe Bool, yours : Maybe Bool, theirs : Maybe Bool }
podVersions =
    { base = Just False, yours = Just True, theirs = Nothing }


tailVersions : { base : Maybe Bool, yours : Maybe Bool, theirs : Maybe Bool }
tailVersions =
    { base = Nothing, yours = Just False, theirs = Just True }


flagFields : List (Conflict.Field String)
flagFields =
    [ Conflict.fieldWith yesNo "pod" "Proof of delivery" podVersions, Conflict.fieldWith yesNo "tail" "Tail lift" tailVersions ]


typedFields : List (Conflict.Field String)
typedFields =
    [ conflicting, serviceField, cooledField, priceField ]


suite : Test
suite =
    describe "ConflictResolver"
        [ describe "Typed fields"
            [ test "a field resolved automatically gives the winning typed value" <|
                \_ ->
                    Conflict.resolvedValue Ids.string yesNo "cooled" cooledVersions (Conflict.init "c")
                        |> Expect.equal (Just (Just True))
            , test "an unresolved typed field gives Nothing" <|
                \_ ->
                    Conflict.resolvedValue Ids.string (Money.toString Locale.en) "price" priceVersions (Conflict.init "c")
                        |> Expect.equal Nothing
            , test "the shown text comes from the display function" <|
                \_ ->
                    resolver [] typedFields (Conflict.init "c")
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.text (priceText 12550) ]
                            , Query.has [ S.text "Pickup" ]
                            , Query.has [ S.text "Yes" ]
                            , Query.has [ S.text "Not provided" ]
                            ]
            , test "choosing yours gives the typed values of every field" <|
                \_ ->
                    chooseAll "Use all yours" typedFields
                        |> Result.map
                            (\state ->
                                ( Conflict.resolvedValue Ids.string serviceName "service" serviceVersions state
                                , Conflict.resolvedValue Ids.string (Money.toString Locale.en) "price" priceVersions state
                                , Conflict.resolvedValue Ids.string yesNo "cooled" cooledVersions state
                                )
                            )
                        |> Expect.equal (Ok ( Just (Just Pickup), Just (Money.fromMinor Money.nok 12550), Just (Just True) ))
            , test "choosing theirs can resolve to absent" <|
                \_ ->
                    chooseAll "Use all theirs" typedFields
                        |> Result.map (Conflict.resolvedValue Ids.string serviceName "service" serviceVersions)
                        |> Expect.equal (Ok (Just Nothing))
            , test "resolved gives the shown text of typed fields" <|
                \_ ->
                    chooseAll "Use all yours" typedFields
                        |> Result.map (Conflict.resolved Ids.string typedFields)
                        |> Expect.equal (Ok (Ok [ ( "name", Just "Aurora AS" ), ( "service", Just "Pickup" ), ( "cooled", Just "Yes" ), ( "price", Just (priceText 12550) ) ]))
            , test "a choice made against other versions no longer resolves the field" <|
                \_ ->
                    let
                        newer =
                            { priceVersions | theirs = Money.fromMinor Money.nok 9500 }
                    in
                    chooseAll "Use all yours" typedFields
                        |> Result.map (Conflict.resolvedValue Ids.string (Money.toString Locale.en) "price" newer)
                        |> Expect.equal (Ok Nothing)
            , test "values are compared with ==, not by their text" <|
                \_ ->
                    let
                        versions =
                            { base = Just 1.0, yours = Just 1.0, theirs = Just 1.004 }
                    in
                    Conflict.resolvedValue Ids.string (\n -> String.fromInt (round n)) "weight" versions (Conflict.init "c")
                        |> Expect.equal (Just (Just 1.004))
            , test "typed values equal in all three versions are hidden" <|
                \_ ->
                    resolver [] [ Conflict.fieldWith yesNo "pod" "Proof of delivery" { base = Just True, yours = Just True, theirs = Just True }, priceField ] (Conflict.init "c")
                        |> Query.fromHtml
                        |> legends
                        |> Query.count (Expect.equal 1)
            , test "the versions of another field under this id give Nothing, not a wrong value" <|
                \_ ->
                    chooseAll "Use all yours" flagFields
                        |> Result.map (\state -> ( Conflict.resolvedValue Ids.string yesNo "pod" tailVersions state, Conflict.resolvedValue Ids.string yesNo "tail" podVersions state ))
                        |> Expect.equal (Ok ( Nothing, Nothing ))
            , test "the right id and versions after the same choice give the chosen values" <|
                \_ ->
                    chooseAll "Use all yours" flagFields
                        |> Result.map (\state -> ( Conflict.resolvedValue Ids.string yesNo "pod" podVersions state, Conflict.resolvedValue Ids.string yesNo "tail" tailVersions state ))
                        |> Expect.equal (Ok ( Just (Just True), Just (Just False) ))
            , test "another display function gives Nothing" <|
                \_ ->
                    chooseAll "Use all yours" flagFields
                        |> Result.map
                            (Conflict.resolvedValue Ids.string
                                (\flag ->
                                    if flag then
                                        "On"

                                    else
                                        "Off"
                                )
                                "pod"
                                podVersions
                            )
                        |> Expect.equal (Ok Nothing)
            , test "an id that was never shown still merges its own versions automatically" <|
                \_ ->
                    Conflict.resolvedValue Ids.string yesNo "other" { base = Just False, yours = Just False, theirs = Just True } (Conflict.init "c")
                        |> Expect.equal (Just (Just True))
            , test "resolvedValue reads a text field from its own versions" <|
                \_ ->
                    Conflict.resolvedValue Ids.string identity "city" { base = Just "Oslo", yours = Just "Oslo", theirs = Just "Bergen" } (Conflict.init "c")
                        |> Expect.equal (Just (Just "Bergen"))
            ]
        , describe "Only differing fields by default"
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
