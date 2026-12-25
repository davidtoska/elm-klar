module Api.Review exposing
    ( Competency
    , Counterpart
    , Cycle
    , CycleDetail
    , DepartmentProgress
    , EmployeeReview
    , Form
    , Mine
    , MyForm
    , MyResult
    , Participant
    , audienceFields
    , audienceProblem
    , audienceQuery
    , audienceRule
    , competencyIds
    , cycleDecoder
    , cycleDetailDecoder
    , cyclesDecoder
    , employeeReviewsDecoder
    , formDecoder
    , mineDecoder
    , nextPhase
    , participantsAnswer
    , phases
    )

{-| Review cycles, forms and results as the server sends them (plan 3.1, 3.2, 6), and the
audience of a cycle: the query of an employee list, edited as a `Rule`.
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Url


type alias Cycle =
    { id : Int
    , name : String
    , periodFrom : String
    , periodTo : String
    , selfDue : String
    , managerDue : String
    , calibrationDue : String
    , audience : String
    , status : String
    , version : Int
    , audienceCount : Int
    , formsTotal : Int
    , formsSubmitted : Int
    , unfinished : Int
    }


type alias DepartmentProgress =
    { department : String, total : Int, submitted : Int }


type alias CycleDetail =
    { cycle : Cycle, byDepartment : List DepartmentProgress }


type alias Participant =
    { id : Int
    , name : String
    , department : String
    , selfStatus : String
    , managerStatus : String
    , selfFormId : Int
    , managerFormId : Int
    }


type alias Competency =
    { competency : String, rating : Int, comment : String }


type alias Counterpart =
    { kind : String
    , authorName : String
    , overall : Int
    , summary : String
    , strengths : String
    , growth : String
    , competencies : List Competency
    }


type alias Form =
    { id : Int
    , cycleId : Int
    , cycleName : String
    , cycleStatus : String
    , kind : String
    , employeeId : Int
    , employeeName : String
    , authorName : String
    , status : String
    , overall : Int
    , summary : String
    , strengths : String
    , growth : String
    , version : Int
    , competencies : List Competency
    , canEdit : Bool
    , due : String
    , counterpart : Maybe Counterpart
    , final : Int
    , shared : Bool
    , acknowledged : Bool
    , canAcknowledge : Bool
    }


type alias MyForm =
    { id : Int
    , cycleId : Int
    , cycleName : String
    , cycleStatus : String
    , kind : String
    , employeeId : Int
    , employeeName : String
    , status : String
    , due : String
    }


type alias MyResult =
    { cycleId : Int, cycleName : String, final : Int, acknowledged : Bool }


type alias EmployeeReview =
    { cycleId : Int
    , cycleName : String
    , cycleStatus : String
    , selfFormId : Int
    , selfStatus : String
    , managerFormId : Int
    , managerStatus : String
    , final : Int
    }


type alias Mine =
    { mine : List MyForm, toWrite : List MyForm, results : List MyResult }


{-| The five rows of every form, in the server's order.
-}
competencyIds : List String
competencyIds =
    [ "delivery", "collaboration", "craft", "ownership", "leadership" ]


phases : List String
phases =
    [ "draft", "self", "manager", "calibration", "shared", "closed" ]


nextPhase : String -> Maybe String
nextPhase status =
    phases
        |> List.drop 1
        |> List.map2 Tuple.pair phases
        |> List.filter (\( from, _ ) -> from == status)
        |> List.head
        |> Maybe.map Tuple.second



-- Decoders


cycleDecoder : Decoder Cycle
cycleDecoder =
    D.succeed Cycle
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "periodFrom" D.string)
        |> andMap (D.field "periodTo" D.string)
        |> andMap (D.field "selfDue" D.string)
        |> andMap (D.field "managerDue" D.string)
        |> andMap (D.field "calibrationDue" D.string)
        |> andMap (D.field "audience" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.oneOf [ D.field "audienceCount" D.int, D.succeed 0 ])
        |> andMap (D.field "formsTotal" D.int)
        |> andMap (D.field "formsSubmitted" D.int)
        |> andMap (D.field "unfinished" D.int)


cyclesDecoder : Decoder (List Cycle)
cyclesDecoder =
    D.field "items" (D.list cycleDecoder)


cycleDetailDecoder : Decoder CycleDetail
cycleDetailDecoder =
    D.map2 CycleDetail
        (D.field "cycle" cycleDecoder)
        (D.field "byDepartment"
            (D.list
                (D.map3 DepartmentProgress
                    (D.field "department" D.string)
                    (D.field "total" D.int)
                    (D.field "submitted" D.int)
                )
            )
        )


participantDecoder : Decoder Participant
participantDecoder =
    D.succeed Participant
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "department" D.string)
        |> andMap (D.field "selfStatus" D.string)
        |> andMap (D.field "managerStatus" D.string)
        |> andMap (D.field "selfFormId" D.int)
        |> andMap (D.field "managerFormId" D.int)


participantsAnswer : Decoder (ServerList.Answer Participant)
participantsAnswer =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list participantDecoder))
        (D.field "total" D.int)


competencyDecoder : Decoder Competency
competencyDecoder =
    D.map3 Competency
        (D.field "competency" D.string)
        (D.field "rating" D.int)
        (D.field "comment" D.string)


counterpartDecoder : Decoder Counterpart
counterpartDecoder =
    D.succeed Counterpart
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "authorName" D.string)
        |> andMap (D.field "overall" D.int)
        |> andMap (D.field "summary" D.string)
        |> andMap (D.field "strengths" D.string)
        |> andMap (D.field "growth" D.string)
        |> andMap (D.field "competencies" (D.list competencyDecoder))


formDecoder : Decoder Form
formDecoder =
    D.succeed Form
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "cycleId" D.int)
        |> andMap (D.field "cycleName" D.string)
        |> andMap (D.field "cycleStatus" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "authorName" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "overall" D.int)
        |> andMap (D.field "summary" D.string)
        |> andMap (D.field "strengths" D.string)
        |> andMap (D.field "growth" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "competencies" (D.list competencyDecoder))
        |> andMap (D.oneOf [ D.field "canEdit" D.bool, D.succeed False ])
        |> andMap (D.field "due" D.string)
        |> andMap (D.oneOf [ D.field "counterpart" (D.nullable counterpartDecoder), D.succeed Nothing ])
        |> andMap (D.oneOf [ D.field "final" D.int, D.succeed 0 ])
        |> andMap (D.oneOf [ D.field "shared" D.bool, D.succeed False ])
        |> andMap (D.oneOf [ D.field "acknowledgedAt" (D.nullable D.int |> D.map ((/=) Nothing)), D.succeed False ])
        |> andMap (D.oneOf [ D.field "canAcknowledge" D.bool, D.succeed False ])


myFormDecoder : Decoder MyForm
myFormDecoder =
    D.succeed MyForm
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "cycleId" D.int)
        |> andMap (D.field "cycleName" D.string)
        |> andMap (D.field "cycleStatus" D.string)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "due" D.string)


employeeReviewsDecoder : Decoder (List EmployeeReview)
employeeReviewsDecoder =
    D.field "items"
        (D.list
            (D.succeed EmployeeReview
                |> andMap (D.field "cycleId" D.int)
                |> andMap (D.field "cycleName" D.string)
                |> andMap (D.field "cycleStatus" D.string)
                |> andMap (D.field "selfFormId" D.int)
                |> andMap (D.field "selfStatus" D.string)
                |> andMap (D.field "managerFormId" D.int)
                |> andMap (D.field "managerStatus" D.string)
                |> andMap (D.field "final" D.int)
            )
        )


mineDecoder : Decoder Mine
mineDecoder =
    D.map3 Mine
        (D.field "mine" (D.list myFormDecoder))
        (D.field "toWrite" (D.list myFormDecoder))
        (D.field "results"
            (D.list
                (D.map4 MyResult
                    (D.field "cycleId" D.int)
                    (D.field "cycleName" D.string)
                    (D.field "final" D.int)
                    (D.field "acknowledgedAt" (D.nullable D.int |> D.map ((/=) Nothing)))
                )
            )
        )



-- The audience: the filters of the employee list, as a rule


choiceNames : List String
choiceNames =
    [ "department", "location", "employmentType", "level" ]


audienceFields : Locale -> List ( String, String ) -> List (Rule.Field ())
audienceFields lang departments =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        choices pairs =
            List.map (\( value, label ) -> { value = value, label = label }) pairs

        only =
            Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        same values =
            List.map (\v -> ( v, v )) values
    in
    [ Rule.bareField "department" (pick "Avdeling" "Department") (Rule.choiceKind (choices departments)) |> only
    , Rule.bareField "location" (pick "Sted" "Location") (Rule.choiceKind (choices (same [ "Oslo", "Bergen", "Trondheim", "Stavanger", "Stockholm", "Copenhagen", "London", "Remote" ]))) |> only
    , Rule.bareField "employmentType"
        (pick "Ansettelsestype" "Employment type")
        (Rule.choiceKind
            (choices
                [ ( "permanent", pick "Fast" "Permanent" )
                , ( "fixed_term", pick "Midlertidig" "Fixed term" )
                , ( "contractor", pick "Innleid" "Contractor" )
                , ( "intern", pick "Praktikant" "Intern" )
                ]
            )
        )
        |> only
    , Rule.bareField "level" (pick "Nivå" "Level") (Rule.choiceKind (choices (same [ "1", "2", "3", "4", "5", "6", "7" ]))) |> only
    , Rule.bareField "hireDate" (pick "Ansatt senest" "Hired on or before") Rule.dateKind |> Rule.withOperators [ Rule.OnOrBefore ]
    ]


{-| The query of `GET /api/employees` the rule stands for. A half-typed condition asks for nothing.
-}
audienceQuery : List (Rule.Field ()) -> Rule.Rule -> String
audienceQuery fields rule =
    let
        choice name =
            Rule.valuesOf fields name rule
                |> Maybe.andThen
                    (\values ->
                        if List.isEmpty values then
                            Nothing

                        else
                            Just (name ++ "=" ++ String.join "," (List.map Url.percentEncode values))
                    )

        hired =
            Rule.conditionsOn fields "hireDate" rule
                |> List.concatMap .values
                |> List.filter (\day -> String.length day == 10)
                -- the address holds one day; who was hired before two days was hired before the first
                |> List.minimum
                |> Maybe.map (\day -> [ "to=" ++ day ])
                |> Maybe.withDefault []
    in
    (List.filterMap choice choiceNames ++ hired) |> String.join "&"


{-| Why a rule cannot be stored as an audience. The query holds one list of values for each field,
all of which must fit, so what it cannot say would be left out and the cycle would go to more
people than the rule names. An unfinished condition is not one of these: `RuleBuilder.issues` has it.
-}
audienceProblem : Locale -> List (Rule.Field ()) -> Rule.Rule -> Maybe String
audienceProblem lang fields rule =
    let
        oneField children =
            case List.filterMap conditionField children of
                first :: rest ->
                    List.all ((==) first) rest && List.member first choiceNames

                [] ->
                    True

        conditionField child =
            case child of
                Rule.ConditionRule c ->
                    Just c.field

                Rule.GroupRule _ ->
                    Nothing

        fits =
            case Rule.settled fields rule of
                Rule.GroupRule g ->
                    not g.negated
                        && List.all (\child -> conditionField child /= Nothing) g.children
                        && (g.combinator == Rule.All || List.length g.children < 2 || oneField g.children)

                Rule.ConditionRule _ ->
                    True
    in
    if not fits then
        Just (Locale.pick lang { nb = "Målgruppen er de som oppfyller alle vilkårene. Velg «Alle».", en = "The audience is the people who meet all the conditions. Choose \"All\"." })

    else if List.any (\name -> Rule.valuesOf fields name rule == Just []) choiceNames then
        Just (Locale.pick lang { nb = "Ingen kan passe til begge vilkårene. Velg flere verdier i ett vilkår i stedet.", en = "Nobody can fit both conditions. Choose several values in one condition instead." })

    else
        Nothing


audienceRule : String -> Rule.Rule
audienceRule query =
    let
        part pair =
            case String.split "=" pair of
                [ name, value ] ->
                    if List.member name choiceNames then
                        Just (Rule.isAnyOf name (String.split "," value |> List.filterMap Url.percentDecode))

                    else if name == "to" then
                        Just (Rule.when "hireDate" Rule.OnOrBefore [ value ])

                    else
                        Nothing

                _ ->
                    Nothing
    in
    String.split "&" query |> List.filterMap part |> Rule.allOf
