module Page.EventEdit.Scope exposing (applies, atOf, fields, view)

{-| The editor's question for one date of a series (N10, plan 5 B): "This event", "This and
following events" or "All events". The event page opens the editor with the occurrence in its
address (`?at=<start ms>&start=<wall>&end=<wall>`); the form then shows that date's time, and
the save sends the chosen `scope` with the occurrence's `originalStartMs`. The server applies
the same wall-clock change to the series for "All events".
-}

import Html exposing (Html)
import Json.Encode as Encode
import Klar.Locale as Locale exposing (Locale)
import Klar.Radio as Radio
import Klar.Settings exposing (Settings)


{-| The occurrence's start in milliseconds, from the address query.
-}
atOf : String -> Maybe Int
atOf query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ "at", value ] ->
                        String.toInt value

                    _ ->
                        Nothing
            )
        |> List.head


{-| The question is asked for an occurrence of a stored rule.
-}
applies : Maybe Int -> String -> Bool
applies at rrule =
    at /= Nothing && rrule /= ""


{-| The fields a save adds: none when the question does not apply.
-}
fields : Maybe Int -> String -> String -> List ( String, Encode.Value )
fields at rrule scope =
    case ( at, rrule /= "" ) of
        ( Just ms, True ) ->
            [ ( "scope", Encode.string scope ), ( "originalStartMs", Encode.int ms ) ]

        _ ->
            []


view : Settings -> Locale -> (String -> msg) -> String -> Html msg
view settings locale onChange scope =
    Radio.view
        [ Radio.label (Locale.pick locale { en = "Which events?", nb = "Hvilke hendelser?" })
        , Radio.options
            [ Radio.option "this" (Locale.pick locale { en = "This event", nb = "Denne hendelsen" })
            , Radio.option "following" (Locale.pick locale { en = "This and following events", nb = "Denne og de neste" })
            , Radio.option "all" (Locale.pick locale { en = "All events", nb = "Alle hendelsene" })
            ]
        , Radio.selected (Just scope)
        , Radio.onChange onChange
        , Radio.id "edit-scope"
        ]
