module WithSettings exposing (view)

import Klar.Button as Button
import Klar.Settings as Settings


view : Settings.Settings -> Html msg
view settings =
    Button.view [ Button.primary, Button.settings settings ] "Save"


shared : List (Button.Attribute msg) -> Html msg
shared attrs =
    Button.view ([ Button.primary ] ++ attrs) "Open"
