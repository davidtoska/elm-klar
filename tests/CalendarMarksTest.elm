module CalendarMarksTest exposing (suite)

{-| Klar.Calendar: what the marks of a day say. The spoken label of a day is the
date followed by the texts of its marks; the same text given several times is
said once with how many there are, a count without a text says its number, and
a day with more dots than are drawn still names all of them.
-}

import Expect
import Html.Attributes
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Theme exposing (Tone(..))
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


thursday : Date
thursday =
    date 2026 10 22


start : Calendar.State
start =
    Calendar.init "c" |> Calendar.setToday (date 2026 10 20)


day : List Calendar.Marker -> Query.Single ()
day marks =
    Calendar.view (\_ -> ()) [ Calendar.markers marks ] start
        |> Query.fromHtml
        |> Query.find [ Selector.id "c-d-2026-10-22" ]


{-| The declarations of the rule whose selector is exactly this one, at the top
level (`media` is `""`) or inside an `@media` block with that condition; `""`
when there is none. Several blocks with the same condition are all searched.
-}
ruleOf : String -> String -> String
ruleOf media selector =
    String.lines Css.rules
        |> List.filterMap
            (\line ->
                if media == "" then
                    if String.startsWith "@" line then
                        Nothing

                    else
                        Just line

                else if String.startsWith ("@media " ++ media ++ "{") line then
                    Just (String.dropLeft (String.length ("@media " ++ media ++ "{")) line)

                else
                    Nothing
            )
        |> List.concatMap (String.split "}")
        |> List.filterMap
            (\r ->
                if String.startsWith (selector ++ "{") r then
                    Just (String.dropLeft (String.length selector + 1) r)

                else
                    Nothing
            )
        |> List.head
        |> Maybe.withDefault ""


label : String -> Selector.Selector
label text =
    Selector.attribute (Html.Attributes.attribute "aria-label" text)


suite : Test
suite =
    describe "Klar.Calendar marks"
        [ test "a day without marks is the date alone, with no tooltip" <|
            \_ ->
                day []
                    |> Expect.all
                        [ Query.has [ label "Thursday 22 October 2026" ]
                        , Query.hasNot [ Selector.attribute (Html.Attributes.title "") ]
                        ]
        , test "different texts are said in the order they were given" <|
            \_ ->
                day [ Calendar.dot thursday Info "Delivery", Calendar.dot thursday Warning "Order 1042 due" ]
                    |> Query.has [ label "Thursday 22 October 2026, Delivery, Order 1042 due" ]
        , test "the same text several times is said once with how many there are" <|
            \_ ->
                day
                    [ Calendar.dot thursday Warning "Order due"
                    , Calendar.dot thursday Info "Delivery"
                    , Calendar.dot thursday Warning "Order due"
                    , Calendar.dot thursday Warning "Order due"
                    ]
                    |> Expect.all
                        [ Query.has [ label "Thursday 22 October 2026, Order due (3), Delivery" ]
                        , Query.has [ Selector.attribute (Html.Attributes.title "Order due (3)\nDelivery") ]
                        ]
        , test "a count without a text says its number" <|
            \_ ->
                day [ Calendar.count thursday 3 "" ]
                    |> Expect.all
                        [ Query.has [ label "Thursday 22 October 2026, 3" ]
                        , Query.find [ Selector.class "klar-calendar__count" ] >> Query.has [ Selector.text "3" ]
                        ]
        , test "a count with a text says the text, not the number" <|
            \_ ->
                day [ Calendar.count thursday 3 "3 invoices due" ]
                    |> Query.has [ label "Thursday 22 October 2026, 3 invoices due" ]
        , test "a dot without a text adds nothing to the label" <|
            \_ ->
                day [ Calendar.dot thursday Info "" ]
                    |> Expect.all
                        [ Query.has [ label "Thursday 22 October 2026" ]
                        , Query.findAll [ Selector.class "klar-calendar__dot" ] >> Query.count (Expect.equal 1)
                        ]
        , test "more dots than fit: two dots and a plus, and every text is still said" <|
            \_ ->
                day
                    [ Calendar.dot thursday Info "A"
                    , Calendar.dot thursday Success "B"
                    , Calendar.dot thursday Warning "C"
                    , Calendar.dot thursday Danger "D"
                    , Calendar.dot thursday Info "E"
                    ]
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-calendar__dot" ] >> Query.count (Expect.equal 2)
                        , Query.has [ label "Thursday 22 October 2026, A, B, C, D, E" ]
                        , Query.has [ Selector.attribute (Html.Attributes.title "A\nB\nC\nD\nE") ]
                        , Query.findAll [ Selector.class "klar-calendar__dot--more" ] >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.class "klar-calendar__dot--more" ] >> Query.has [ Selector.text "+" ]
                        ]
        , test "the first two dots keep their tones, and the plus comes last" <|
            \_ ->
                day
                    [ Calendar.dot thursday Danger "A"
                    , Calendar.dot thursday Success "B"
                    , Calendar.dot thursday Warning "C"
                    , Calendar.dot thursday Info "D"
                    ]
                    |> Query.find [ Selector.class "klar-calendar__dots" ]
                    |> Query.children []
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.index 0 >> Query.has [ Selector.class "klar-calendar__dot--danger" ]
                        , Query.index 1 >> Query.has [ Selector.class "klar-calendar__dot--success" ]
                        , Query.index 2 >> Query.has [ Selector.class "klar-calendar__dot--more" ]
                        ]
        , test "the dots and the plus are hidden from screen readers (the label says it all)" <|
            \_ ->
                day
                    [ Calendar.dot thursday Info "A"
                    , Calendar.dot thursday Success "B"
                    , Calendar.dot thursday Warning "C"
                    , Calendar.dot thursday Danger "D"
                    ]
                    |> Query.find [ Selector.class "klar-calendar__marks" ]
                    |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ]
        , test "exactly three dots: all three are drawn, with no plus" <|
            \_ ->
                day [ Calendar.dot thursday Info "A", Calendar.dot thursday Success "B", Calendar.dot thursday Warning "C" ]
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-calendar__dot" ] >> Query.count (Expect.equal 3)
                        , Query.findAll [ Selector.class "klar-calendar__dot--more" ] >> Query.count (Expect.equal 0)
                        ]
        , test "counts do not take the room of a dot" <|
            \_ ->
                day
                    [ Calendar.dot thursday Info "A"
                    , Calendar.dot thursday Success "B"
                    , Calendar.dot thursday Warning "C"
                    , Calendar.count thursday 4 "4 invoices due"
                    ]
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-calendar__dot" ] >> Query.count (Expect.equal 3)
                        , Query.findAll [ Selector.class "klar-calendar__dot--more" ] >> Query.count (Expect.equal 0)
                        ]
        , describe "the stylesheet"
            [ test "the plus is muted text the size of a dot" <|
                \_ ->
                    ruleOf "" ".klar-calendar__dot--more"
                        |> Expect.all
                            [ String.contains "color: var(--klar-text-muted)" >> Expect.equal True
                            , String.contains "width: 5px" >> Expect.equal True
                            , String.contains "height: 5px" >> Expect.equal True
                            ]
            , test "on the chosen day the plus is white, like the dots" <|
                \_ ->
                    ruleOf "" ".klar-calendar__day--selected .klar-calendar__dot--more"
                        |> String.contains "color: var(--klar-white)"
                        |> Expect.equal True
            , test "in forced colors the plus takes the system text colour" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            ruleOf "(forced-colors: active)" ".klar-calendar__dot--more"
                                |> Expect.all
                                    [ String.contains "color: CanvasText" >> Expect.equal True
                                    , String.contains "forced-color-adjust: none" >> Expect.equal True
                                    ]
                        , \_ ->
                            ruleOf "(forced-colors: active)" ".klar-calendar__day--selected .klar-calendar__dot--more"
                                |> String.contains "color: HighlightText"
                                |> Expect.equal True
                        ]
                        ()
            ]
        , test "marks on other days do not reach this one" <|
            \_ ->
                day [ Calendar.dot (date 2026 10 23) Info "Delivery" ]
                    |> Query.has [ label "Thursday 22 October 2026" ]
        ]
