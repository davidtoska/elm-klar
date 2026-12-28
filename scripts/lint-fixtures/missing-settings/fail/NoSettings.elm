module NoSettings exposing (view)

import Klar.Button as Button
import Klar.Settings as Settings


view : Settings.Settings -> Html msg
view settings =
    Button.view [ Button.primary ] "Save"
