module Klar.MultiSelect.Chips exposing
    ( Chip(..)
    , backTarget
    , chipText
    , defaultVisibleChips
    , forwardTarget
    , fromRemoveButton
    , hiddenPreview
    , isLabelled
    , numbered
    , resolve
    , spokenNames
    )

{-| How the chips of a multi select are worked out: which label or placeholder each chosen
value gets, the texts a screen reader hears, and where the focus goes when a chip is
removed. Unexposed; `Klar.MultiSelect` draws them.
-}

import Json.Decode as Decode
import Klar.MultiSelect.Chosen exposing (Selected)
import Klar.Remote exposing (Remote(..))
import Klar.Select as Select exposing (Option)
import Klar.Select.Option as Option
import Klar.Select.Popup as Popup


{-| A chosen value as the field shows it: with its label, or (when the options
that would tell the label have not arrived, or failed) as a muted placeholder
chip. A raw value is usually an id and is never shown in its place.
-}
type Chip id
    = Labelled (Option id)
    | Unresolved Bool
    | Unlisted


{-| The chosen values with labels, looked up in the current options for values
the component has not seen as options. `Unresolved True` is a value whose
options are still loading, `Unresolved False` one whose options failed. A list
that did load, and a server search (its options are only the latest hits), show
the text `valueText` makes of the value, or "Unknown value" (`Unlisted`).
-}
resolve : { config | valueText : Maybe (id -> String), serverSearch : Bool, options : Remote (List (Option id)) } -> List (Option id) -> List (Selected id) -> List (Chip id)
resolve config available selection =
    if List.all (\sel -> sel.option /= Nothing) selection then
        List.filterMap (\sel -> Maybe.map Labelled sel.option) selection

    else
        let
            unlisted value =
                case config.valueText of
                    Just toText ->
                        Labelled (Select.option value (toText value))

                    Nothing ->
                        Unlisted

            unknown value =
                if config.serverSearch then
                    unlisted value

                else
                    case config.options of
                        Loaded _ ->
                            unlisted value

                        Kept _ ->
                            unlisted value

                        Failed _ ->
                            Unresolved False

                        _ ->
                            Unresolved True
        in
        List.map
            (\sel ->
                case sel.option of
                    Just opt ->
                        Labelled opt

                    Nothing ->
                        case Popup.findByValue sel.value available of
                            Just opt ->
                                Labelled opt

                            Nothing ->
                                unknown sel.value
            )
            selection


chipText : Popup.Texts -> Chip id -> String
chipText t chip =
    case chip of
        Labelled opt ->
            Option.label opt

        Unresolved True ->
            t.loading

        Unresolved False ->
            t.unavailable

        Unlisted ->
            t.unknownValue


{-| The labels for the summary a screen reader hears; values without a label
are said once ("Loading ...") instead of once each.
-}
spokenNames : Popup.Texts -> List (Chip id) -> List String
spokenNames t chips =
    let
        labels =
            List.filterMap
                (\chip ->
                    case chip of
                        Labelled opt ->
                            Just (Option.label opt)

                        Unresolved _ ->
                            Nothing

                        Unlisted ->
                            Nothing
                )
                chips

        unresolved =
            List.filter
                (\chip ->
                    case chip of
                        Labelled _ ->
                            False

                        Unresolved _ ->
                            True

                        Unlisted ->
                            True
                )
                chips
    in
    case unresolved of
        first :: _ ->
            labels ++ [ chipText t first ]

        [] ->
            labels


{-| How many chips the field shows when the application does not say.
-}
defaultVisibleChips : Int
defaultVisibleChips =
    5


{-| How many of the hidden values the "+N" chip names in its tooltip.
-}
hiddenPreview : Int
hiddenPreview =
    20


isLabelled : Chip id -> Bool
isLabelled item =
    case item of
        Labelled _ ->
            True

        _ ->
            False


{-| Every chip with its place among the chips that have a ×, which is the number
in the id of the ×. A chip without one has none.
-}
numbered : List (Chip id) -> List ( Int, Chip id )
numbered items =
    List.foldl
        (\item ( done, next ) ->
            ( ( next, item ) :: done
            , if isLabelled item then
                next + 1

              else
                next
            )
        )
        ( [], 0 )
        items
        |> Tuple.first
        |> List.reverse


{-| Where the focus goes when the chip at `position` is removed: the chip that
takes its place, or the field when it was the last one.
-}
forwardTarget : Int -> Int -> Maybe Int
forwardTarget position count =
    if position < count - 1 then
        Just position

    else
        Nothing


{-| Where the focus goes when the chip at `position` is removed with Backspace:
the chip before it, else the new first chip, else the field.
-}
backTarget : Int -> Int -> Maybe Int
backTarget position count =
    if position > 0 then
        Just (position - 1)

    else if count > 1 then
        Just 0

    else
        Nothing


{-| A click that started on a chip's remove button must not open the list.
-}
fromRemoveButton : Decode.Decoder Bool
fromRemoveButton =
    let
        hasClass path =
            Decode.oneOf
                [ Decode.at (path ++ [ "className" ]) Decode.string |> Decode.map (String.contains "klar-tag__remove")
                , Decode.succeed False
                ]
    in
    Decode.map2 (||) (hasClass [ "target" ]) (hasClass [ "target", "parentElement" ])
