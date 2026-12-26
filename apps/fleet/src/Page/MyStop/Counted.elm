module Page.MyStop.Counted exposing (Filled, asksCount, body)

{-| What the driver filled in on a stop, as the server takes it.
-}

import Api.Driver as Driver exposing (Outcome(..), Stop)
import Json.Encode as E
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.PinInput as PinInput


{-| The part of the page that a recording is made of.
-}
type alias Filled a =
    { a
        | stop : Stop
        , outcome : Outcome
        , reason : Maybe String
        , lateReason : Maybe String
        , parcels : NumberInput.State
        , recipient : String
        , note : String
        , cash : MoneyInput.State
        , pin : PinInput.State
    }


{-| A part of a delivery, and everything that was collected at a pickup, is a number of parcels.
-}
asksCount : Filled a -> Bool
asksCount model =
    model.outcome == Partial || (model.outcome == Delivered && model.stop.service == "pickup")


{-| What a recording sends.
-}
body : Filled a -> E.Value
body model =
    let
        maybe name encode value =
            case value of
                Just v ->
                    [ ( name, encode v ) ]

                Nothing ->
                    []

        delivering =
            model.outcome /= Failed
    in
    E.object
        (List.concat
            [ [ ( "version", E.int model.stop.version ), ( "outcome", E.string (Driver.outcomeName model.outcome) ) ]
            , maybe "reason" E.string model.reason
            , maybe "lateReason" E.string model.lateReason
            , if asksCount model then
                maybe "parcelsDone" E.int (NumberInput.value model.parcels |> Maybe.map round)

              else
                []
            , if delivering then
                [ ( "recipient", E.string (String.trim model.recipient) ) ]

              else
                []
            , if delivering && model.stop.codMinor > 0 then
                maybe "codCollectedMinor" E.int (MoneyInput.value model.cash |> Maybe.map Money.toMinor)

              else
                []
            , if delivering && model.stop.codeRequired then
                maybe "deliveryCode" E.string (PinInput.value model.pin)

              else
                []
            , if String.isEmpty (String.trim model.note) then
                []

              else
                [ ( "note", E.string (String.trim model.note) ) ]
            ]
        )
