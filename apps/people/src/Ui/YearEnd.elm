module Ui.YearEnd exposing (alert, sentence)

{-| The year-end line of "My time off" (1 November to 31 December): per balance type,
what carries over and what is lost if no more leave is taken.
-}

import Api.Leave exposing (LeaveType)
import Api.YearEnd exposing (Line, Preview)
import Context exposing (Context)
import Copy.Leave as C
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.Theme as Theme
import Ui


{-| One sentence for a type, or nothing where there is nothing to carry or lose.
-}
sentence : Context -> List LeaveType -> Line -> Maybe String
sentence ctx types line =
    let
        lang =
            Ui.lang ctx

        label =
            C.typeLabel lang types line.code

        expires =
            if line.expiryDay /= "" && line.carryC > 0 then
                Ui.pick ctx
                    (" De overførte dagene utløper " ++ C.dateRange lang line.expiryDay line.expiryDay ++ ".")
                    (" The carried days expire on " ++ C.dateRange lang line.expiryDay line.expiryDay ++ ".")

            else
                ""
    in
    if line.carryC == 0 && line.expiredC == 0 then
        Nothing

    else
        Just
            (label
                ++ ": "
                ++ Ui.pick ctx
                    ("Hvis du ikke tar mer fravær, overføres " ++ C.amount lang line.carryC ++ " og " ++ C.amount lang line.expiredC ++ " går tapt 31. desember.")
                    ("If you take no more leave, " ++ C.amount lang line.carryC ++ " carry over and " ++ C.amount lang line.expiredC ++ " are lost on 31 December.")
                ++ expires
            )


{-| The alert, shown only inside the window the server names and when some type has a line.
-}
alert : Context -> List LeaveType -> Preview -> Html msg
alert ctx types preview =
    case ( preview.window, List.filterMap (sentence ctx types) preview.lines ) of
        ( True, (_ :: _) as sentences ) ->
            Alert.viewWith [ Alert.id "year-end-line", Alert.tone Theme.Info, Alert.title (Ui.pick ctx "Årsskiftet" "The year end"), Alert.settings ctx.settings ]
                [ Layout.stack [ Layout.gap 1 ] (List.map (\s -> Html.div [] [ Html.text s ]) sentences) ]

        _ ->
            Html.text ""
