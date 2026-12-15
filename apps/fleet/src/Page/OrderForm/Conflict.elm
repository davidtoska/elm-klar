module Page.OrderForm.Conflict exposing (Snapshot, applyChoice, conflictFields, conflictKeys, snapshotOfDetail, snapshotOfForm)

{-| The three-way comparison of the order form after a 409: the editable facts of the order
the form was loaded from (base), of the draft (yours) and of the order as it is now (theirs),
as text, and how a choice is written back into the form. The customer and the address are not
compared: a change of either asks for its own save (SPEC.md).
-}

import Api.Orders exposing (Detail)
import Copy.OrderForm as Words
import Copy.OrderPage as OrderWords
import Dict exposing (Dict)
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.Form as Form
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.TimePicker as TimePicker
import Page.OrderForm.Declaration as Declaration exposing (fields)



-- KLAR GAP: ConflictResolver compares text only, so every field of the form is turned into text here and back in
-- `applyChoice`; a Form field cannot be handed to it directly (FINDINGS.md, F9).


type alias Snapshot =
    Dict String String


conflictKeys : List String
conflictKeys =
    [ "recipientName", "recipientPhone", "language", "service", "dueOn", "windowFrom", "windowTo", "priority", "weight", "volume", "parcels", "price", "cod", "cooled", "tailLift", "pod", "codeRequired", "reference", "instructions" ]


clockText : Int -> String
clockText total =
    String.padLeft 2 '0' (String.fromInt (total // 60)) ++ ":" ++ String.padLeft 2 '0' (String.fromInt (modBy 60 total))


parseClock : String -> Maybe TimePicker.Time
parseClock text =
    case String.split ":" text |> List.map String.toInt of
        [ Just hour, Just minute ] ->
            Just { hour = hour, minute = minute }

        _ ->
            Nothing


moneyText : Maybe Money -> String
moneyText amount =
    Maybe.map (\m -> String.fromFloat (toFloat (Money.toMinor m) / 100)) amount |> Maybe.withDefault ""


parseMoney : String -> Maybe Money
parseMoney text =
    String.toFloat text |> Maybe.andThen (\n -> Money.fromMinor Money.nok (round (n * 100)))


flagText : Locale -> Bool -> String
flagText locale flag =
    if flag then
        OrderWords.yes locale

    else
        OrderWords.no locale


snapshotOfDetail : Locale -> Detail -> Snapshot
snapshotOfDetail locale d =
    Dict.fromList
        [ ( "recipientName", d.recipientName )
        , ( "recipientPhone", d.recipientPhone )
        , ( "language", Words.languageName locale d.language )
        , ( "service", Words.serviceName locale d.service )
        , ( "dueOn", d.dueOn )
        , ( "windowFrom", clockText d.windowFromMin )
        , ( "windowTo", clockText d.windowToMin )
        , ( "priority", d.priority )
        , ( "weight", String.fromFloat (toFloat d.weightG / 1000) )
        , ( "volume", String.fromInt d.volumeL )
        , ( "parcels", String.fromInt d.parcels )
        , ( "price", moneyText (Declaration.minor d.priceMinor) )
        , ( "cod", moneyText (Declaration.minor d.codMinor) )
        , ( "cooled", flagText locale d.cooled )
        , ( "tailLift", flagText locale d.needsTailLift )
        , ( "pod", flagText locale d.podRequired )
        , ( "codeRequired", flagText locale d.codeRequired )
        , ( "reference", d.reference )
        , ( "instructions", d.instructions )
        ]


snapshotOfForm : Locale -> Form.State () -> Snapshot
snapshotOfForm locale state =
    let
        get field =
            Form.get field state

        number maybe =
            Maybe.map String.fromFloat maybe |> Maybe.withDefault ""

        whole maybe =
            Maybe.map (round >> String.fromInt) maybe |> Maybe.withDefault ""

        clock maybe =
            Maybe.map (TimePicker.toMinutes >> clockText) maybe |> Maybe.withDefault ""
    in
    Dict.fromList
        [ ( "recipientName", get fields.recipientName )
        , ( "recipientPhone", get fields.recipientPhone )
        , ( "language", get fields.language |> Maybe.map (Words.languageName locale) |> Maybe.withDefault "" )
        , ( "service", get fields.service |> Maybe.map (Words.serviceName locale) |> Maybe.withDefault "" )
        , ( "dueOn", get fields.dueOn |> Maybe.map Date.toIso |> Maybe.withDefault "" )
        , ( "windowFrom", clock (get fields.windowFrom) )
        , ( "windowTo", clock (get fields.windowTo) )
        , ( "priority", get fields.priority |> Maybe.withDefault "" )
        , ( "weight", number (get fields.weight) )
        , ( "volume", whole (get fields.volume) )
        , ( "parcels", whole (get fields.parcels) )
        , ( "price", moneyText (get fields.price) )
        , ( "cod", moneyText (get fields.cod) )
        , ( "cooled", flagText locale (get fields.cooled) )
        , ( "tailLift", flagText locale (get fields.tailLift) )
        , ( "pod", flagText locale (get fields.pod) )
        , ( "codeRequired", flagText locale (get fields.codeRequired) )
        , ( "reference", get fields.reference )
        , ( "instructions", get fields.instructions )
        ]


conflictLabel : Locale -> String -> String
conflictLabel locale key =
    case key of
        "recipientName" ->
            Words.recipientName locale

        "recipientPhone" ->
            Words.recipientPhone locale

        "language" ->
            Words.language locale

        "service" ->
            Words.serviceLabel locale

        "dueOn" ->
            Words.dueOn locale

        "windowFrom" ->
            OrderWords.windowFrom locale

        "windowTo" ->
            OrderWords.windowTo locale

        "priority" ->
            Words.priority locale

        "weight" ->
            Words.weight locale

        "volume" ->
            Words.volume locale

        "parcels" ->
            Words.parcels locale

        "price" ->
            Words.price locale

        "cod" ->
            Words.cod locale

        "cooled" ->
            Words.cooled locale

        "tailLift" ->
            Words.tailLift locale

        "pod" ->
            Words.pod locale

        "codeRequired" ->
            Words.codeRequired locale

        "reference" ->
            Words.reference locale

        _ ->
            Words.instructions locale


{-| The fields that the other person changed and the draft changed differently.
-}
conflictFields : Locale -> Snapshot -> Snapshot -> Snapshot -> List (ConflictResolver.Field String)
conflictFields locale base yours theirs =
    let
        read key snapshot =
            Dict.get key snapshot

        clash key =
            read key theirs /= read key base && read key yours /= read key theirs
    in
    List.filter clash conflictKeys
        |> List.map (\key -> ConflictResolver.field key (conflictLabel locale key) { base = read key base, yours = read key yours, theirs = read key theirs })


{-| Write one resolved choice into the form.
-}
applyChoice : Locale -> ( String, Maybe String ) -> Form.State () -> Form.State ()
applyChoice locale ( key, value ) state =
    let
        text =
            Maybe.withDefault "" value

        flag =
            text == OrderWords.yes locale

        option codes =
            List.filter (\code -> Words.languageName locale code == text || Words.serviceName locale code == text || code == text) codes |> List.head
    in
    case key of
        "recipientName" ->
            Form.set fields.recipientName text state

        "recipientPhone" ->
            Form.set fields.recipientPhone text state

        "language" ->
            Form.set fields.language (option [ "nb", "en" ]) state

        "service" ->
            Form.set fields.service (option [ "delivery", "pickup" ]) state

        "dueOn" ->
            Form.set fields.dueOn (Date.fromIso text) state

        "windowFrom" ->
            Form.set fields.windowFrom (parseClock text) state

        "windowTo" ->
            Form.set fields.windowTo (parseClock text) state

        "priority" ->
            Form.set fields.priority (Just text) state

        "weight" ->
            Form.set fields.weight (String.toFloat text) state

        "volume" ->
            Form.set fields.volume (String.toFloat text) state

        "parcels" ->
            Form.set fields.parcels (String.toFloat text) state

        "price" ->
            Form.set fields.price (parseMoney text) state

        "cod" ->
            Form.set fields.cod (parseMoney text) state

        "cooled" ->
            Form.set fields.cooled flag state

        "tailLift" ->
            Form.set fields.tailLift flag state

        "pod" ->
            Form.set fields.pod flag state

        "codeRequired" ->
            Form.set fields.codeRequired flag state

        "reference" ->
            Form.set fields.reference text state

        _ ->
            Form.set fields.instructions text state
