module Page.Tickets.Fields exposing (Options, columns, createdParams, fields, fieldsOf, filterIds, filterOf, paramsOf, ruleOfParams)

{-| What the ticket list filters and shows: the filter fields (their choices come from
what the server lists), the columns, and the translation between a rule and the list
parameters the server reads.
-}

import Api.Session as Session
import Api.Tickets as Tickets exposing (QueueInfo, Ticket)
import Copy
import Copy.Customers
import Copy.Names as Names
import Copy.NewTicket
import Copy.Topic
import Fmt
import Html
import Html.Attributes as Attr
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Route
import Ui
import Url.Builder as Builder


filterIds : List String
filterIds =
    [ "status", "priority", "sla", "queue", "assignee", "topic", "type", "problem", "channel", "plan", "awaiting", "rating", "when", "tag" ]


{-| The filters of a list address (what follows the `?`), without paging.
-}
filterOf : String -> String
filterOf url =
    case String.split "?" url of
        _ :: rest :: _ ->
            rest

        _ ->
            ""


{-| The filter parameters of a rule, as a query string without the `?`.
-}
paramsOf : List (Rule.Field Ticket) -> Rule.Rule -> String
paramsOf fs rule =
    filterIds
        |> List.filterMap
            (\name ->
                case Rule.valuesOf fs name rule of
                    Just ((_ :: _) as values) ->
                        Just (Builder.string name (String.join "," values))

                    _ ->
                        Nothing
            )
        |> Builder.toQuery
        |> String.dropLeft 1


{-| A rule from a list of parameters (`status=open&assignee=none`): the system views
and the ones the older Views screen made keep their filters this way.
-}
ruleOfParams : List (Rule.Field Ticket) -> String -> Rule.Rule
ruleOfParams fs params =
    let
        known =
            List.filter (\name -> List.any (\f -> Rule.fieldId f == name) fs) filterIds

        pairs =
            String.split "&" params
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                if List.member name known && value /= "" then
                                    Just (condition name (String.split "," value))

                                else
                                    Nothing

                            _ ->
                                Nothing
                    )

        condition name values =
            case values of
                [ one ] ->
                    Rule.is name one

                many ->
                    Rule.isAnyOf name many
    in
    Rule.allOf pairs


{-| The period of the "created" condition as the server reads it: `from` and `to`, both days included.
-}
createdParams : List (Rule.Field Ticket) -> Rule.Rule -> List Builder.QueryParameter
createdParams fs rule =
    case List.map .values (Rule.conditionsOn fs "created" rule) of
        [ from, to ] :: _ ->
            [ Builder.string "from" from, Builder.string "to" to ]

        _ ->
            []


type alias Options =
    { queues : List QueueInfo
    , topics : List Tickets.Topic
    , users : List Session.User
    , tags : List Tickets.Tag
    }


choices : List ( String, String ) -> List Rule.Choice
choices =
    List.map (\( value, label ) -> { value = value, label = label })


fields : Locale -> Options -> List (Rule.Field Ticket)
fields l o =
    let
        pick label opts accessor id =
            Rule.choiceField id label (choices opts) accessor
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        named values =
            List.map (\v -> ( v, Copy.statusName l v )) values
    in
    [ pick (Copy.filterStatus l) (named [ "new", "open", "pending", "solved", "closed" ]) .status "status"
    , pick (Copy.filterPriority l) (List.map (\s -> ( s, Copy.priorityName l s )) [ "urgent", "high", "normal", "low" ]) .priority "priority"
    , pick (Copy.filterSla l) (List.map (\s -> ( s, Copy.slaName l s )) [ "breached", "atRisk", "paused", "ok", "met", "missed" ]) .sla "sla"
    , pick (Copy.filterQueue l) (List.map (\q -> ( String.fromInt q.id, q.name )) o.queues) (.queueId >> String.fromInt) "queue"
    , pick (Copy.filterAssignee l)
        (( "me", Copy.mine l ) :: ( "none", Copy.unassigned l ) :: List.map (\u -> ( String.fromInt u.id, u.name )) o.users)
        (\t -> Maybe.withDefault "" (Maybe.map String.fromInt t.assigneeId))
        "assignee"
    , pick (Copy.Topic.reason l)
        (o.topics |> List.filter (\t -> t.parentId /= Nothing) |> List.map (\t -> ( String.fromInt t.id, Copy.Topic.name l t )))
        (.topicId >> Maybe.map String.fromInt >> Maybe.withDefault "")
        "topic"
    , pick (Copy.p l "Type" "Type")
        (List.map (\v -> ( v, Names.ticketType l v )) Names.types)
        (\_ -> "")
        "type"
    , pick (Copy.p l "Problem" "Problem") [ ( "linked", Copy.p l "Knyttet til et problem" "Linked to a problem" ), ( "none", Copy.p l "Ikke knyttet" "Not linked" ) ] (\_ -> "") "problem"
    , pick (Copy.p l "Kanal" "Channel") (List.map (\v -> ( v, Copy.NewTicket.channelName l v )) [ "email", "web", "chat", "phone" ]) .channel "channel"
    , pick (Copy.p l "Kundeplan" "Customer plan") (List.map (\v -> ( v, Copy.Customers.planName l v )) [ "standard", "business", "enterprise" ]) (\_ -> "") "plan"
    , pick (Copy.p l "Venter på" "Awaiting") [ ( "agent", Copy.p l "Oss" "Us" ), ( "customer", Copy.p l "Kunden" "The customer" ) ] .waitingOn "awaiting"
    , pick (Copy.p l "Vurdering" "Rating") [ ( "bad", Copy.p l "Dårlig vurdering" "Bad rating" ) ] (\_ -> "") "rating"
    , pick (Copy.p l "Tidsrom" "Period")
        [ ( "pending3", Copy.p l "Venter over 3 dager" "Pending over 3 days" ), ( "solvedToday", Copy.p l "Løst i dag" "Solved today" ), ( "solvedWeek", Copy.p l "Løst denne uken" "Solved this week" ) ]
        (\_ -> "")
        "when"
    , Rule.dateField "created" (Copy.created l) (\_ -> Nothing) |> Rule.withOperators [ Rule.Between ]
    , pick (Copy.p l "Merke" "Tag") (List.map (\g -> ( String.fromInt g.id, g.name )) o.tags) (\_ -> "") "tag"
    ]


{-| The fields for showing a rule somebody else may have made: a queue in it that the server does not
list for this person is a restricted one.
-}
fieldsOf : Locale -> Options -> Rule.Rule -> List (Rule.Field Ticket)
fieldsOf l o rule =
    let
        named =
            Rule.conditionsOn (fields l o) "queue" rule |> List.concatMap .values |> List.filterMap String.toInt

        hidden =
            List.filter (\id -> not (List.any (\q -> q.id == id) o.queues)) named
    in
    if List.isEmpty o.queues then
        -- not answered yet
        fields l o

    else
        fields l { o | queues = o.queues ++ List.map (\id -> { id = id, name = Copy.restrictedQueue l, open = 0 }) hidden }


columns : Settings -> List (Table.Column Ticket msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "id")
        "#"
        (\t -> Html.a [ Attr.href (Route.href (Route.Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id) ])
        [ Table.width 90, Table.sortNumber (.id >> toFloat) ]
    , Table.text (id "subject") (Locale.pick l { nb = "Emne", en = "Subject" }) .subject [ Table.minWidth 260 ]
    , Table.status (id "status") (Copy.filterStatus l) (\t -> ( Fmt.statusTone t.status, Copy.statusName l t.status )) [ Table.width 140 ]
    , Table.badge (id "priority") (Copy.priority l) (\t -> ( Fmt.priorityTone t.priority, Copy.priorityName l t.priority )) [ Table.width 110 ]
    , Table.badge (id "sla") (Locale.pick l { nb = "SLA (arbeidstid)", en = "SLA (working time)" }) (Ui.slaColumn settings) [ Table.width 200, Table.unsortable ]
    , Table.text (id "due") (Locale.pick l { nb = "Frist", en = "Due" }) (Fmt.due settings) [ Table.width 160 ]
    , Table.text (id "queue") (Copy.queue l) .queue [ Table.width 120 ]
    , Table.text (id "assignee") (Copy.filterAssignee l) (\t -> Maybe.withDefault "–" t.assignee) [ Table.width 150 ]
    , Table.text (id "customer") (Copy.customer l) .customer [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 160 ]
    , Table.text (id "org") (Locale.pick l { nb = "Organisasjon", en = "Organisation" }) .org [ Table.width 170, Table.hiddenByDefault ]
    , Table.text (id "channel") (Locale.pick l { nb = "Kanal", en = "Channel" }) (.channel >> Copy.NewTicket.channelName l) [ Table.width 100, Table.hiddenByDefault, Table.unsortable ]
    , Table.text (id "topic") (Copy.Topic.reason l) (\t -> Maybe.withDefault "–" (Copy.Topic.ofTicket l t)) [ Table.width 190, Table.hiddenByDefault ]
    ]
