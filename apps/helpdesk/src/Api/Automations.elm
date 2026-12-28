module Api.Automations exposing
    ( Action
    , Automation
    , DryRun
    , Options
    , actionKinds
    , actionName
    , actionValueChoices
    , automation
    , closedNote
    , conditionOperators
    , decodeCount
    , decodeDryRun
    , emptyOptions
    , encode
    , events
    , everyTicket
    , fields
    , fromWire
    , kindName
    , list
    , notListed
    , optionRequests
    , replyText
    , sentence
    , summary
    , toWire
    , wireOperator
    , withHidden
    , withPair
    )

{-| Automations as the server holds them (`/api/automations`) and the conversion between
Klar's `Rule` and the wire format of plan section 6:
`{ combinator, conditions: [ { field, op, values } ] }`. The builder is one level
deep (`maxDepth 1`), so a rule is one group of conditions.
-}

import Api
import Api.Changes as Changes exposing (Change)
import Api.Tickets as Tickets
import Copy
import Copy.Customers
import Copy.Names as Names
import Copy.NewTicket
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Operator(..))
import Set
import Time


type alias Action =
    { kind : String, value : String }


type alias Automation =
    { id : Int
    , name : String
    , description : String
    , kind : String
    , event : String
    , combinator : String
    , conditions : List { field : String, op : String, values : List String }
    , actions : List Action
    , ruleJson : String
    , position : Int
    , active : Bool
    , runCount : Int
    , lastRunAt : Maybe Time.Posix
    , version : Int
    }


type alias DryRun =
    { total : Int
    , items : List { ticketId : Int, subject : String, outcome : String, detail : String, changes : List Change }
    }


{-| The names the choice fields and action values can show: (value, label) pairs.
-}
type alias Options =
    { queues : List ( String, String )
    , tags : List ( String, String )
    , topics : List ( String, String )
    , users : List ( String, String )
    , workers : List ( String, String )
    , macros : List ( String, String )

    -- the lists the server has answered: an id that is not in one of them is hidden, not late
    , answered : List String
    }


emptyOptions : Options
emptyOptions =
    { queues = [], tags = [], topics = [], users = [], workers = [], macros = [], answered = [] }


{-| The options with what this rule names and the server does not list for this person: a queue
that is restricted, and a macro of such a queue, of another queue or switched off. `words` are what
to call them, in a sentence or in a list.
-}
withHidden : { queue : String, macro : String } -> { rule | conditions : List { field : String, op : String, values : List String }, actions : List Action } -> Options -> Options
withHidden words rule o =
    let
        valuesOf kinds =
            List.filter (\a -> List.member a.kind kinds && String.toInt a.value /= Nothing) rule.actions |> List.map .value

        hidden name label values listed =
            if List.member name o.answered then
                List.filter (\v -> not (List.any (\( id, _ ) -> id == v) listed)) values
                    |> Set.fromList
                    |> Set.toList
                    |> List.map (\v -> ( v, label ))
                    |> List.append listed

            else
                listed
    in
    { o
        | queues =
            hidden "queues"
                words.queue
                (valuesOf [ "setQueue", "assignRoundRobin" ] ++ List.concatMap .values (List.filter (\c -> c.field == "queue") rule.conditions))
                o.queues
        , macros = hidden "macros" words.macro (valuesOf [ "sendReply" ]) o.macros
    }


{-| The words of `withHidden` in a list of choices. A sentence has its own (`inSentence`).
-}
notListed : Locale -> { queue : String, macro : String }
notListed l =
    { queue = Copy.restrictedQueue l, macro = Copy.p l "Makro som ikke er i listen din" "Macro that is not in your list" }


inSentence : Locale -> { queue : String, macro : String }
inSentence l =
    { queue = Copy.aRestrictedQueue l, macro = Copy.p l "en makro som ikke er i listen din" "a macro that is not in your list" }


{-| Every id and name of a list answer.
-}
pairs : Decoder (List ( String, String ))
pairs =
    D.field "items" (D.list (D.map2 Tuple.pair (D.field "id" (D.map String.fromInt D.int)) (D.field "name" D.string)))


{-| The colleagues who can have a ticket: a rule can assign to nobody else.
-}
workers : Decoder (List ( String, String ))
workers =
    D.field "items"
        (D.list
            (D.map3 (\id name queues -> ( List.isEmpty queues, ( String.fromInt id, name ) ))
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "workQueues" (D.list D.int))
            )
        )
        |> D.map (List.filter (not << Tuple.first) >> List.map Tuple.second)


{-| The contact reasons (not the product areas) in the reader's language. An archived one is marked:
a rule made before it was archived still names it.
-}
reasons : Locale -> Decoder (List ( String, String ))
reasons l =
    Tickets.topics
        |> D.map
            (List.filter (\t -> t.parentId /= Nothing)
                >> List.map
                    (\t ->
                        ( String.fromInt t.id
                        , if t.offered then
                            Copy.p l t.nameNb t.name

                          else
                            Copy.p l (t.nameNb ++ " (arkivert)") (t.name ++ " (archived)")
                        )
                    )
            )


optionRequests : Locale -> (String -> Result Remote.Problem (List ( String, String )) -> msg) -> List (Cmd msg)
optionRequests l toMsg =
    List.map
        (\( name, path, decoder ) -> Api.get l path decoder (toMsg name))
        [ ( "queues", "/api/queues", pairs ), ( "tags", "/api/tags", pairs ), ( "topics", "/api/topics", reasons l ), ( "users", "/api/users", pairs ), ( "workers", "/api/users", workers ), ( "macros", "/api/macros", pairs ) ]


{-| Puts one answer of `optionRequests` in the options.
-}
withPair : String -> List ( String, String ) -> Options -> Options
withPair name found options =
    let
        o =
            { options | answered = name :: options.answered }
    in
    case name of
        "queues" ->
            { o | queues = found }

        "tags" ->
            { o | tags = found }

        "topics" ->
            { o | topics = found }

        "users" ->
            { o | users = found }

        "workers" ->
            { o | workers = found }

        _ ->
            { o | macros = found }


automation : Decoder Automation
automation =
    D.map8 Automation
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "description" D.string)
        (D.field "kind" D.string)
        (D.field "event" D.string)
        (D.field "combinator" D.string)
        (D.field "conditions" (D.list condition))
        (D.field "actions" (D.list (D.map2 Action (D.field "kind" D.string) (D.field "value" D.string))))
        |> D.andThen
            (\partial ->
                D.map6 (\json position active runs last version -> partial json position active runs last version)
                    (D.field "ruleJson" D.string)
                    (D.field "position" D.int)
                    (D.field "active" D.bool)
                    (D.field "runCount" D.int)
                    (D.field "lastRunAt" (D.nullable Api.moment))
                    (D.field "version" D.int)
            )


condition : Decoder { field : String, op : String, values : List String }
condition =
    D.map3 (\f o v -> { field = f, op = o, values = v })
        (D.field "field" D.string)
        (D.field "op" D.string)
        (D.field "values" (D.list (D.oneOf [ D.string, D.map String.fromFloat D.float ])))


list : Decoder (List Automation)
list =
    D.field "items" (D.list automation)


decodeCount : Decoder Int
decodeCount =
    D.field "count" D.int


decodeDryRun : Decoder DryRun
decodeDryRun =
    D.map2 DryRun
        (D.field "total" D.int)
        (D.field "items"
            (D.list
                (D.map5 (\t s o d c -> { ticketId = t, subject = s, outcome = o, detail = d, changes = c })
                    (D.field "ticketId" D.int)
                    (D.field "subject" D.string)
                    (D.field "outcome" D.string)
                    (D.field "detail" D.string)
                    (D.field "changes" Changes.list)
                )
            )
        )



-- THE WIRE FORMAT OF A RULE


wireOperator : Operator -> Maybe String
wireOperator op =
    case op of
        Is ->
            Just "is"

        IsNot ->
            Just "isNot"

        IsAnyOf ->
            Just "isAnyOf"

        IsNoneOf ->
            Just "isNoneOf"

        Contains ->
            Just "contains"

        NotContains ->
            Just "notContains"

        LessThan ->
            Just "lessThan"

        GreaterThan ->
            Just "greaterThan"

        IsEmpty ->
            Just "isEmpty"

        IsNotEmpty ->
            Just "isNotEmpty"

        _ ->
            Nothing


operatorOfWire : String -> Maybe Operator
operatorOfWire name =
    List.filter (\op -> wireOperator op == Just name) conditionOperators |> List.head


{-| Every operator the wire format knows.
-}
conditionOperators : List Operator
conditionOperators =
    [ Is, IsNot, IsAnyOf, IsNoneOf, Contains, NotContains, LessThan, GreaterThan, IsEmpty, IsNotEmpty ]


{-| A rule of one group as the wire's combinator and conditions. A condition the wire has no
word for is left out (the builder offers only the operators above).
-}
toWire : Rule.Rule -> { combinator : String, conditions : List { field : String, op : String, values : List String } }
toWire rule =
    case rule of
        Rule.GroupRule group ->
            { combinator =
                case group.combinator of
                    Rule.All ->
                        "all"

                    Rule.Any ->
                        "any"
            , conditions = List.filterMap conditionToWire group.children
            }

        Rule.ConditionRule _ ->
            { combinator = "all", conditions = List.filterMap conditionToWire [ rule ] }


conditionToWire : Rule.Rule -> Maybe { field : String, op : String, values : List String }
conditionToWire rule =
    case rule of
        Rule.ConditionRule c ->
            wireOperator c.operator |> Maybe.map (\op -> { field = c.field, op = op, values = c.values })

        Rule.GroupRule _ ->
            Nothing


fromWire : String -> List { field : String, op : String, values : List String } -> Rule.Rule
fromWire combinator conditions =
    let
        children =
            List.filterMap
                (\c -> operatorOfWire c.op |> Maybe.map (\op -> Rule.when c.field op c.values))
                conditions
    in
    if combinator == "any" then
        Rule.anyOf children

    else
        Rule.allOf children


encode : { a | name : String, description : String, kind : String, event : String, active : Bool, actions : List Action } -> Rule.Rule -> Int -> E.Value
encode a rule version =
    let
        wire =
            toWire rule
    in
    E.object
        [ ( "name", E.string a.name )
        , ( "description", E.string a.description )
        , ( "kind", E.string a.kind )
        , ( "event", E.string a.event )
        , ( "combinator", E.string wire.combinator )
        , ( "conditions"
          , E.list
                (\c -> E.object [ ( "field", E.string c.field ), ( "op", E.string c.op ), ( "values", E.list E.string c.values ) ])
                wire.conditions
          )
        , ( "actions", E.list (\x -> E.object [ ( "kind", E.string x.kind ), ( "value", E.string x.value ) ]) a.actions )
        , ( "ruleJson", E.string (E.encode 0 (Rule.encode rule)) )
        , ( "active", E.bool a.active )
        , ( "version", E.int version )
        ]



-- FIELDS


events : List String
events =
    Names.events


kindName : Locale -> String -> String
kindName l kind =
    if kind == "time" then
        Copy.p l "Tidsbasert (hver time)" "Time-based (hourly)"

    else
        Copy.p l "Utløser (ved hendelse)" "Trigger (on an event)"


{-| What a rule can talk about. Choice fields carry the names the options hold; time fields
say "hours, calendar time".
-}
fields : Locale -> Options -> List (Rule.Field ())
fields l o =
    let
        choice id label choices ops =
            Rule.bareField id label (Rule.choiceKind (List.map (\( v, t ) -> { value = v, label = t }) choices))
                |> Rule.withOperators ops

        number id label =
            Rule.bareField id label Rule.numberKind |> Rule.withOperators [ Is, LessThan, GreaterThan ]

        text id label =
            Rule.bareField id label Rule.textKind |> Rule.withOperators [ Contains, NotContains, Is, IsNot, IsEmpty, IsNotEmpty ]

        one =
            [ Is, IsNot, IsAnyOf, IsNoneOf ]

        names values =
            List.map (\v -> ( v, Copy.statusName l v )) values

        priorities =
            List.map (\v -> ( v, Copy.priorityName l v )) [ "low", "normal", "high", "urgent" ]

        hours =
            Copy.p l "timer, kalendertid" "hours, calendar time"
    in
    [ choice "status" (Copy.p l "Status" "Status") (names [ "new", "open", "pending", "solved", "closed" ]) one
    , choice "priority" (Copy.p l "Prioritet" "Priority") priorities one
    , choice "type" (Copy.p l "Type" "Type") (List.map (\v -> ( v, Names.ticketType l v )) Names.types) one
    , choice "queue" (Copy.p l "Kø" "Queue") o.queues one
    , choice "topic" (Copy.p l "Kontaktårsak" "Contact reason") o.topics (one ++ [ IsEmpty, IsNotEmpty ])
    , choice "channel" (Copy.p l "Kanal" "Channel") (List.map (\v -> ( v, Copy.NewTicket.channelName l v )) [ "email", "web", "chat", "phone" ]) one
    , choice "assignee" (Copy.p l "Ansvarlig" "Assignee") (( "none", Copy.p l "Ingen" "Nobody" ) :: o.users) one
    , choice "tag" (Copy.p l "Merke" "Tag") o.tags [ Is, IsNot, IsAnyOf, IsNoneOf, IsEmpty, IsNotEmpty ]
    , choice "orgPlan" (Copy.p l "Organisasjonens plan" "Organisation plan") (List.map (\v -> ( v, Copy.Customers.planName l v )) [ "standard", "business", "enterprise" ]) one
    , choice "customerLanguage" (Copy.p l "Kundens språk" "Customer language") [ ( "en", "English" ), ( "nb", "Norsk" ) ] one
    , choice "slaState" (Copy.p l "SLA-tilstand" "SLA state") (List.map (\v -> ( v, Copy.slaName l v )) [ "ok", "atRisk", "breached", "paused" ]) one
    , text "subject" (Copy.p l "Emne" "Subject")
    , text "lastCustomerMessage" (Copy.p l "Kundens siste melding" "Last customer message")
    , number "csatScore" (Copy.p l "Vurdering (1-5)" "Rating (1-5)")
    , number "hoursInStatus" (Copy.p l "Timer i status" "Hours in status" ++ " (" ++ hours ++ ")")
    , number "hoursSinceCustomerReply" (Copy.p l "Timer siden kunden skrev" "Hours since the customer wrote" ++ " (" ++ hours ++ ")")
    , choice "businessHours" (Copy.p l "Åpningstid" "Business hours") [ ( "inside", Copy.p l "Innenfor" "Inside" ), ( "outside", Copy.p l "Utenfor" "Outside" ) ] [ Is ]
    ]


{-| What a rule applies to, in words. A rule without conditions has no filter at all: an event
on a solved or a closed ticket (a rating) starts it too.
-}
sentence : Locale -> Options -> Rule.Rule -> String
sentence l options rule =
    let
        words =
            Rule.describe l (fields l (withHidden (inSentence l) { conditions = (toWire rule).conditions, actions = [] } options))
    in
    -- the library says "All rows" when nothing is left to say
    if words rule == words Rule.emptyGroup then
        everyTicket l

    else
        words rule


everyTicket : Locale -> String
everyTicket l =
    Copy.p l "Alle saker" "Every ticket"


{-| What the count and the dry run leave out (`candidateWhere` on the server). Tickets in a queue the
person may not see are left out too; saying so here would tell them that there is one.
-}
closedNote : Locale -> String
closedNote l =
    Copy.p l "Tallet tar ikke med lukkede saker, med mindre en betingelse ber om statusen Lukket." "The count leaves out closed tickets, unless a condition asks for the status Closed."



-- ACTIONS


actionKinds : List String
actionKinds =
    [ "setStatus", "setPriority", "setQueue", "setType", "setTopic", "setWaitingOn", "assignTo", "assignRoundRobin", "unassign", "addTag", "removeTag", "addFollower", "addNote", "sendReply", "notify" ]


{-| The values an action kind takes, as (value, label); `[]` means free text or none.
-}
actionValueChoices : Locale -> Options -> String -> List ( String, String )
actionValueChoices l o kind =
    case kind of
        "setStatus" ->
            List.map (\v -> ( v, Copy.statusName l v )) [ "open", "pending", "solved", "closed" ]

        "setPriority" ->
            List.map (\v -> ( v, Copy.priorityName l v )) [ "low", "normal", "high", "urgent" ]

        "setType" ->
            List.map (\v -> ( v, Names.ticketType l v )) Names.types

        "setWaitingOn" ->
            [ ( "customer", Copy.p l "Kunden" "Customer" ), ( "vendor", Copy.p l "Leverandør" "Vendor" ) ]

        "setQueue" ->
            o.queues

        "assignRoundRobin" ->
            ( "", Copy.p l "Sakens egen kø" "The ticket's own queue" ) :: o.queues

        "setTopic" ->
            o.topics

        "addTag" ->
            o.tags

        "removeTag" ->
            o.tags

        "assignTo" ->
            o.workers

        "addFollower" ->
            o.users

        "sendReply" ->
            o.macros

        "notify" ->
            [ ( "assignee", Copy.p l "Saksbehandleren" "The assignee" ), ( "leads", Copy.p l "Køens ledere" "The leads of the queue" ) ]
                ++ List.map (\( v, t ) -> ( "user:" ++ v, t )) o.users

        _ ->
            []


actionName : Locale -> String -> String
actionName l kind =
    case kind of
        "setStatus" ->
            Copy.p l "Sett status" "Set status"

        "setPriority" ->
            Copy.p l "Sett prioritet" "Set priority"

        "setQueue" ->
            Copy.p l "Flytt til kø" "Move to queue"

        "setType" ->
            Copy.p l "Sett type" "Set type"

        "setTopic" ->
            Copy.p l "Sett henvendelsesgrunn" "Set contact reason"

        "setWaitingOn" ->
            Copy.p l "Vent på" "Wait for"

        "assignTo" ->
            Copy.p l "Tildel til" "Assign to"

        "assignRoundRobin" ->
            Copy.p l "Tildel etter tur" "Assign round robin"

        "unassign" ->
            Copy.p l "Fjern tildeling" "Unassign"

        "addTag" ->
            Copy.p l "Legg til merke" "Add tag"

        "removeTag" ->
            Copy.p l "Fjern merke" "Remove tag"

        "addFollower" ->
            Copy.p l "Legg til følger" "Add follower"

        "addNote" ->
            Copy.p l "Legg til internt notat" "Add internal note"

        "sendReply" ->
            Copy.p l "Send svar (makro)" "Send reply (macro)"

        _ ->
            Copy.p l "Varsle" "Notify"


{-| A reply that the rule holds itself, "English text||Norsk tekst" for the two languages the
customer can have: each language by its name, and the places it fills in words.
-}
replyText : Locale -> String -> String
replyText l stored =
    let
        quoted text =
            "«" ++ List.foldl (\( code, words ) -> String.replace code ("[" ++ words ++ "]")) (String.trim text) places ++ "»"

        places =
            [ ( "{{customer.firstName}}", Copy.p l "fornavn" "first name" )
            , ( "{{customer.name}}", Copy.p l "kundens navn" "customer's name" )
            , ( "{{ticket.id}}", Copy.p l "saksnummer" "ticket number" )
            , ( "{{ticket.subject}}", Copy.p l "emne" "subject" )
            , ( "{{agent.name}}", Copy.p l "agentens navn" "agent's name" )
            ]
    in
    case String.split "||" stored of
        [ en, nb ] ->
            Copy.p l "på engelsk: " "in English: " ++ quoted en ++ Copy.p l ", på norsk: " ", in Norwegian: " ++ quoted nb

        _ ->
            quoted stored


{-| One line for the list and the review: "Set priority Urgent, Notify the leads".
-}
summary : Locale -> Options -> List Action -> String
summary l o actions =
    actions
        |> List.map
            (\a ->
                let
                    written =
                        if a.kind == "sendReply" && String.toInt a.value == Nothing then
                            replyText l a.value

                        else
                            a.value

                    label =
                        actionValueChoices l (withHidden (inSentence l) { conditions = [], actions = actions } o) a.kind
                            |> List.filter (\( v, _ ) -> v == a.value)
                            |> List.head
                            |> Maybe.map Tuple.second
                            |> Maybe.withDefault written
                in
                if String.isEmpty label || a.kind == "unassign" then
                    actionName l a.kind

                else if label == (inSentence l).queue then
                    -- "Move to a restricted queue", not "to queue a restricted queue"
                    if a.kind == "setQueue" then
                        Copy.p l "Flytt til " "Move to " ++ label

                    else
                        actionName l a.kind ++ Copy.p l " i " " in " ++ label

                else if label == (inSentence l).macro then
                    Copy.p l "Send " "Send " ++ label

                else
                    actionName l a.kind ++ " " ++ label
            )
        |> String.join ", "
