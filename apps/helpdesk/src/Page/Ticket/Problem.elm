module Page.Ticket.Problem exposing (Msg, Out(..), State, init, overlays, update, view)

{-| Problems, incidents and follow-ups on the Related tab (S32). An incident is linked to a
problem with a server search; a problem lists its active incidents and offers "Solve linked
incidents": one public reply, written once with the placeholders, goes to every incident
with its own customer's name, after a dialog that says how many.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context)
import Copy
import Copy.Session as Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.Ticket.Header as Header
import Route exposing (Route(..))
import Url.Builder as Builder


type alias State =
    { select : Select.State Int
    , options : Remote (List (Select.Option Int))
    , search : String
    , reply : Maybe String
    , confirm : ConfirmDialog.State
    , count : Int
    , keys : KlarApi.Keys
    , notice : Maybe ( Theme.Tone, String )
    }


type Msg
    = Focused
    | SelectMsg (Select.Msg Int)
    | GotOptions String (Result Remote.Problem (Api.Page Api.Ticket))
    | Unlink
    | Linked (KlarApi.Reply Api.Detail)
    | Reply String
    | Ask Int
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | Cancelled
    | Solved (KlarApi.Reply Solve)


type alias Solve =
    { count : Int, detail : Api.Detail }


{-| What the ticket page does after an update: nothing, end the session, or take the
new answer.
-}
type Out
    = Stay
    | Expired
    | Updated Api.Detail


init : KlarApi.Keys -> State
init keys =
    { select = Select.init "link-problem"
    , options = Remote.NotAsked
    , search = ""
    , reply = Nothing
    , confirm = ConfirmDialog.init "solve-incidents-confirm"
    , count = 0
    , keys = keys
    , notice = Nothing
    }


searchFor : Locale -> String -> Cmd Msg
searchFor l query =
    Api.get l
        (Builder.absolute [ "api", "tickets" ]
            [ Builder.string "q" query, Builder.string "type" "problem", Builder.string "status" "new,open,pending", Builder.int "pageSize" 20, Builder.string "sort" "created" ]
        )
        (Api.page Api.ticket)
        (GotOptions query)


option : Api.Ticket -> Select.Option Int
option t =
    Select.option t.id ("#" ++ String.fromInt t.id ++ " " ++ t.subject)
        |> Select.withDescription t.customer


solveDecoder : D.Decoder Solve
solveDecoder =
    D.map2 Solve (D.field "solved" D.int) (D.field "detail" Api.detail)


defaultReply : Locale -> String
defaultReply l =
    Copy.p l
        "Hei {{customer.firstName}},\n\nProblemet bak saken din er løst. Gi oss beskjed hvis du fortsatt ser feilen.\n\n{{agent.name}}"
        "Hi {{customer.firstName}},\n\nThe problem behind your ticket is fixed. Let us know if you still see the error.\n\n{{agent.name}}"


update : Context -> Api.Detail -> Msg -> State -> ( State, Cmd Msg, Out )
update context detail msg state =
    let
        l =
            Context.locale context

        link problemId =
            Api.write l
                { method = "POST"
                , url = "/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/link"
                , body = Just (E.object [ ( "problemId", problemId ), ( "version", E.int detail.ticket.version ) ])
                }
                Api.detail
                Linked

        failed error s =
            ( s, Cmd.none, ifExpired error )
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Stay )

        SelectMsg inner ->
            let
                ( next, cmd ) =
                    Select.update inner state.select

                typed =
                    Select.query next

                searches =
                    state.options == Remote.NotAsked || (typed /= state.search && typed /= "")

                chosen =
                    if Select.value next /= Select.value state.select then
                        Select.value next

                    else
                        Nothing

                ( linking, linkCmd ) =
                    case chosen of
                        Just id ->
                            link (E.int id) state

                        Nothing ->
                            ( state, Cmd.none )
            in
            ( { linking
                | select = next
                , search =
                    if typed /= "" then
                        typed

                    else
                        state.search
                , options =
                    if searches then
                        Remote.refresh state.options

                    else
                        state.options
              }
            , Cmd.batch
                [ Cmd.map SelectMsg cmd
                , if searches then
                    searchFor l typed

                  else
                    Cmd.none
                , linkCmd
                ]
            , Stay
            )

        GotOptions query result ->
            if query /= state.search && state.search /= "" then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok page ->
                        ( { state | options = Remote.settle state.options (Ok (List.map option page.items)) }, Cmd.none, Stay )

                    Err error ->
                        failed error { state | options = Remote.settle state.options (Err error) }

        Unlink ->
            let
                ( next, cmd ) =
                    link E.null state
            in
            ( { next | notice = Nothing }, cmd, Stay )

        Linked reply ->
            case Api.settle reply state of
                ( settled, Ok next ) ->
                    ( { settled | select = Select.init "link-problem", options = Remote.NotAsked, search = "", notice = Nothing }
                    , Klar.focus
                        (if next.problem == Nothing then
                            "link-problem"

                         else
                            "unlink-problem"
                        )
                        Focused
                    , Updated next
                    )

                ( settled, Err error ) ->
                    failed error { settled | select = Select.init "link-problem", notice = Just ( Theme.Danger, Api.message l error ) }

        Reply text ->
            ( { state | reply = Just text }, Cmd.none, Stay )

        Ask count ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.open "solve-incidents-button" state.confirm
            in
            ( { state | confirm = confirm, count = count }, Cmd.map ConfirmMsg cmd, Stay )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Stay )

        Cancelled ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.close state.confirm
            in
            ( { state | confirm = confirm }, Cmd.map ConfirmMsg cmd, Stay )

        Confirmed ->
            let
                -- An incident is answered and solved once: a second press takes those that came since.
                ( next, cmd ) =
                    Api.writeAnew l
                        { method = "POST"
                        , url = "/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/solve-incidents"
                        , body = Just (E.object [ ( "body", E.string (Maybe.withDefault (defaultReply l) state.reply) ) ])
                        }
                        solveDecoder
                        Solved
                        state
            in
            ( { next | confirm = ConfirmDialog.setBusy state.confirm }, cmd, Stay )

        Solved reply ->
            case Api.settle reply state of
                ( settled, Ok done ) ->
                    let
                        ( confirm, cmd ) =
                            ConfirmDialog.close settled.confirm
                    in
                    ( { settled
                        | confirm = confirm
                        , notice =
                            if done.count == 0 then
                                -- pressed again after the answer was lost, or a colleague was first
                                Just ( Theme.Info, Copy.p l "Ingen åpne hendelser var igjen." "No open incidents were left." )

                            else
                                Just ( Theme.Success, Copy.counted l done.count { nb = ( "hendelse er løst.", "hendelser er løst." ), en = ( "incident solved.", "incidents solved." ) } )
                      }
                    , Cmd.map ConfirmMsg cmd
                    , Updated done.detail
                    )

                ( settled, Err error ) ->
                    ( { settled | confirm = ConfirmDialog.setFailed error settled.confirm }, Cmd.none, ifExpired error )


ifExpired : Remote.Problem -> Out
ifExpired error =
    if KlarApi.sessionEnded error then
        Expired

    else
        Stay


overlays : Settings.Settings -> State -> List (Overlay Msg)
overlays settings state =
    let
        l =
            Settings.locale settings

        incidents =
            Copy.counted l state.count { nb = ( "hendelse", "hendelser" ), en = ( "incident", "incidents" ) }
    in
    [ ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Copy.p l "Hver hendelse får svaret med kundens eget navn og settes til løst." "Each incident gets the reply with its own customer's name and is set to solved.")
        , ConfirmDialog.consequences
            [ Copy.counted l state.count { nb = ( "kunde får et offentlig svar.", "kunder får et offentlig svar." ), en = ( "customer receives a public reply.", "customers receive a public reply." ) }
            , Copy.p l "Dette kan ikke angres samlet." "This cannot be undone as a group."
            ]
        , ConfirmDialog.confirmLabel (Copy.p l "Løs " "Solve " ++ incidents)
        , ConfirmDialog.cancelLabel (Copy.p l "Avbryt" "Cancel")
        , ConfirmDialog.onConfirm Confirmed
        , ConfirmDialog.onCancel Cancelled
        , ConfirmDialog.settings settings
        ]
        state.confirm
        (if state.count == 1 then
            Copy.p l "Løs den knyttede hendelsen?" "Solve the linked incident?"

         else
            Copy.p l ("Løs " ++ String.fromInt state.count ++ " knyttede hendelser?") ("Solve the " ++ String.fromInt state.count ++ " linked incidents?")
        )
    ]


ticketLink : Locale -> Api.Brief -> Html msg
ticketLink l b =
    Layout.row [ Layout.gap 2, Layout.alignBaseline ]
        [ Html.a [ Attr.href (Route.href (Ticket b.id)) ] [ Html.text ("#" ++ String.fromInt b.id ++ " " ++ b.subject) ]
        , Badge.status (Fmt.statusTone b.status) (Copy.statusName l b.status)
        ]


{-| The cards above the other tickets of the Related tab: the problem of an incident, the
linked incidents of a problem, and the follow-up links.
-}
view : Context -> Api.Detail -> State -> Html Msg
view context detail state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        ticket =
            detail.ticket

        notice =
            case state.notice of
                Just ( tone, text ) ->
                    Text.muted text |> (\t -> Layout.row [ Layout.id "problem-notice", Layout.gap 2 ] [ Badge.status tone text, t ])

                Nothing ->
                    Html.text ""

        problemCard =
            if ticket.kind /= "incident" then
                []

            else
                [ Card.view [ Card.title (Copy.p l "Problem" "Problem"), Card.headingLevel 2, Card.id "problem-card" ]
                    (case detail.problem of
                        Just problem ->
                            [ Layout.row [ Layout.gap 3, Layout.alignBaseline, Layout.wrap ]
                                ([ ticketLink l problem ]
                                    ++ (if Header.blockedReason detail == Nothing then
                                            [ Button.view [ Button.id "unlink-problem", Button.ghost, Button.onClick Unlink, Button.settings settings ] (Copy.p l "Fjern kobling" "Unlink") ]

                                        else
                                            []
                                       )
                                )
                            ]

                        Nothing ->
                            [ if Header.blockedReason detail == Nothing then
                                Select.view SelectMsg
                                    [ Select.label (Copy.p l "Knytt til problem" "Link to problem")
                                    , Select.serverSearch
                                    , Select.remote state.options
                                    , Select.searchPlaceholder (Copy.p l "Søk etter problem" "Search for a problem")
                                    , Select.placeholder (Copy.p l "Velg et problem" "Choose a problem")
                                    , Select.settings settings
                                    ]
                                    state.select

                              else
                                Text.muted (Copy.p l "Ikke knyttet til et problem." "Not linked to a problem.")
                            ]
                    )
                ]

        incidentsCard =
            if ticket.kind /= "problem" then
                []

            else
                [ Card.view [ Card.title (Copy.p l "Knyttede hendelser" "Linked incidents"), Card.headingLevel 2, Card.id "incidents-card", Card.subtitle (Copy.p l (String.fromInt detail.incidentCount ++ " aktive") (String.fromInt detail.incidentCount ++ " active")) ]
                    [ Layout.stack [ Layout.gap 3 ]
                        ((if List.isEmpty detail.incidents then
                            [ Text.muted (Copy.p l "Ingen aktive hendelser er knyttet til dette problemet." "No active incidents are linked to this problem.") ]

                          else
                            List.map (ticketLink l) detail.incidents
                         )
                            ++ (if context.can "ticket.bulk" && detail.incidentCount > 0 && ticket.status /= "closed" then
                                    [ TextArea.view
                                        [ TextArea.id "incidents-reply"
                                        , TextArea.label (Copy.p l "Svar til alle hendelsene" "Reply to all incidents")
                                        , TextArea.hint (Copy.p l "Plassholdere som {{customer.name}} byttes ut for hver kunde." "Placeholders such as {{customer.name}} are filled in for each customer.")
                                        , TextArea.value (Maybe.withDefault (defaultReply l) state.reply)
                                        , TextArea.onInput Reply
                                        , TextArea.minRows 5
                                        , TextArea.settings settings
                                        ]
                                    , Layout.row [ Layout.gap 2 ]
                                        [ Button.view [ Button.id "solve-incidents-button", Button.primary, Button.onClick (Ask detail.incidentCount), Button.settings settings ]
                                            (if detail.incidentCount == 1 then
                                                Copy.p l "Løs den knyttede hendelsen ..." "Solve the linked incident ..."

                                             else
                                                Copy.p l ("Løs de " ++ String.fromInt detail.incidentCount ++ " knyttede hendelsene ...") ("Solve the " ++ String.fromInt detail.incidentCount ++ " linked incidents ...")
                                            )
                                        ]
                                    ]

                                else
                                    []
                               )
                        )
                    ]
                ]

        followUpCard =
            if detail.followUpOf == Nothing && List.isEmpty detail.followUps then
                []

            else
                [ Card.view [ Card.title (Copy.p l "Oppfølging" "Follow-ups"), Card.headingLevel 2, Card.id "follow-up-card" ]
                    [ Layout.stack [ Layout.gap 2 ]
                        (List.map
                            (\b -> Layout.stack [ Layout.gap 1 ] [ Text.caption (Copy.p l "Oppfølging av" "Follow-up to"), ticketLink l b ])
                            (Maybe.map List.singleton detail.followUpOf |> Maybe.withDefault [])
                            ++ List.map
                                (\b -> Layout.stack [ Layout.gap 1 ] [ Text.caption (Copy.p l "Oppfølgingssak" "Follow-up ticket"), ticketLink l b ])
                                detail.followUps
                        )
                    ]
                ]
    in
    Layout.stack [ Layout.gap 4, Layout.id "ticket-problem" ] (notice :: problemCard ++ incidentsCard ++ followUpCard)
