module ProjectDraftTest exposing (suite)

import Api exposing (ProjectDetail)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Form as Form
import Klar.Locale as Locale
import Page.ProjectSettings.General as General
import Test exposing (Test, describe, test)


{-| The project as the server sends it.
-}
project : { name : String, description : String, lead : Maybe Int } -> Result D.Error ProjectDetail
project p =
    D.decodeValue Api.projectDetailDecoder
        (E.object
            [ ( "id", E.int 1 )
            , ( "key", E.string "WEB" )
            , ( "name", E.string p.name )
            , ( "description", E.string p.description )
            , ( "leadId", Maybe.map E.int p.lead |> Maybe.withDefault E.null )
            , ( "leadName", E.string "" )
            , ( "archived", E.bool False )
            , ( "issueCount", E.int 0 )
            , ( "openCount", E.int 0 )
            , ( "createdAt", E.string "2026-12-16T10:00:00Z" )
            , ( "visibility", E.string "workspace" )
            , ( "health", E.string "onTrack" )
            , ( "healthWhy", E.string "" )
            , ( "people", E.list E.string [] )
            , ( "workflow", E.list E.string [] )
            , ( "members", E.list E.string [] )
            , ( "labels", E.list E.string [] )
            ]
        )


opened : Result D.Error ProjectDetail
opened =
    project { name = "Web", description = "Old", lead = Just 7 }


newer : Result D.Error ProjectDetail
newer =
    project { name = "Web", description = "By Ivar", lead = Nothing }


typed : ProjectDetail -> Form.State ()
typed detail =
    Form.init General.form
        |> General.fill detail
        |> Form.set General.fields.name "Typed"


body : General.Base -> Form.State () -> String
body base state =
    case (Form.submit Locale.en General.form state).request of
        Just request ->
            E.encode 0 (General.encode base state request.values)

        Nothing ->
            "the form is not valid"


with : (ProjectDetail -> ProjectDetail -> Expect.Expectation) -> Expect.Expectation
with check =
    case ( opened, newer ) of
        ( Ok before, Ok now ) ->
            check before now

        ( Err error, _ ) ->
            Expect.fail (D.errorToString error)

        ( _, Err error ) ->
            Expect.fail (D.errorToString error)


suite : Test
suite =
    describe "The project form when two people change the project"
        [ test "a save sends what was changed and what it was before, and nothing else" <|
            \_ ->
                with
                    (\before _ ->
                        body (General.baseOf before) (typed before)
                            |> Expect.equal "{\"base\":{\"name\":\"Web\"},\"name\":\"Typed\"}"
                    )
        , test "a draft that comes back over a lost session keeps what was typed and shows the rest as it is now" <|
            \_ ->
                with
                    (\before now ->
                        let
                            ( base, back ) =
                                General.applyDraft (General.draftOf (General.baseOf before) (typed before)) now (Form.init General.form)
                        in
                        ( Form.get General.fields.name back, Form.get General.fields.description back, body base back )
                            |> Expect.equal ( "Typed", "By Ivar", "{\"base\":{\"name\":\"Web\"},\"name\":\"Typed\"}" )
                    )
        , test "a field both have changed is still sent with the value the person saw" <|
            \_ ->
                with
                    (\before now ->
                        let
                            ( base, back ) =
                                General.rebase (General.baseOf before) now (typed before |> Form.set General.fields.description "Mine")
                        in
                        body base back
                            |> Expect.equal "{\"base\":{\"name\":\"Web\",\"description\":\"Old\"},\"name\":\"Typed\",\"description\":\"Mine\"}"
                    )
        , test "a draft that does not decode leaves the project as it is" <|
            \_ ->
                with
                    (\_ now ->
                        General.applyDraft (E.string "not an object") now (Form.init General.form)
                            |> Tuple.second
                            |> Form.get General.fields.description
                            |> Expect.equal "By Ivar"
                    )
        ]
