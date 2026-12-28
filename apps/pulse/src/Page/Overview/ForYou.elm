module Page.Overview.ForYou exposing (Model, Msg, init, refresh, update, view)

{-| The overview's incident parts (S19): the "For you" row from `/overview/me` (on-call status, pages that
wait, incidents this person commands), the open incidents and who is on call now. Viewer and comms get the row
without its on-call line (plan, screen 2).
-}

import Api
import Api.Incidents as Incidents exposing (Row)
import Api.Postmortems as Postmortems
import Context exposing (Context, Out(..))
import Copy.Incidents exposing (label, severityName)
import Html exposing (Html)
import Json.Decode as D
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Incident.Cards as Cards
import Page.PostmortemParts as Parts
import Route
import Time
import Ui


type alias Paged =
    { number : Int, title : String, severity : String }


type alias Span =
    { scheduleName : String, endsAt : Time.Posix }


{-| A schedule and who has it now; `Nothing` when nobody has.
-}
type alias Now =
    { scheduleId : Int, scheduleName : String, current : Maybe { person : String, endsAt : Time.Posix } }


type alias Shift =
    { scheduleName : String, startsAt : Time.Posix, endsAt : Time.Posix }


type alias Me =
    { pages : List Paged, incidents : List Row, onCall : List Span, next : Maybe Shift, reviews : List Postmortems.Row, items : List Postmortems.ActionItem }


type alias Model =
    { me : Remote Me, open : Remote (List Row), onCall : Remote (List Now) }


type Msg
    = GotMe (Result Remote.Problem Me)
    | GotOpen (Result Remote.Problem (List Row))
    | GotOnCall (Result Remote.Problem (List Now))
    | Retry


nowDecoder : D.Decoder Now
nowDecoder =
    D.map3 Now
        (D.field "scheduleId" D.int)
        (D.field "scheduleName" D.string)
        (D.field "current"
            (D.nullable (D.map2 (\person endsAt -> { person = person, endsAt = endsAt }) (D.at [ "user", "name" ] D.string) (D.field "endsAt" Api.moment)))
        )


meDecoder : D.Decoder Me
meDecoder =
    D.map6 Me
        (D.field "pages" (D.list (D.map3 Paged (D.field "number" D.int) (D.field "title" D.string) (D.field "severity" D.string))))
        (D.field "incidents" (D.list Incidents.rowDecoder))
        (D.field "onCallNow" (D.list (D.map2 Span (D.field "scheduleName" D.string) (D.field "endsAt" Api.moment))))
        (D.field "nextShift" (D.nullable (D.map3 Shift (D.field "scheduleName" D.string) (D.field "startsAt" Api.moment) (D.field "endsAt" Api.moment))))
        (D.field "reviews" (D.list Postmortems.decoder))
        (D.field "actionItems" (D.list Postmortems.itemDecoder))


fetch : Context -> Cmd Msg
fetch ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Cmd.batch
        [ Api.get l "/overview/me" meDecoder GotMe
        , if ctx.can "incident.read" then
            Api.get l "/overview/incidents" (D.list Incidents.rowDecoder) GotOpen

          else
            Cmd.none
        , if ctx.can "oncall.read" then
            Api.get l "/overview/oncall" (D.field "items" (D.list nowDecoder)) GotOnCall

          else
            Cmd.none
        ]


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { me = Remote.Loading, open = Remote.Loading, onCall = Remote.Loading }, fetch ctx )


settle : Remote a -> Result Remote.Problem a -> ( Remote a, List Out )
settle remote result =
    case Api.settle remote result of
        ( next, True ) ->
            ( next, [ SessionEnded ] )

        ( next, False ) ->
            ( next, [] )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotMe result ->
            settle model.me result |> (\( r, outs ) -> ( { model | me = r }, Cmd.none, outs ))

        GotOpen result ->
            settle model.open result |> (\( r, outs ) -> ( { model | open = r }, Cmd.none, outs ))

        GotOnCall result ->
            settle model.onCall result |> (\( r, outs ) -> ( { model | onCall = r }, Cmd.none, outs ))

        Retry ->
            refresh ctx model |> (\( m, c ) -> ( m, c, [] ))


{-| Ask again with the old rows still drawn: the page's refresh setting covers this part too.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    ( { model | me = Remote.refresh model.me, open = Remote.refresh model.open, onCall = Remote.refresh model.onCall }, fetch ctx )


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


incidentItem : Context -> String -> { number : Int, title : String, severity : String } -> List (ListItem.Attribute Msg) -> ( String, Html Msg )
incidentItem ctx prefix i more =
    ( prefix ++ String.fromInt i.number
    , ListItem.view
        ([ ListItem.href (Route.href (Route.Incident i.number))
         , ListItem.secondary (label i.number)
         , ListItem.trailing [ Badge.view [ Badge.tone (Cards.tone i.severity), Badge.settings ctx.settings ] (severityName (Settings.locale ctx.settings) i.severity) ]
         ]
            ++ more
        )
        i.title
    )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        rolesOnCall =
            not (List.member ctx.user.role [ "viewer", "comms" ])

        forYou me =
            List.concat
                [ if rolesOnCall then
                    [ ( "oncall"
                      , case me.onCall of
                            s :: _ ->
                                -- times stand on the second line, so that a phone shows them whole
                                ListItem.view [ ListItem.id "for-you-oncall", ListItem.secondary (pick l "Until " "Til " ++ Ui.timeText ctx.settings s.endsAt) ]
                                    (pick l "On call for " "Vakt for " ++ s.scheduleName)

                            [] ->
                                ListItem.view [ ListItem.id "for-you-oncall" ] (pick l "Not on call now." "Ikke på vakt nå.")
                      )
                    ]
                        ++ (case me.next of
                                Just n ->
                                    [ ( "next-shift"
                                      , ListItem.view [ ListItem.id "for-you-next-shift", ListItem.secondary (Ui.timeText ctx.settings n.startsAt ++ " – " ++ Ui.timeText ctx.settings n.endsAt) ]
                                            (pick l "Next shift: " "Neste vakt: " ++ n.scheduleName)
                                      )
                                    ]

                                Nothing ->
                                    []
                           )

                  else
                    []
                , List.map (\p -> incidentItem ctx "page-" p [ ListItem.accent Theme.Danger, ListItem.meta (pick l "Paged, not acknowledged" "Varslet, ikke kvittert") ]) me.pages
                , List.map
                    (\r ->
                        ( "review-" ++ String.fromInt r.id
                        , ListItem.view [ ListItem.href (Route.href (Route.Postmortem r.id)), ListItem.secondary (label r.number ++ " · " ++ pick l "Waits for your review" "Venter på din gjennomgang") ] r.title
                        )
                    )
                    me.reviews
                , List.map
                    (\i ->
                        ( "item-" ++ String.fromInt i.id
                        , ListItem.view
                            [ ListItem.href (Route.href (Route.Postmortem i.postmortemId))
                            , ListItem.secondary
                                ((if i.overdue then
                                    pick l "Action item, overdue since " "Tiltak, forfalt siden "

                                  else
                                    pick l "Action item, due " "Tiltak, frist "
                                 )
                                    ++ Parts.dueText l i
                                    ++ " · "
                                    ++ label i.number
                                )
                            ]
                            i.title
                        )
                    )
                    me.items
                , List.map (\r -> incidentItem ctx "mine-" { number = r.number, title = r.title, severity = r.severity } [ ListItem.meta (pick l "You are involved" "Du er involvert") ]) me.incidents
                ]

        section id title aria remote empty =
            Layout.stack [ Layout.gap 2 ]
                [ Text.headingAt 2 title
                , ListItem.viewRemote
                    [ ListItem.ariaLabel aria
                    , ListItem.listId id
                    , ListItem.onRetry Retry
                    , ListItem.emptyState [ EmptyState.title empty ]
                    , ListItem.settings ctx.settings
                    ]
                    remote
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ section "for-you" (pick l "For you" "For deg") (pick l "What waits for you" "Det som venter på deg") (Remote.map forYou model.me) (pick l "Nothing waits for you." "Ingenting venter på deg.")
        , Layout.grid [ Layout.columns 2, Layout.minColumn 300, Layout.gap 4 ]
            (List.concat
                [ if ctx.can "incident.read" then
                    [ section "open-incidents"
                        (pick l "Open incidents" "Åpne hendelser")
                        (pick l "Open incidents, worst first" "Åpne hendelser, verst først")
                        (Remote.map (List.map (\r -> incidentItem ctx "open-" { number = r.number, title = r.title, severity = r.severity } [])) model.open)
                        (pick l "No open incidents." "Ingen åpne hendelser.")
                    ]

                  else
                    []
                , if ctx.can "oncall.read" then
                    [ section "on-call-now"
                        (pick l "On call now" "På vakt nå")
                        (pick l "Who is on call now" "Hvem som har vakt nå")
                        (Remote.map
                            (List.map
                                (\s ->
                                    ( String.fromInt s.scheduleId
                                    , ListItem.view
                                        (ListItem.href (Route.href (Route.Schedule s.scheduleId))
                                            :: (case s.current of
                                                    Just now ->
                                                        [ ListItem.secondary (now.person ++ pick l " until " " til " ++ Ui.timeText ctx.settings now.endsAt) ]

                                                    Nothing ->
                                                        -- the one schedule that needs somebody
                                                        [ ListItem.trailing [ Badge.view [ Badge.tone Theme.Danger, Badge.settings ctx.settings ] (pick l "Nobody on call" "Ingen på vakt") ] ]
                                               )
                                        )
                                        s.scheduleName
                                    )
                                )
                            )
                            model.onCall
                        )
                        (pick l "No schedules yet." "Ingen vaktplaner ennå.")
                    ]

                  else
                    []
                ]
            )
        ]
