module Page.Print exposing (view)

{-| Print documents (screen 36, H19): the delivery note of a delivery group with its batch numbers,
in the customer's language. It is drawn without the application shell, so under print media there
is no navigation; the Print button is the only chrome and is hidden when printing.
-}

import Api.Delivery exposing (Note, NoteLine)
import Html exposing (Html)
import Html.Attributes as Attr
import PrintText as P exposing (Language, Word(..))


view : Note -> Html msg
view note =
    let
        language =
            P.fromCode note.language

        w =
            P.word language
    in
    Html.article [ Attr.id "print-document", Attr.class "print-page", Attr.style "padding" "24px", Attr.style "max-width" "820px" ]
        [ Html.h1 [] [ Html.text (w DeliveryNote ++ " " ++ note.number) ]
        , Html.dl []
            [ Html.dt [] [ Html.text (w Order) ]
            , Html.dd [] [ Html.text note.order ]
            , Html.dt [] [ Html.text (w Customer) ]
            , Html.dd [] [ Html.text note.customer ]
            , Html.dt [] [ Html.text (w Site) ]
            , Html.dd [] [ Html.text note.site ]
            , Html.dt [] [ Html.text (w DeliveryDate) ]
            , Html.dd [] [ Html.text note.due ]
            ]
        , Html.table [ Attr.style "width" "100%", Attr.style "border-collapse" "collapse" ]
            [ Html.thead []
                [ Html.tr []
                    [ Html.th [ Attr.style "text-align" "left" ] [ Html.text (w Product) ]
                    , Html.th [ Attr.style "text-align" "right" ] [ Html.text (w Quantity) ]
                    , Html.th [ Attr.style "text-align" "left" ] [ Html.text (w Batches) ]
                    ]
                ]
            , Html.tbody [] (List.map (row language) note.lines)
            ]
        ]


row : Language -> NoteLine -> Html msg
row _ line =
    Html.tr [ Attr.class "print-row" ]
        [ Html.td [] [ Html.text (line.sku ++ " · " ++ line.product) ]
        , Html.td [ Attr.style "text-align" "right" ] [ Html.text (String.fromInt line.quantity) ]
        , Html.td [] [ Html.text (String.join ", " (List.map (\( batch, q ) -> batch ++ " × " ++ String.fromInt q) line.batches)) ]
        ]
