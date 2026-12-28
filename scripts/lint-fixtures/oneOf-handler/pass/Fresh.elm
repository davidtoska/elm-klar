module Fresh exposing (field)

import Html exposing (Html)
import Html.Events as Events
import Json.Decode as Decode


field : { highlighted : String } -> Html String
field model =
    Html.input
        [ Events.preventDefaultOn "keydown"
            (Decode.succeed ()
                |> Decode.andThen
                    (\_ ->
                        Decode.oneOf
                            [ Decode.field "key" Decode.string
                                |> Decode.andThen
                                    (\key ->
                                        if key == "Enter" then
                                            Decode.succeed ( model.highlighted, True )

                                        else
                                            Decode.fail "ignored"
                                    )
                            ]
                    )
            )
        , Events.on "input" (Decode.map identity (Decode.at [ "target", "value" ] Decode.string))
        ]
        []
