module Klar.Table.Saved exposing (Layout, apply, decoder, default, encode, fromModel)

{-| The layout of a table that an application keeps between visits: which
columns are shown, in what order, their widths and the density. Versioned JSON, decoded
tolerantly: every field is optional, unknown fields are ignored, and an entry
of the wrong type is dropped without losing the rest.
-}

import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Table.Order as Order
import Klar.Table.Resize as Resize
import Klar.Table.Types exposing (Model)
import Klar.Theme exposing (Density(..))


type alias Layout =
    { visibility : Dict String Bool
    , order : List String
    , widths : Dict String Int
    , density : Density
    }


default : Layout
default =
    { visibility = Dict.empty
    , order = []
    , widths = Dict.empty
    , density = Normal
    }


fromModel : Model -> Layout
fromModel model =
    { visibility = model.visibility
    , order = model.order
    , widths = model.widths
    , density = model.density
    }


{-| Replaces the layout of the state: a column the layout does not mention gets
its defaults (shown unless `hiddenByDefault`, its declared width).
-}
apply : Layout -> Model -> Model
apply layout model =
    { model
        | visibility = layout.visibility
        , order = layout.order
        , widths = layout.widths
        , density = layout.density
    }


encode : Layout -> Encode.Value
encode layout =
    Encode.object
        [ ( "v", Encode.int 1 )
        , ( "visibility", Encode.dict identity Encode.bool layout.visibility )
        , ( "order", Encode.list Encode.string layout.order )
        , ( "widths", Encode.dict identity Encode.int layout.widths )
        , ( "density", Encode.string (densityName layout.density) )
        ]


decoder : Decoder Layout
decoder =
    Decode.oneOf [ Decode.field "v" Decode.int, Decode.succeed 1 ]
        |> Decode.andThen
            (\version ->
                if version > 1 then
                    Decode.fail ("This layout was written by a newer version (v" ++ String.fromInt version ++ ")")

                else
                    Decode.map4 Layout
                        (optionalField "visibility" (tolerantDict Decode.bool) Dict.empty)
                        (optionalField "order"
                            (Decode.list (Decode.oneOf [ Decode.map Just Decode.string, Decode.succeed Nothing ])
                                |> Decode.map (List.filterMap identity >> Order.clean)
                            )
                            []
                        )
                        (optionalField "widths" (tolerantDict Decode.int) Dict.empty
                            |> Decode.map (Dict.map (\_ px -> Resize.store px))
                        )
                        (optionalField "density" (Decode.string |> Decode.map densityFromName) Normal)
            )


optionalField : String -> Decoder a -> a -> Decoder a
optionalField name inner fallback =
    Decode.oneOf [ Decode.field name inner, Decode.succeed fallback ]


{-| A JSON object whose entries of the wrong type are left out.
-}
tolerantDict : Decoder a -> Decoder (Dict String a)
tolerantDict inner =
    Decode.dict (Decode.oneOf [ Decode.map Just inner, Decode.succeed Nothing ])
        |> Decode.map (Dict.foldl (\key value acc -> Maybe.map (\v -> Dict.insert key v acc) value |> Maybe.withDefault acc) Dict.empty)


densityName : Density -> String
densityName density =
    case density of
        Compact ->
            "compact"

        Normal ->
            "normal"

        Comfortable ->
            "comfortable"


densityFromName : String -> Density
densityFromName name =
    case name of
        "compact" ->
            Compact

        "comfortable" ->
            Comfortable

        _ ->
            Normal
