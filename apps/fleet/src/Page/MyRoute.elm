module Page.MyRoute exposing (facts, stopTone, view)

{-| The driver's run sheet (plan screen 27), built for a phone: the next stop on top with the
facts that matter at the door, then the later stops, then the recorded ones. Each stop opens on
its own address (`/my-route/stops/:id`), where the outcome is recorded.
-}

import Api exposing (Failure)
import Api.Driver as Driver exposing (Sheet, Stop)
import Clock
import Context exposing (Context)
import Copy.CloseOut as CloseOutWords
import Copy.Driver as Words
import Copy.Failure as Failure
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Ui


{-| `Nothing` inside a loaded answer is a driver without a route on the day.
-}
view : Context -> { sheet : Remote (Maybe Sheet), onReload : msg, onMove : String -> msg, moving : Bool, problem : Maybe Failure } -> Html msg
view ctx config =
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title (Words.myRoute ctx.locale) ]
            :: RemoteView.view [ RemoteView.id "my-route", RemoteView.onRetry config.onReload, RemoteView.settings ctx.settings ]
                config.sheet
                (\answer ->
                    case answer of
                        Just sheet ->
                            body ctx config sheet

                        Nothing ->
                            [ EmptyState.view
                                [ EmptyState.title (Words.word ctx.locale "noRoute")
                                , EmptyState.description (Words.word ctx.locale "noRouteBody")
                                , EmptyState.settings ctx.settings
                                ]
                            ]
                )
        )


isOpen : Stop -> Bool
isOpen stop =
    stop.status == "pending" || stop.status == "arrived"


type alias Config a msg =
    { a | onMove : String -> msg, moving : Bool, problem : Maybe Failure }


body : Context -> Config a msg -> Sheet -> List (Html msg)
body ctx config sheet =
    let
        open =
            List.filter isOpen sheet.stops

        finished =
            List.filter (isOpen >> not) sheet.stops

        route =
            sheet.route
    in
    List.concat
        [ [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                [ Badge.status (Ui.routeTone route.status) (Words.word ctx.locale route.status)
                , Text.strong route.code
                , Text.muted route.plate
                , Text.caption (Words.routeProgress ctx.locale route.stopsDone route.stopsTotal)
                ]
          ]
        , case config.problem of
            Just f ->
                [ Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "route-problem", Alert.settings ctx.settings ] (Failure.text ctx.locale f) ]

            Nothing ->
                []
        , if route.status == "published" || route.status == "loading" then
            [ beforeCard ctx config route ]

          else if route.status == "out" && List.isEmpty open then
            [ afterCard ctx config route ]

          else
            []
        , case open of
            next :: later ->
                List.concat
                    [ [ Card.view [ Card.title (Words.word ctx.locale "next"), Card.headingLevel 2, Card.accent Theme.Primary, Card.id "next-stop" ] (nextCard ctx next) ]
                    , if List.isEmpty later then
                        []

                      else
                        [ section ctx "later" later ]
                    ]

            [] ->
                []
        , if List.isEmpty finished then
            []

          else
            [ section ctx "finished" finished ]
        ]


{-| Before the route leaves: the vehicle check, and the start once it is loading.
-}
beforeCard : Context -> Config a msg -> Driver.Route -> Html msg
beforeCard ctx config route =
    let
        word =
            CloseOutWords.word ctx.locale

        checkButton attributes =
            Button.view
                (attributes ++ [ Button.large, Button.block, Button.id "open-check", Button.href (Link.internal (Route.toPath Route.MyCheck)), Button.settings ctx.settings ])
                (word "checkOpen")
    in
    Card.view [ Card.title (word "beforeYouLeave"), Card.headingLevel 2, Card.accent Theme.Primary, Card.id "before-route" ]
        (case ( route.checkState, route.status ) of
            ( "unsafe", _ ) ->
                [ Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (word "checkUnsafe") ]

            ( "ok", "loading" ) ->
                [ Text.paragraph (word "checkOk"), moveButton ctx config "out" "start" ]

            ( "ok", _ ) ->
                [ Text.paragraph (word "checkOk"), Text.muted (word "waitLoading") ]

            _ ->
                [ Text.paragraph (word "checkIntro"), checkButton [ Button.primary ] ]
        )


{-| Every stop is recorded: the close-out, or the last press when only that is left.
-}
afterCard : Context -> Config a msg -> Driver.Route -> Html msg
afterCard ctx config route =
    let
        word =
            CloseOutWords.word ctx.locale
    in
    Card.view [ Card.title (word "backAtDepot"), Card.headingLevel 2, Card.accent Theme.Primary, Card.id "after-route" ]
        (if route.closedOut then
            [ Text.paragraph (word "closedOut"), moveButton ctx config "completed" "complete" ]

         else
            [ Text.paragraph (word "closeOutIntro")
            , Button.view
                [ Button.primary, Button.large, Button.block, Button.id "open-close-out", Button.href (Link.internal (Route.toPath Route.MyCloseOut)), Button.settings ctx.settings ]
                (word "closeOutOpen")
            ]
        )


moveButton : Context -> Config a msg -> String -> String -> Html msg
moveButton ctx config to label =
    Button.view
        [ Button.primary, Button.large, Button.block, Button.id ("route-" ++ to), Button.loading config.moving, Button.onClick (config.onMove to), Button.settings ctx.settings ]
        (CloseOutWords.word ctx.locale label)


section : Context -> String -> List Stop -> Html msg
section ctx name stops =
    Card.view [ Card.title (Words.word ctx.locale name), Card.headingLevel 2 ]
        [ ListItem.list [ ListItem.ariaLabel (Words.word ctx.locale name), ListItem.settings ctx.settings ] (List.map (row ctx) stops) ]


row : Context -> Stop -> Html msg
row ctx stop =
    ListItem.view
        [ ListItem.secondary (stop.street ++ ", " ++ stop.city)
        , ListItem.meta (Clock.window stop.windowFromMin stop.windowToMin)
        , ListItem.href (Route.toPath (Route.MyStop stop.id))
        , ListItem.id ("stop-" ++ String.fromInt stop.id)
        , ListItem.accent (stopTone stop.status)
        ]
        (Words.stopTitle ctx.locale stop.seq ++ " · " ++ stop.customer)


stopTone : String -> Theme.Tone
stopTone status =
    case status of
        "pending" ->
            Theme.Neutral

        "arrived" ->
            Theme.Info

        other ->
            Ui.stopTone other


nextCard : Context -> Stop -> List (Html msg)
nextCard ctx stop =
    facts ctx stop
        ++ [ Button.view
                [ Button.primary
                , Button.large
                , Button.block
                , Button.id "open-next-stop"
                , Button.href (Link.internal (Route.toPath (Route.MyStop stop.id)))
                , Button.settings ctx.settings
                ]
                (Words.word ctx.locale "open")
           ]


{-| What the driver reads at the door: who, where, how to get in, when, what and how much.
-}
facts : Context -> Stop -> List (Html msg)
facts ctx stop =
    let
        line =
            \text -> Text.paragraph text

        note label value =
            if String.isEmpty (String.trim value) then
                []

            else
                [ line (label ++ ": " ++ value) ]
    in
    List.concat
        [ [ Text.strong (Words.stopTitle ctx.locale stop.seq ++ " · " ++ stop.orderNumber)
          , line (stop.recipient ++ " · " ++ stop.customer)
          , line (stop.street ++ ", " ++ stop.postalCode ++ " " ++ stop.city)
          ]
        , if String.isEmpty (String.trim stop.accessNote) then
            []

          else
            [ Alert.view [ Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Words.access ctx.locale stop.accessNote) ]
        , note (Words.word ctx.locale "instructions") stop.instructions
        , [ line (Words.windowText ctx.locale (Clock.window stop.windowFromMin stop.windowToMin))
          , line (Words.weightText ctx.locale stop.parcels (Ui.kg ctx.settings ((stop.weightG + 500) // 1000)))
          ]
        , if stop.codMinor > 0 then
            [ Badge.status Theme.Warning (Words.word ctx.locale "cash" ++ ": " ++ Format.currency ctx.locale "NOK" 2 (toFloat stop.codMinor / 100)) ]

          else
            []
        , flags ctx stop
        , phone ctx stop
        ]


flags : Context -> Stop -> List (Html msg)
flags ctx stop =
    let
        badges =
            List.concat
                [ if stop.podRequired then
                    [ Badge.status Theme.Info (Words.word ctx.locale "proof") ]

                  else
                    []
                , if stop.codeRequired then
                    [ Badge.status Theme.Info (Words.word ctx.locale "code") ]

                  else
                    []
                ]
    in
    if List.isEmpty badges then
        []

    else
        [ Layout.row [ Layout.gap 2, Layout.wrap ] badges ]


phone : Context -> Stop -> List (Html msg)
phone ctx stop =
    case ( String.isEmpty stop.phone, Link.external ("tel:" ++ String.filter (\c -> c /= ' ') stop.phone) ) of
        ( False, Just target ) ->
            [ Link.view [ Link.id ("call-" ++ String.fromInt stop.id), Link.settings ctx.settings ] target (Words.word ctx.locale "call" ++ " " ++ stop.phone) ]

        ( False, Nothing ) ->
            [ Text.text stop.phone ]

        _ ->
            []
