module Ui exposing (notice)

import Klar.Alert as Alert


notice : msg -> String -> Html msg
notice onDismiss message =
    Alert.view [ Alert.onDismiss onDismiss, Alert.polite ] message
