module Page.OrderForm.Conflict exposing (Input, addressText, conflictFields, ids, isResolved, merge, ownAddress)

{-| The three-way comparison of the order form after a 409: the order the form was loaded from
(base), the draft (yours) and the order as it is now (theirs). Each version is read from a form
that holds it, so a field is compared, shown and written back as the value the form keeps
(`ConflictResolver.fieldWith` and `resolvedValue`), never as text. The customer and the address
are one field: an address belongs to its customer, so one is never taken without the other.
-}

import Api.Customers exposing (AddressRow)
import Api.Orders exposing (Detail)
import Copy
import Copy.OrderForm as Words
import Copy.OrderPage as OrderWords
import Dict exposing (Dict)
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.Form as Form
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.TimePicker as TimePicker
import Page.OrderForm.Declaration as Declaration exposing (fields)
import Time


{-| `customers` and `addresses` name the ones the draft may have chosen; those of `base` and
`theirs` are known from the orders.
-}
type alias Input =
    { locale : Locale
    , base : Detail
    , draft : Form.State ()
    , theirs : Detail
    , customers : List ( Int, String )
    , addresses : List ( Int, String )
    }


type alias Versions a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


{-| One field as the resolver takes it, and how its winning value goes into the form.
-}
type alias Entry =
    { field : ConflictResolver.Field String
    , write : ConflictResolver.State -> Form.State () -> Form.State ()
    }


{-| Where the order goes. `street` and `postalCode` belong to a new address (id 0).
-}
type alias Place =
    { customer : Int, address : Maybe Int, street : String, postalCode : String }


ids : Ids String
ids =
    Ids.string


{-| The fields, in the order of the form; the resolver shows those that differ.
-}
conflictFields : Input -> List (ConflictResolver.Field String)
conflictFields input =
    List.map .field (entries input)


{-| Whether every field has a winner: only one side changed it, or the person has chosen.
-}
isResolved : Input -> ConflictResolver.State -> Bool
isResolved input conflict =
    case ConflictResolver.resolved ids (conflictFields input) conflict of
        Ok _ ->
            True

        Err _ ->
            False


{-| The draft with every winning value written into it; a field without a winner stays as it is.
The last line sets a field to what it holds: a set value ends the form's own "conflicts" message,
also when the draft wins everywhere.
-}
merge : Input -> ConflictResolver.State -> Form.State ()
merge input conflict =
    List.foldl (\one -> one.write conflict) input.draft (entries input)
        |> (\state -> Form.set fields.instructions (Form.get fields.instructions state) state)


entry : String -> String -> (a -> String) -> Versions a -> (Maybe a -> Form.State () -> Form.State ()) -> Entry
entry key label show versions write =
    { field = ConflictResolver.fieldWith show key label versions
    , write =
        \conflict state ->
            case ConflictResolver.resolvedValue ids show key versions conflict of
                Just winner ->
                    if winner == versions.yours then
                        -- the draft holds it already, with what was typed
                        state

                    else
                        write winner state

                Nothing ->
                    state
    }


entries : Input -> List Entry
entries input =
    let
        locale =
            input.locale

        base =
            formOf input.base

        theirs =
            formOf input.theirs

        optional key label show field =
            entry key
                label
                show
                { base = Form.get field base, yours = Form.get field input.draft, theirs = Form.get field theirs }
                (Form.set field)

        text key label field =
            entry key
                label
                identity
                { base = Just (Form.get field base), yours = Just (Form.get field input.draft), theirs = Just (Form.get field theirs) }
                (Maybe.withDefault "" >> Form.set field)

        flag key label field =
            entry key
                label
                (yesNo locale)
                { base = Just (Form.get field base), yours = Just (Form.get field input.draft), theirs = Just (Form.get field theirs) }
                (Maybe.withDefault False >> Form.set field)
    in
    [ entry "place"
        (Words.addressSection locale)
        (placeText (named input.customers .customerId .customer input) (named input.addresses (.address >> .id) (.address >> addressText) input))
        { base = placeOf base, yours = placeOf input.draft, theirs = placeOf theirs }
        setPlace
    , text "recipientName" (Words.recipientName locale) fields.recipientName
    , text "recipientPhone" (Words.recipientPhone locale) fields.recipientPhone
    , optional "language" (Words.language locale) (Words.languageName locale) fields.language
    , optional "service" (Words.serviceLabel locale) (Words.serviceName locale) fields.service
    , optional "dueOn" (Words.dueOn locale) (Format.date locale) fields.dueOn
    , optional "windowFrom" (OrderWords.windowFrom locale) TimePicker.toString fields.windowFrom
    , optional "windowTo" (OrderWords.windowTo locale) TimePicker.toString fields.windowTo
    , optional "priority" (Words.priority locale) (Copy.priority locale) fields.priority
    , optional "weight" (Words.weight locale) (Format.decimalUpTo locale 3) fields.weight
    , optional "volume" (Words.volume locale) (Format.decimalUpTo locale 3) fields.volume
    , optional "parcels" (Words.parcels locale) (Format.decimalUpTo locale 3) fields.parcels
    , optional "price" (Words.price locale) (Money.toString locale) fields.price
    , optional "cod" (Words.cod locale) (Money.toString locale) fields.cod
    , flag "cooled" (Words.cooled locale) fields.cooled
    , flag "tailLift" (Words.tailLift locale) fields.tailLift
    , flag "pod" (Words.pod locale) fields.pod
    , flag "codeRequired" (Words.codeRequired locale) fields.codeRequired
    , text "reference" (Words.reference locale) fields.reference
    , text "instructions" (Words.instructions locale) fields.instructions
    ]


{-| A form that holds an order, as the page fills it.
-}
formOf : Detail -> Form.State ()
formOf detail =
    let
        day =
            Date.fromIso detail.dueOn |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))
    in
    Form.init Declaration.form |> Declaration.fill (Declaration.valuesOf detail day)


yesNo : Locale -> Bool -> String
yesNo locale flag =
    if flag then
        OrderWords.yes locale

    else
        OrderWords.no locale


placeOf : Form.State () -> Maybe Place
placeOf state =
    let
        address =
            Form.get fields.address state

        typed field =
            if address == Just 0 then
                Form.get field state

            else
                ""
    in
    Form.get fields.customer state
        |> Maybe.map (\customer -> { customer = customer, address = address, street = typed fields.street, postalCode = typed fields.postalCode })


setPlace : Maybe Place -> Form.State () -> Form.State ()
setPlace place state =
    state
        |> Form.set fields.customer (Maybe.map .customer place)
        |> Form.set fields.address (Maybe.andThen .address place)
        |> Form.set fields.street (Maybe.map .street place |> Maybe.withDefault "")
        |> Form.set fields.postalCode (Maybe.map .postalCode place |> Maybe.withDefault "")


placeText : Dict Int String -> Dict Int String -> Place -> String
placeText customers addresses place =
    let
        name known id =
            Dict.get id known |> Maybe.withDefault ("#" ++ String.fromInt id)

        address =
            case place.address of
                Just 0 ->
                    String.trim (place.street ++ " " ++ place.postalCode)

                Just id ->
                    name addresses id

                Nothing ->
                    ""
    in
    List.filter (\part -> part /= "") [ name customers place.customer, address ] |> String.join ", "


{-| The names by id; what an order says wins over a list, so the same id reads the same everywhere.
-}
named : List ( Int, String ) -> (Detail -> Int) -> (Detail -> String) -> Input -> Dict Int String
named known id text input =
    Dict.fromList (known ++ [ ( id input.theirs, text input.theirs ), ( id input.base, text input.base ) ])


addressText : { a | street : String, postalCode : String, city : String } -> String
addressText a =
    a.street ++ ", " ++ a.postalCode ++ " " ++ a.city


{-| The address of an order that is not one of the customer's sites, for the list to choose from.
-}
ownAddress : Detail -> Maybe AddressRow
ownAddress detail =
    let
        a =
            detail.address
    in
    if a.kind == "site" then
        Nothing

    else
        Just { id = a.id, kind = a.kind, label = a.label, street = a.street, postalCode = a.postalCode, city = a.city }
