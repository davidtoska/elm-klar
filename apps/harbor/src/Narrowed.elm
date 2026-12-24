module Narrowed exposing (hidden, names, note, parameters)

{-| A list opened from a number: a tile, a bar or a report row sets parameters the list has no
control for (`#/harbor/orders?quick=open`). The list sends them on, and says so above its rows with
one press to show everything again.
-}

import Context exposing (Context)
import Copy.Reports as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Text as Text
import Url
import Url.Builder


{-| The parameters a link can set on the list of a kind.
-}
names : String -> List String
names kind =
    case kind of
        "orders" ->
            [ "quick", "reason", "from", "to", "createdFrom", "createdTo", "customer" ]

        "quotations" ->
            [ "quick", "lostReason", "createdFrom", "createdTo" ]

        "purchases" ->
            [ "status", "quick", "supplier", "from", "to" ]

        "shipments" ->
            [ "status", "quick" ]

        "memberships" ->
            [ "status", "role", "quick" ]

        "stock" ->
            [ "below", "held" ]

        "outbox" ->
            [ "status" ]

        "suppliers" ->
            [ "currency" ]

        "rfqs" ->
            [ "status", "quick", "supplier" ]

        "products" ->
            [ "branch", "status", "quick", "supplier" ]

        "returns" ->
            [ "status", "quick", "cause", "customer", "from", "to", "overdue" ]

        "incidents" ->
            [ "status", "severity" ]

        "counts" ->
            [ "status" ]

        _ ->
            []


{-| The set parameters as the server's query.
-}
parameters : List ( String, String ) -> List Url.Builder.QueryParameter
parameters params =
    params |> List.filter (\( _, value ) -> value /= "") |> List.map (\( name, value ) -> Url.Builder.string name value)


{-| The parameters of an address the list does not read itself (the generic list).
-}
hidden : String -> List ( String, String )
hidden query =
    query
        |> String.split "&"
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ name, value ] ->
                        Url.percentDecode value |> Maybe.map (Tuple.pair name)

                    _ ->
                        Nothing
            )


{-| What the list is narrowed to, by the parameters none of its controls shows; nothing when there
are none. `everything` is the address of the whole list.
-}
note : Context -> String -> String -> List ( String, String ) -> Html msg
note ctx kind everything params =
    case List.filter (\( _, value ) -> value /= "") params of
        [] ->
            Html.text ""

        set ->
            Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Text.paragraph (T.narrowedTo ctx.locale (String.join ", " (List.map (T.narrow ctx.locale kind) set)))
                , Button.view [ Button.secondary, Button.small, Button.id "narrowed-clear", Button.href (Link.internal everything), Button.settings ctx.settings ] (T.showAll ctx.locale)
                ]
