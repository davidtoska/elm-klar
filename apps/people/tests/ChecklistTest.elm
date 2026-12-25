module ChecklistTest exposing (suite)

{-| The definition JSON of a checklist (the app's own, plan 3.2) as a `Workflow.Definition`,
and the `Engine` spike of plan 5.7: does an `Engine` run of the onboarding definition follow
the same path as the server's runner?
-}

import Api.Checklist as Checklist
import Dict
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Workflow as Workflow
import Klar.Workflow.Engine as Engine
import Test exposing (Test, describe, test)


onboardingJson : String
onboardingJson =
    """{"nodes":[
  {"id":"start","kind":"input","title_en":"Hired","title_nb":"Ansatt"},
  {"id":"before","kind":"task","title_en":"Before the first day","title_nb":"Før første dag"},
  {"id":"wait","kind":"wait","title_en":"Until the start date","title_nb":"Til startdatoen"},
  {"id":"day1","kind":"task","title_en":"First day","title_nb":"Første dag"},
  {"id":"week1","kind":"task","title_en":"First week","title_nb":"Første uke"},
  {"id":"month1","kind":"task","title_en":"First month","title_nb":"Første måned"},
  {"id":"probation","kind":"decision","title_en":"Probation","title_nb":"Prøvetid"},
  {"id":"done","kind":"output","title_en":"Done","title_nb":"Ferdig"}],
 "edges":[
  {"from":"start","to":"before","label":"","maxVisits":null},
  {"from":"before","to":"wait","label":"","maxVisits":null},
  {"from":"wait","to":"day1","label":"","maxVisits":null},
  {"from":"day1","to":"week1","label":"","maxVisits":null},
  {"from":"week1","to":"month1","label":"","maxVisits":null},
  {"from":"month1","to":"probation","label":"","maxVisits":null},
  {"from":"probation","to":"done","label":"Confirmed","maxVisits":null},
  {"from":"probation","to":"month1","label":"Extended","maxVisits":1},
  {"from":"probation","to":"done","label":"Ended","maxVisits":null}]}"""


definition : Result D.Error (Workflow.Definition String)
definition =
    D.decodeString Checklist.definitionDecoder onboardingJson
        |> Result.map (Checklist.toWorkflow Locale.en "Onboarding")


{-| The ids the engine is at, one after another, from the start until it stops moving.
-}
walk : Engine.Run String -> List String -> Int -> List String
walk run seen fuel =
    case ( Engine.current run, fuel ) of
        ( Just node, f ) ->
            if f <= 0 then
                List.reverse seen

            else if Workflow.kindKey node.kind == "output" then
                List.reverse (node.id :: seen)

            else if node.id == "probation" then
                let
                    label =
                        if List.length (List.filter ((==) "probation") seen) == 0 then
                            "Extended"

                        else
                            "Confirmed"
                in
                walk (Engine.choose label "" run) (node.id :: seen) (f - 1)

            else
                walk (step node run) (node.id :: seen) (f - 1)

        ( Nothing, _ ) ->
            List.reverse seen


{-| What the spike found: an input and a wait take `complete`, a task takes `choose` of its one way out, which has no label.
-}
step : Workflow.Node String -> Engine.Run String -> Engine.Run String
step node run =
    if List.member (Workflow.kindKey node.kind) [ "input", "wait" ] then
        Engine.complete (E.object []) run

    else
        Engine.choose "" "" run


suite : Test
suite =
    describe "Checklist definitions"
        [ test "the definition JSON decodes and the library accepts it" <|
            \_ ->
                definition
                    |> Result.map (\d -> List.map (Workflow.issueText Locale.en d) (Workflow.validate d))
                    |> Expect.equal (Ok [])
        , test "a bounded return is a loop with its limit" <|
            \_ ->
                definition
                    |> Result.map (\d -> d.edges |> List.filter (\e -> e.maxVisits /= Nothing) |> List.map (\e -> ( e.from, e.to, e.label )))
                    |> Expect.equal (Ok [ ( "probation", "month1", "Extended" ) ])
        , test "the Norwegian title follows the language" <|
            \_ ->
                D.decodeString Checklist.definitionDecoder onboardingJson
                    |> Result.map (Checklist.toWorkflow Locale.nb "Opplæring" >> .nodes >> List.map .title >> List.take 2)
                    |> Expect.equal (Ok [ "Ansatt", "Før første dag" ])
        , test "spike: an Engine run walks the path of the server's runner" <|
            \_ ->
                case definition |> Result.map (\d -> Engine.start "spike" d Dict.empty) of
                    Ok (Ok run) ->
                        walk run [] 20
                            |> Expect.equal [ "start", "before", "wait", "day1", "week1", "month1", "probation", "month1", "probation", "done" ]

                    _ ->
                        Expect.fail "the definition did not start"
        ]
