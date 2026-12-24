module Page.Home.Tiles exposing (Links, view)

{-| The company tiles of Home. Each number is a link to the list that proves it.
-}

import Api.Home exposing (Company)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Card as Card
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote exposing (Remote)
import Klar.Stat as Stat
import Ui


type alias Links =
    { headcount : String
    , leavers : String
    , joiners : String -> String -> String
    , requests : String
    }


view : Context -> { retry : msg, company : Remote Company, tileLinks : Links } -> Html msg
view ctx config =
    let
        t =
            Ui.pick ctx
    in
    Card.view [ Card.id "block-company", Card.title (t "Selskapet" "Company") ]
        (Ui.block ctx config.retry "home-company" config.company (\c -> [ tiles ctx config.tileLinks c ]))


tiles : Context -> Links -> Company -> Html msg
tiles ctx links c =
    let
        t =
            Ui.pick ctx

        tile id attributes =
            Card.view [ Card.flush ] [ Stat.view (Stat.id id :: Stat.settings ctx.settings :: attributes) ]

        percent value =
            Format.decimal (Ui.lang ctx) 1 value ++ " %"
    in
    Layout.grid [ Layout.minColumn 200, Layout.gap 4 ]
        [ tile "tile-headcount"
            [ Stat.label (t "Ansatte" "Headcount")
            , Stat.int c.headcount
            , Stat.icon Icon.users
            , Stat.change { current = toFloat c.headcount, previous = toFloat c.headcountPrev }
            , Stat.caption (t "mot forrige månedsslutt" "against last month end")
            , Stat.href (Link.internal links.headcount)
            ]
        , tile "tile-joiners"
            [ Stat.label (t "Nyansatte denne måneden" "Joiners this month")
            , Stat.int c.hiresThisMonth
            , Stat.icon Icon.user
            , Stat.href (Link.internal (links.joiners (String.left 8 c.today ++ "01") c.today))
            ]
        , tile "tile-leavers"
            [ Stat.label (t "Avganger denne måneden" "Leavers this month")
            , Stat.int c.leaversThisMonth
            , Stat.icon Icon.logOut
            , Stat.href (Link.internal links.leavers)
            ]
        , tile "tile-sick-rate"
            [ Stat.label (t "Sykefravær denne måneden" "Sick leave this month")
            , Stat.decimal 1 c.sickRate
            , Stat.unit "%"
            , Stat.icon Icon.calendar
            , Stat.change { current = c.sickRate, previous = c.sickRatePrevYear }
            , Stat.lowerIsBetter
            , Stat.caption (t "samme måned i fjor: " "same month last year: " ++ percent c.sickRatePrevYear)
            , Stat.href (Link.internal links.requests)
            ]
        , tile "tile-away-today"
            [ Stat.label (t "Borte i dag" "Away today")
            , Stat.int c.awayToday
            , Stat.icon Icon.calendar
            , Stat.href (Link.internal links.requests)
            ]
        , tile "tile-requests-waiting"
            [ Stat.label (t "Søknader som venter" "Requests waiting")
            , Stat.int c.requestsWaiting
            , Stat.icon Icon.inbox
            , Stat.href (Link.internal links.requests)
            ]
        ]
