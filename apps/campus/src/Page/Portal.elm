module Page.Portal exposing (Model, Msg, enter, update, view)

{-| The guardian portal (screen 27): a card per child on the home (today's lessons, absence this
term, what is new), the child page (`Page.PortalChild`) and "Report absence" (`Page.PortalAbsence`).
One page for Main: the route says which of the three is open.
-}

import Api
import Api.Portal as Portal exposing (Child, Family)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.CardList as CardList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Page.PortalAbsence
import Page.PortalChild
import Plural
import Query
import Route exposing (Route)
import Timetable
import Ui exposing (Effect(..))


type Model
    = Home (Remote Family)
    | Child Page.PortalChild.Model
    | Absence Page.PortalAbsence.Model


type Msg
    = Got (Result Api.Failure Family)
    | Reload
    | ChildMsg Page.PortalChild.Msg
    | AbsenceMsg Page.PortalAbsence.Msg


{-| The route was entered; `kept` is the page that was open: a child's page stays when only its tab changed.
-}
enter : Context -> String -> Route -> String -> Maybe Model -> ( Model, Cmd Msg )
enter context nonce route query kept =
    let
        child ( m, cmd ) =
            ( Child m, Cmd.map ChildMsg cmd )
    in
    case ( route, kept ) of
        ( Route.PortalChild id, Just (Child open) ) ->
            if open.id == id then
                child (Page.PortalChild.openTab context query open)

            else
                child (Page.PortalChild.init context query id)

        ( Route.PortalChild id, _ ) ->
            child (Page.PortalChild.init context query id)

        ( Route.PortalAbsence, _ ) ->
            Page.PortalAbsence.init context nonce (Query.param "child" query |> Maybe.andThen String.toInt) |> (\( m, cmd ) -> ( Absence m, Cmd.map AbsenceMsg cmd ))

        _ ->
            ( Home Remote.Loading, load context )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/portal/children" Portal.familyDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case ( msg, model ) of
        ( Got result, Home children ) ->
            Ui.settle children result |> (\( next, effect ) -> ( Home next, Cmd.none, effect ))

        ( Reload, Home children ) ->
            ( Home (Remote.refresh children), load context, NoEffect )

        ( ChildMsg inner, Child page ) ->
            Page.PortalChild.update context inner page |> (\( m, cmd, effect ) -> ( Child m, Cmd.map ChildMsg cmd, effect ))

        ( AbsenceMsg inner, Absence page ) ->
            Page.PortalAbsence.update context inner page |> (\( m, cmd, effect ) -> ( Absence m, Cmd.map AbsenceMsg cmd, effect ))

        _ ->
            ( model, Cmd.none, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    case model of
        Home children ->
            home context children

        Child page ->
            Html.map ChildMsg (Page.PortalChild.view context page)

        Absence page ->
            Html.map AbsenceMsg (Page.PortalAbsence.view context page)


home : Context -> Remote Family -> Html Msg
home context family =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader { title = Copy.portalHome locale, subtitle = People.portalIntro locale, back = Nothing, actions = [], badges = [] }
        , unreadNotice settings family
        , Layout.stack [ Layout.gap 2 ]
            [ Text.heading (People.childrenIntro locale)
            , if (Remote.toMaybe family |> Maybe.map .children) == Just [] then
                Text.secondary (People.noChildren locale)

              else
                CardList.view
                    [ CardList.id "portal-children"
                    , CardList.onRetry Reload
                    , CardList.actions (\c -> [ openButton settings locale c ])
                    , CardList.settings settings
                    ]
                    { label = People.childrenIntro locale
                    , items = Remote.map .children family
                    , ids = Ids.int
                    , id = .id
                    , title = \c -> c.firstName ++ " " ++ c.lastName
                    , fields =
                        [ CardList.field (People.yearLabel locale) (\c -> Html.text (People.yearShort locale c.yearLevel ++ ", " ++ c.group))
                        , CardList.field (text locale "I dag" "Today") (\c -> Html.text (todayText locale c))
                        , CardList.field (text locale "Fravær denne terminen" "Absence this term") (\c -> Html.text (absenceText locale c))
                        , CardList.field (text locale "Vitnemål" "Report cards") (\c -> Html.text (newText locale c))
                        ]
                    }
            ]
        ]


{-| Messages belong to the guardian and not to one child, so they stand above the cards.
-}
unreadNotice : Settings.Settings -> Remote Family -> Html msg
unreadNotice settings family =
    let
        locale =
            Settings.locale settings
    in
    case Remote.toMaybe family |> Maybe.map .unreadMessages |> Maybe.withDefault 0 of
        0 ->
            Html.text ""

        n ->
            Alert.view
                [ Alert.id "portal-unread"
                , Alert.tone Theme.Info
                , Alert.actions
                    [ Button.view [ Button.small, Button.secondary, Button.id "portal-unread-open", Button.href (Link.internal (Route.href Route.PortalMessages)), Button.settings settings ]
                        (text locale "Åpne meldinger" "Open messages")
                    ]
                , Alert.settings settings
                ]
                (text locale "Du har " "You have " ++ Plural.count locale n { nb = ( "ulest melding fra skolen.", "uleste meldinger fra skolen." ), en = ( "unread message from the school.", "unread messages from the school." ) })


openButton : Settings.Settings -> Locale -> Child -> Html msg
openButton settings locale c =
    Button.view
        [ Button.secondary
        , Button.id ("portal-open-" ++ String.fromInt c.id)
        , Button.href (Link.internal (Route.href (Route.PortalChild c.id)))
        , Button.settings settings
        ]
        (text locale "Åpne" "Open")


todayText : Locale -> Child -> String
todayText locale c =
    case List.filter (\l -> l.status /= "cancelled") c.today of
        [] ->
            text locale "Ingen timer i dag" "No lessons today"

        lessons ->
            Plural.count locale (List.length lessons) { nb = ( "time, første ", "timer, første " ), en = ( "lesson, the first ", "lessons, the first " ) }
                ++ (List.head lessons |> Maybe.map (\l -> Timetable.clock l.startsMin ++ " " ++ l.course) |> Maybe.withDefault "")


absenceText : Locale -> Child -> String
absenceText locale c =
    String.fromInt c.absent
        ++ text locale " udokumentert, " " absent, "
        ++ String.fromInt c.excused
        ++ text locale " dokumentert, " " excused, "
        ++ String.fromInt c.late
        ++ text locale " for sent, av " " late, of "
        ++ Plural.count locale c.lessons { nb = ( "time", "timer" ), en = ( "lesson", "lessons" ) }


newText : Locale -> Child -> String
newText locale c =
    if c.newCards > 0 then
        text locale "Nytt vitnemål er publisert" "A new report card is published"

    else
        text locale "Ingen nye vitnemål" "No new report card"
