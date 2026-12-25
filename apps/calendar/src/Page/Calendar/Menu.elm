module Page.Calendar.Menu exposing (items)

{-| The context menu of an agenda row: Open, Reply (for an invitation) and Delete (for
an event the person may change). The menu key and a right-click both open it.
-}

import Copy.Calendar as Copy
import Gcal exposing (ResponseStatus(..))
import Klar.Icon as Icon
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Occurrence exposing (Occurrence)


items :
    { locale : Locale, mayWrite : Bool }
    ->
        { open : Occurrence -> msg
        , openPage : Occurrence -> msg
        , reply : Occurrence -> ResponseStatus -> msg
        , delete : Occurrence -> msg
        }
    -> Occurrence
    -> List (Menu.Item msg)
items { locale, mayWrite } config occ =
    let
        l =
            locale

        invited =
            occ.served |> Maybe.map .invited |> Maybe.withDefault False

        organiser =
            case Gcal.selfAttendee occ.event of
                Just a ->
                    a.organizer

                Nothing ->
                    True

        reply label status =
            Menu.item label (config.reply occ status)
    in
    [ Menu.item (Copy.open l) (config.open occ) |> Menu.withIcon Icon.externalLink
    , Menu.item (Copy.openPage l) (config.openPage occ) |> Menu.withIcon Icon.fileText
    ]
        ++ (if mayWrite && invited && not organiser then
                [ Menu.separator
                , Menu.heading (Copy.reply l)
                , reply (Copy.yes l) Accepted
                , reply (Copy.maybe l) Tentative
                , reply (Copy.no l) Declined
                ]

            else
                []
           )
        ++ (if mayWrite && Gcal.canEdit occ.calendar && not (invited && not organiser) && not (Occurrence.isHoliday occ) then
                [ Menu.separator
                , Menu.item (Copy.delete l) (config.delete occ) |> Menu.danger |> Menu.withIcon Icon.trash
                ]

            else
                []
           )
