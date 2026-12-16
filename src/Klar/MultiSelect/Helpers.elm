module Klar.MultiSelect.Helpers exposing (isLoaded, viewLoading)

{-| Small helpers of `Klar.MultiSelect` that need neither its state nor its
messages. Unexposed.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Remote exposing (Remote(..))
import Klar.Select.Popup as Popup


{-| Whether the options are there to show: loaded, or kept from before.
-}
isLoaded : Remote a -> Bool
isLoaded remote =
    case remote of
        Loaded _ ->
            True

        Kept _ ->
            True

        _ ->
            False


viewLoading : Popup.Texts -> Html msg
viewLoading t =
    Html.div [ Attr.attribute "aria-busy" "true" ]
        [ Popup.viewSkeleton 5
        , Popup.viewFooter t.loading []
        ]
