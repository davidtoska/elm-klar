module Scan exposing (Outcome(..), Tally, apply, pick, tally)

{-| A scanned or typed code applied to the lines of a receipt (H18, plan section 5 F): an EAN-13 or a
SKU adds 1 to "received now" of the line it belongs to. A code that matches no line, or one that
would take a line above its open quantity, changes nothing and is counted, so the desk can say
how many scans did not count.
-}

import Dict exposing (Dict)


type Outcome
    = Added String
    | Unknown
    | OverQuantity String


type alias Tally =
    { unknown : Int, over : Int }


{-| Add 1 to the line the code belongs to. The code is trimmed; a SKU matches in any case.
-}
apply : String -> List { r | id : String, sku : String, ean : String, expected : Int, received : Maybe Float } -> ( List { r | id : String, sku : String, ean : String, expected : Int, received : Maybe Float }, Outcome )
apply raw rows =
    let
        code =
            String.trim raw |> String.toLower

        matches row =
            code /= "" && (String.toLower row.ean == code || String.toLower row.sku == code)
    in
    case List.filter matches rows of
        [] ->
            ( rows, Unknown )

        row :: _ ->
            let
                next =
                    Maybe.withDefault 0 row.received + 1
            in
            if round next > row.expected then
                ( rows, OverQuantity row.id )

            else
                ( List.map
                    (\r ->
                        if r.id == row.id then
                            { r | received = Just next }

                        else
                            r
                    )
                    rows
                , Added row.id
                )


tally : Outcome -> Tally -> Tally
tally outcome counts =
    case outcome of
        Added _ ->
            counts

        Unknown ->
            { counts | unknown = counts.unknown + 1 }

        OverQuantity _ ->
            { counts | over = counts.over + 1 }


{-| Count one unit of a pick: the code (a batch, a SKU or an EAN-13) adds 1 to the first batch it
fits that is not held and is not counted full. `counted` is what is picked so far per batch.
-}
pick : String -> List { r | batch : String, codes : List String, toPick : Int, held : Bool } -> Dict String Int -> ( Dict String Int, Outcome )
pick raw rows counted =
    let
        code =
            String.trim raw |> String.toLower

        fits =
            List.filter (\r -> code /= "" && not r.held && List.any (\c -> String.toLower c == code) (r.batch :: r.codes)) rows

        now row =
            Dict.get row.batch counted |> Maybe.withDefault 0
    in
    case ( List.filter (\r -> now r < r.toPick) fits, fits ) of
        ( row :: _, _ ) ->
            ( Dict.insert row.batch (now row + 1) counted, Added row.batch )

        ( [], row :: _ ) ->
            ( counted, OverQuantity row.batch )

        ( [], [] ) ->
            ( counted, Unknown )
