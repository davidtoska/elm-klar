module Page.PublicStatus exposing (Model, Msg, blank, init, preview, tone, update, view)

{-| Screen 26: the public status page, with no session and no shell (plan 5.6). The language is the
browser's, with a switch; the mode follows the browser. The page asks for `/api/public/status` and
nothing else, so a signed-out visit never meets a 401.
-}

import Api
import Api.Status as Status exposing (Component, Page, Post)
import Copy.Status as Copy
import Html exposing (Html)
import Klar.Accordion as Accordion
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Time


type alias Model =
    { settings : Settings
    , page : Remote Page
    , past : Accordion.State Int
    }


type Msg
    = Got (Result Api.Failure Page)
    | Retry
    | Language Locale.Locale
    | PastMsg (Accordion.Msg Int)


init : Settings -> ( Model, Cmd Msg )
init settings =
    ( { settings = settings, page = Remote.Loading, past = Accordion.init "status-past" }
    , Status.getPage (Settings.locale settings) Got
    )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Got (Ok page) ->
            ( { model | page = Remote.settle model.page (Ok page) }, Cmd.none )

        Got (Err failure) ->
            ( { model | page = Remote.settle model.page (Err (Api.toProblem failure)) }, Cmd.none )

        Retry ->
            ( { model | page = Remote.refresh model.page }, Status.getPage (Settings.locale model.settings) Got )

        Language locale ->
            ( { model | settings = Settings.withLocale locale model.settings }, Cmd.none )

        PastMsg inner ->
            Accordion.update inner model.past |> Tuple.mapBoth (\past -> { model | past = past }) (Cmd.map PastMsg)


tone : String -> Theme.Tone
tone status =
    case status of
        "major" ->
            Theme.Danger

        "partial" ->
            Theme.Warning

        "degraded" ->
            Theme.Warning

        "maintenance" ->
            Theme.Info

        "resolved" ->
            Theme.Success

        "completed" ->
            Theme.Success

        "operational" ->
            Theme.Success

        _ ->
            Theme.Info


view : Model -> Html Msg
view model =
    let
        l =
            Settings.locale model.settings
    in
    Settings.scope model.settings
        [ Layout.container [ Layout.maxWidth 880, Layout.padding 6 ]
            [ Layout.stack [ Layout.gap 5 ]
                (PageHeader.view
                    [ PageHeader.title (Remote.toMaybe model.page |> Maybe.map .title |> Maybe.withDefault (Copy.pageTitle l))
                    , PageHeader.actions
                        [ SegmentedControl.view
                            [ SegmentedControl.label (Copy.language l)
                            , SegmentedControl.labelHidden
                            , SegmentedControl.id "status-language"
                            , SegmentedControl.options [ SegmentedControl.option Locale.en "EN", SegmentedControl.option Locale.nb "NB" ]
                            , SegmentedControl.selected l
                            , SegmentedControl.onChange Language
                            , SegmentedControl.settings model.settings
                            ]
                        ]
                    ]
                    :: RemoteView.view [ RemoteView.id "status", RemoteView.onRetry Retry, RemoteView.settings model.settings ]
                        model.page
                        (\page -> body model page)
                )
            ]
        ]


{-| The page as the editor shows it beside the draft (screen 25): the same view, with the title in place of the header.
-}
preview : Settings -> Model -> Page -> Html Msg
preview settings model page =
    Layout.stack [ Layout.gap 4 ]
        (Html.strong [] [ Html.text page.title ] :: body { model | settings = settings } page)


{-| A page that asks for nothing: what `preview` keeps its opened posts in.
-}
blank : Settings -> Model
blank settings =
    { settings = settings, page = Remote.NotAsked, past = Accordion.init "status-past" }


body : Model -> Page -> List (Html Msg)
body model page =
    let
        l =
            Settings.locale model.settings

        groups =
            List.foldl
                (\c acc ->
                    if List.member c.group (List.map Tuple.first acc) then
                        List.map
                            (\( g, cs ) ->
                                if g == c.group then
                                    ( g, cs ++ [ c ] )

                                else
                                    ( g, cs )
                            )
                            acc

                    else
                        acc ++ [ ( c.group, [ c ] ) ]
                )
                []
                page.components
    in
    [ if String.isEmpty page.intro then
        Html.text ""

      else
        Markdown.view [ Markdown.settings model.settings ] page.intro
    , Card.view [ Card.headingLevel 2, Card.id "status-overall" ]
        [ Badge.view [ Badge.tone (tone page.status), Badge.dot, Badge.settings model.settings ] (Copy.overall l page.status) ]
    , section model (Copy.activeHeading l) (Copy.nothingActive l) page.active
    , if List.isEmpty page.scheduled then
        Html.text ""

      else
        section model (Copy.plannedHeading l) (Copy.planned l) page.scheduled
    ]
        ++ List.map (group model) groups
        ++ [ days model page
           , pastView model page.past
           ]


section : Model -> String -> String -> List Post -> Html Msg
section model heading empty posts =
    Card.view [ Card.title heading, Card.headingLevel 2 ]
        (if List.isEmpty posts then
            [ Html.text empty ]

         else
            [ Layout.stack [ Layout.gap 4 ] (List.map (postView model) posts) ]
        )


postView : Model -> Post -> Html Msg
postView model p =
    let
        l =
            Settings.locale model.settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
            [ Html.strong [] [ Html.text p.title ]
            , Badge.view [ Badge.tone (tone p.state), Badge.settings model.settings ] (Copy.stateName l p.state)
            , if p.impact == "none" then
                Html.text ""

              else
                Badge.view [ Badge.tone (tone p.impact), Badge.outline, Badge.settings model.settings ] (Copy.impactName l p.impact)
            ]
        , Html.small [] [ Html.text (String.join ", " p.components ++ " · " ++ when model p) ]
        , updates model p
        ]


{-| A maintenance says from when to when, an incident since when.
-}
when : Model -> Post -> String
when model p =
    let
        text =
            Settings.dateTime model.settings
    in
    case ( p.kind, p.endsAt ) of
        ( "maintenance", Just ends ) ->
            text p.startsAt ++ " – " ++ text ends

        _ ->
            Copy.sinceText (Settings.locale model.settings) (text p.startsAt)


{-| The updates, newest first, each with its state, its day and time, and its Markdown as the composer previewed it.
-}
updates : Model -> Post -> Html Msg
updates model p =
    let
        l =
            Settings.locale model.settings

        update_ u =
            Layout.stack [ Layout.gap 1 ]
                [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                    [ Badge.view [ Badge.tone (tone u.state), Badge.dot, Badge.settings model.settings ] (Copy.stateName l u.state)
                    , Text.caption (Settings.dateTime model.settings u.at)
                    ]
                , Markdown.view [ Markdown.headingOffset 3, Markdown.settings model.settings ] u.body
                ]
    in
    Layout.stack [ Layout.gap 3 ] (List.map update_ p.updates)


group : Model -> ( String, List Component ) -> Html Msg
group model ( name, components ) =
    let
        l =
            Settings.locale model.settings

        row c =
            Layout.row [ Layout.gap 3, Layout.justifyBetween, Layout.wrap, Layout.alignCenter ]
                [ Layout.stack [ Layout.gap 1 ]
                    [ Html.strong [] [ Html.text c.name ]
                    , Html.small [] [ Html.text (Copy.uptime l (formatPercent l c.uptime)) ]
                    ]
                , Badge.view [ Badge.tone (tone c.status), Badge.dot, Badge.settings model.settings ] (Copy.statusName l c.status)
                ]
    in
    Card.view [ Card.title name, Card.headingLevel 2 ] [ Layout.stack [ Layout.gap 3 ] (List.map row components) ]


formatPercent : Locale.Locale -> Float -> String
formatPercent l value =
    let
        cents =
            round (value * 100)

        whole =
            cents // 100

        rest =
            modBy 100 cents
    in
    String.fromInt whole ++ Locale.pick l { en = ".", nb = "," } ++ String.padLeft 2 '0' (String.fromInt rest)


days : Model -> Page -> Html Msg
days model page =
    let
        l =
            Settings.locale model.settings

        count =
            List.head page.components |> Maybe.map (.days >> List.length) |> Maybe.withDefault 0

        label i =
            dateText model (Time.posixToMillis page.now - (count - 1 - i) * 86400000)
    in
    Card.view [ Card.title (Copy.daysHeading l), Card.headingLevel 2 ]
        [ Chart.heatmap
            [ Chart.id "status-days"
            , Chart.ariaLabel (Copy.daysAria l)
            , Chart.thresholds
                [ { upTo = 0, label = Copy.zoneName l 0, tone = Theme.Success }
                , { upTo = 1, label = Copy.zoneName l 1, tone = Theme.Info }
                , { upTo = 2, label = Copy.zoneName l 2, tone = Theme.Warning }
                , { upTo = 3, label = Copy.zoneName l 3, tone = Theme.Danger }
                ]
            , Chart.settings model.settings
            ]
            (Chart.grid
                { rows = List.map .name page.components
                , columns = List.map label (List.range 0 (count - 1))
                , cells = List.map (\c -> List.map (toFloat >> Just) c.days) page.components
                }
            )
        ]


dateText : Model -> Int -> String
dateText model ms =
    Format.dateShort (Settings.locale model.settings) (Settings.toDate model.settings (Time.millisToPosix ms))


pastView : Model -> List Post -> Html Msg
pastView model posts =
    let
        l =
            Settings.locale model.settings

        ids =
            Ids.list String.fromInt (List.map .id posts)
    in
    Card.view [ Card.title (Copy.pastHeading l), Card.headingLevel 2 ]
        (if List.isEmpty posts then
            [ Html.text (Copy.nothingPast l) ]

         else
            [ Accordion.view PastMsg
                [ Accordion.bordered, Accordion.headingLevel 3, Accordion.settings model.settings ]
                model.past
                (List.map
                    (\p ->
                        Accordion.section ids p.id p.title [ postView model p ]
                            |> Accordion.withSubtitle (when model p)
                            |> Accordion.withBadge (Badge.view [ Badge.tone (tone p.state), Badge.settings model.settings ] (Copy.stateName l p.state))
                    )
                    posts
                )
            ]
        )
