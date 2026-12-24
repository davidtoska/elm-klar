module Ui.Pay exposing (Tab(..), frame)

{-| The frame of the pay screens (24): the title, the tabs as addresses (People, Bands,
Rounds) and the body. A manager who fills the sheets of a pay round sees no other tab.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Tabs as Tabs
import Route
import Ui


type Tab
    = People
    | Bands
    | Rounds


frame : Context -> Tab -> List (Html msg) -> List (Html msg) -> Html msg
frame ctx current actions body =
    let
        t =
            Ui.pick ctx

        address tab =
            case tab of
                People ->
                    Route.toPath Route.Pay

                Bands ->
                    Route.toPath Route.PayBands

                Rounds ->
                    Route.toPath (Route.PayRound Nothing)

        everyone =
            ctx.can "compensation.viewAll"
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (t "Lønn og bånd" "Pay and bands")
            , PageHeader.actions actions
            ]
            :: Tabs.links
                [ Tabs.ariaLabel (t "Lønn" "Pay")
                , Tabs.tabs
                    ((if everyone then
                        [ Tabs.tab People (t "Personer" "People"), Tabs.tab Bands (t "Lønnsbånd" "Bands") ]

                      else
                        []
                     )
                        ++ [ Tabs.tab Rounds (t "Lønnsoppgjør" "Rounds") ]
                    )
                , Tabs.settings ctx.settings
                ]
                { current = current, href = \tab -> Link.internal (address tab) }
            :: body
        )
