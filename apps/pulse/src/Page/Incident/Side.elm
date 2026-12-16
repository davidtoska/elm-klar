module Page.Incident.Side exposing (Group, narrowBelow, view)

{-| The side cards of the incident page. Wide: the cards in a column beside the timeline. Narrower than
`narrowBelow` pixels (390 px phones): the timeline first, then the cards in an `Accordion` of two groups.
-}

import Api.Incidents exposing (Detail)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Accordion as Accordion
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Settings as Settings
import Page.Incident.Cards as Cards


type Group
    = People
    | Around


groupIds : Ids Group
groupIds =
    Ids.list
        (\group ->
            case group of
                People ->
                    "people"

                Around ->
                    "around"
        )
        [ People, Around ]


{-| Viewport widths under this get the accordion.
-}
narrowBelow : Int
narrowBelow =
    600


view : Context -> Bool -> (Accordion.Msg Group -> msg) -> Accordion.State Group -> Detail -> Html msg -> Html msg
view ctx narrow toMsg state d rollback =
    let
        l =
            Settings.locale ctx.settings

        people =
            [ Cards.responders ctx d, Cards.services ctx d, Cards.alerts ctx d ]

        around =
            [ Cards.suspect ctx d rollback, Cards.runbook ctx d, Cards.similar ctx d, Cards.windowLinks ctx d.row ]
    in
    if narrow then
        Accordion.view toMsg
            [ Accordion.bordered, Accordion.headingLevel 2, Accordion.settings ctx.settings ]
            state
            [ Accordion.section groupIds People (Locale.pick l { en = "Responders, services and alerts", nb = "Responders, tjenester og varsler" }) [ Layout.stack [ Layout.gap 3 ] people ]
                |> Accordion.withCount (List.length d.pages + List.length d.services + List.length d.alerts)
            , Accordion.section groupIds Around (Locale.pick l { en = "Deploy, runbook and links", nb = "Utrulling, driftshåndbok og lenker" }) [ Layout.stack [ Layout.gap 3 ] around ]
            ]

    else
        Layout.stack [ Layout.gap 4 ] (people ++ around)
