module Ui exposing (notice, noticeFromModel, withAttributes)

import Klar.Alert as Alert


notice : settings -> String -> Html msg
notice settings message =
    Alert.view [ Alert.polite, Alert.settings settings ] message


noticeFromModel : { model | settings : settings } -> String -> Html msg
noticeFromModel model message =
    Alert.view [ Alert.settings model.settings ] message


withAttributes : List (Alert.Attribute msg) -> String -> Html msg
withAttributes attributes message =
    Alert.view attributes message
