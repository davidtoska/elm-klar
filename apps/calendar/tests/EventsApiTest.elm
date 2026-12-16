module EventsApiTest exposing (suite)

{-| The events list's client side of the contract: a row as `GET api/events` writes it,
and the address of the CSV (the list's search and sort, the filter bar's rule read into
the server's parameters, no page).
-}

import Api.Events as Events
import Expect
import Json.Decode as Decode
import Klar.Rule as Rule
import Klar.Table as Table
import Test exposing (Test, describe, test)


row : String
row =
    """{"calendarId":"olga@example.org","eventId":"abc123","startMs":1773133200000,"endMs":1773136800000,
 "allDay":false,"zone":"Europe/Oslo","role":"owner","invited":false,"response":"accepted","masked":"none",
 "title":"Planning","location":"Hall","organizer":"olga@example.org","attendeeCount":2,"status":"confirmed",
 "tentative":false,"transparent":false,"eventType":"default","recurring":false,"moved":false,"hasRoom":false,
 "calendar":"Olga Organiser","conflict":true}"""


fields : List (Rule.Field Events.Row)
fields =
    [ Rule.choiceField "period" "Period" [ { value = "week", label = "This week" }, { value = "today", label = "Today" } ] (\_ -> "week")
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "conflict" "Conflict" [ { value = "yes", label = "Yes" } ] (\_ -> "yes")
        |> Rule.withOperators [ Rule.Is ]
    ]


query : Table.Query
query =
    { search = " plan & budget ", sort = [ ( Table.columnId "title", Table.Descending ) ], filters = [], page = 3, pageSize = 25 }


suite : Test
suite =
    describe "api/events"
        [ test "a row carries the occurrence, the calendar name and the conflict flag" <|
            \_ ->
                case Decode.decodeString Events.rowDecoder row of
                    Ok decoded ->
                        Expect.equal { title = decoded.occurrence.title, calendar = decoded.calendar, conflict = decoded.conflict, id = Events.rowId decoded }
                            { title = "Planning", calendar = "Olga Organiser", conflict = True, id = "olga@example.org/abc123/1773133200000" }

                    Err problem ->
                        Expect.fail (Decode.errorToString problem)
        , test "a row without the two extra fields still decodes" <|
            \_ ->
                Decode.decodeString Events.rowDecoder (String.replace ",\n \"calendar\":\"Olga Organiser\",\"conflict\":true" "" row)
                    |> Result.map (\decoded -> ( decoded.calendar, decoded.conflict ))
                    |> Expect.equal (Ok ( "", False ))
        , test "the CSV address holds the search, the sort and the filters, and no page" <|
            \_ ->
                Events.csvUrl fields { query = query, rule = Rule.allOf [ Rule.is "period" "week", Rule.is "conflict" "yes" ] }
                    |> Expect.equal "api/events/export.csv?sort=title&dir=desc&q=plan%20%26%20budget&conflict=yes&period=week"
        , test "no filters, no parameters" <|
            \_ ->
                Events.csvUrl fields { query = { query | search = "", sort = [] }, rule = Rule.emptyGroup }
                    |> Expect.equal "api/events/export.csv"
        ]
