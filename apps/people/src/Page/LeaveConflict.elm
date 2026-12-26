module Page.LeaveConflict exposing (Plain, Wiring, fromRequest, view, yes)

{-| The merge card of the leave form: a save met a newer version of the request, and
`ConflictResolver` shows what the form sent against what is there now, field by field.
Values travel as text keyed like the request (`type`, `startDate`, `endDate`,
`halfStart`, `halfEnd`, `reason`).
-}

import Api.Leave as Leave
import Context exposing (Context)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Ui


{-| The text of the "on" side of a switch, in the language of the moment.
-}
yes : Context -> String
yes ctx =
    Ui.pick ctx "ja" "yes"


flag : Context -> Bool -> String
flag ctx on =
    if on then
        yes ctx

    else
        Ui.pick ctx "nei" "no"


{-| What a form or a request holds, before it is turned into text.
-}
type alias Plain =
    { code : String
    , startDate : String
    , endDate : String
    , halfStart : Bool
    , halfEnd : Bool
    , reason : String
    }


toText : Context -> Plain -> List ( String, String )
toText ctx p =
    [ ( "type", p.code )
    , ( "startDate", p.startDate )
    , ( "endDate", p.endDate )
    , ( "halfStart", flag ctx p.halfStart )
    , ( "halfEnd", flag ctx p.halfEnd )
    , ( "reason", String.trim p.reason )
    ]


fromRequest : Leave.Request -> Plain
fromRequest r =
    { code = r.code, startDate = r.startDate, endDate = r.endDate, halfStart = r.halfStart, halfEnd = r.halfEnd, reason = r.reason }


{-| The messages the card sends, and what it needs to know about the form.
-}
type alias Wiring msg =
    { resolver : ConflictResolver.Msg -> msg
    , apply : List ( String, Maybe String ) -> msg
    , retry : msg
    , cancel : msg
    , saving : Bool
    }


view : Context -> Wiring msg -> ConflictResolver.State -> { base : Plain, yours : Plain, theirs : Remote Plain } -> Html msg
view ctx wiring state { base, yours, theirs } =
    let
        lookup key snap =
            snap |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.map Tuple.second

        baseText =
            toText ctx base

        yoursText =
            toText ctx yours

        field theirText ( key, label ) =
            ConflictResolver.field key
                label
                { base = lookup key baseText, yours = lookup key yoursText, theirs = lookup key theirText }

        labels =
            [ ( "type", "Type" )
            , ( "startDate", Ui.pick ctx "Fra" "From" )
            , ( "endDate", Ui.pick ctx "Til" "To" )
            , ( "halfStart", Ui.pick ctx "Halv dag først" "Half day at the start" )
            , ( "halfEnd", Ui.pick ctx "Halv dag sist" "Half day at the end" )
            , ( "reason", Ui.pick ctx "Merknad" "Note" )
            ]

        title =
            Ui.pick ctx "Søknaden ble endret av noen andre" "Someone else changed this request"
    in
    Card.view [ Card.title title, Card.id "leave-conflict-card" ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Ui.landing "leave-conflict-said"
                [ Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.settings ctx.settings ]
                    (Ui.pick ctx "Velg verdien som skal gjelde der dere begge har endret noe, og lagre den sammenslåtte versjonen." "Choose the value to keep where you both changed something, then save the merged version.")
                ]
            , ConflictResolver.view wiring.resolver
                [ ConflictResolver.onApply wiring.apply
                , ConflictResolver.onRetry wiring.retry
                , ConflictResolver.saving wiring.saving
                , ConflictResolver.settings ctx.settings
                ]
                { label = title
                , ids = Ids.string
                , fields = Remote.map (\p -> List.map (field (toText ctx p)) labels) theirs
                }
                state
            , Button.view [ Button.secondary, Button.small, Button.onClick wiring.cancel, Button.settings ctx.settings ] (Ui.pick ctx "Avbryt" "Cancel")
            ]
        ]
