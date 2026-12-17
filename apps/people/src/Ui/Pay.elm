module Ui.Pay exposing (Tab(..), frame)

{-| The frame of the pay screens (24): the title, the tabs as addresses (People, Bands) and
the body. The Rounds tab comes with the pay round (S22).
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
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (t "Lønn og bånd" "Pay and bands")
            , PageHeader.actions actions
            ]
            :: Tabs.links
                [ Tabs.ariaLabel (t "Lønn" "Pay")
                , Tabs.tabs
                    [ Tabs.tab People (t "Personer" "People")
                    , Tabs.tab Bands (t "Lønnsbånd" "Bands")
                    ]
                , Tabs.settings ctx.settings
                ]
                { current = current, href = \tab -> Link.internal (address tab) }
            :: body
        )
