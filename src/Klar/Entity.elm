module Klar.Entity exposing
    ( Entity, Meta, metaDecoder, decoder, id, version, isArchived
    , Field, text, optionalText, int, float, bool, money, date, choice
    , label, required, minLength, maxLength, readOnly, detailOnly, sortable, searchable, filterable
    , decode, encodeField, encodeInput, encodeVersionedInput, column
    , FieldContract, contract, encodeContract
    )

{-| Composable entity envelopes (`{ meta, fields }`) and single-source-of-truth field
descriptors that derive JSON decoders, write-input encoders, `Klar.Table` columns and
Go-to-Elm contract metadata without a code generator.

Use when: an application models domain entities backed by `klar-go`'s `klar.Entity[T]`
and `klar.Resource[T]` so each field is described once in Elm and verified against Go.
Do not use when: a screen renders an ad-hoc view model that does not map to a backend entity.

    import Json.Decode as Decode
    import Klar.Entity as Entity exposing (Entity, Field)
    import Klar.Locale as Locale

    type alias CustomerFields =
        { name : String
        , postalCode : String
        }

    nameField : Field CustomerFields String
    nameField =
        Entity.text "name" .name
            |> Entity.label { en = "Name", nb = "Navn" }
            |> Entity.required
            |> Entity.maxLength 120
            |> Entity.sortable
            |> Entity.searchable

    postalCodeField : Field CustomerFields String
    postalCodeField =
        Entity.text "postalCode" .postalCode
            |> Entity.label { en = "Postal code", nb = "Postnummer" }
            |> Entity.maxLength 12

    customerDecoder : Decode.Decoder (Entity CustomerFields)
    customerDecoder =
        Decode.succeed CustomerFields
            |> Entity.decode nameField
            |> Entity.decode postalCodeField
            |> Entity.decoder

    customerColumns : Locale.Locale -> List (Table.Column (Entity CustomerFields) msg)
    customerColumns locale =
        [ Entity.column locale nameField
        , Entity.column locale postalCodeField
        ]


# Entity envelope

@docs Entity, Meta, metaDecoder, decoder, id, version, isArchived


# Field definitions

@docs Field, text, optionalText, int, float, bool, money, date, choice


# Field modifiers

@docs label, required, minLength, maxLength, readOnly, detailOnly, sortable, searchable, filterable


# Projections (decode, encode and table columns)

@docs decode, encodeField, encodeInput, encodeVersionedInput, column


# Go-to-Elm contract verification

@docs FieldContract, contract, encodeContract

-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Table as Table



-- ENTITY ENVELOPE


{-| Standard metadata managed by `klar-go` traits (`Identity`, `Versioned`, `Tenant`,
`Owned`, `Timestamps`, `Archivable`). Present under `"meta"` on every `Entity`.
-}
type alias Meta =
    { id : Int
    , version : Int
    , tenantId : Maybe Int
    , ownerId : Maybe Int
    , position : Maybe Int
    , status : Maybe String
    , createdAt : Maybe String
    , createdBy : Maybe String
    , updatedAt : Maybe String
    , updatedBy : Maybe String
    , archivedAt : Maybe String
    , archivedBy : Maybe String
    }


{-| Generic entity envelope combining server-managed `Meta` with domain `fields`.
Matches `klar.Entity[T]` (`{ "meta": ..., "fields": ... }`) in `klar-go`.
-}
type alias Entity a =
    { meta : Meta
    , fields : a
    }


{-| Decodes the `"meta"` object emitted by `klar-go`. Optional trait fields default to
`Nothing` (and `version` defaults to `1`) when a resource does not enable those traits.
-}
metaDecoder : Decoder Meta
metaDecoder =
    Decode.succeed Meta
        |> andMap (Decode.field "id" Decode.int)
        |> andMap (Decode.oneOf [ Decode.field "version" Decode.int, Decode.succeed 1 ])
        |> andMap (optionalIntField "tenantId")
        |> andMap (optionalIntField "ownerId")
        |> andMap (optionalIntField "position")
        |> andMap (optionalStringField "status")
        |> andMap (optionalStringField "createdAt")
        |> andMap (optionalStringField "createdBy")
        |> andMap (optionalStringField "updatedAt")
        |> andMap (optionalStringField "updatedBy")
        |> andMap (optionalStringField "archivedAt")
        |> andMap (optionalStringField "archivedBy")


{-| Decodes an `Entity a` envelope from `{ "meta": ..., "fields": ... }`.
-}
decoder : Decoder a -> Decoder (Entity a)
decoder fieldsDecoder =
    Decode.map2 Entity
        (Decode.field "meta" metaDecoder)
        (Decode.field "fields" fieldsDecoder)


{-| The entity's numeric id from `meta.id`.
-}
id : Entity a -> Int
id entity =
    entity.meta.id


{-| The entity's optimistic concurrency version from `meta.version`.
-}
version : Entity a -> Int
version entity =
    entity.meta.version


{-| `True` when the entity carries a non-empty `archivedAt` timestamp.
-}
isArchived : Entity a -> Bool
isArchived entity =
    case entity.meta.archivedAt of
        Just ts ->
            not (String.isEmpty ts)

        Nothing ->
            False



-- FIELD DEFINITIONS


{-| Single description of one domain field on `record` with typed value `value`.
Holds no component state; define fields as module-level constants and project them
into decoders, encoders, table columns and contract descriptors.
-}
type Field record value
    = Field
        { name : String
        , fieldType : String
        , label : { en : String, nb : String }
        , required : Bool
        , minLength : Maybe Int
        , maxLength : Maybe Int
        , readOnly : Bool
        , detailOnly : Bool
        , sortable : Bool
        , searchable : Bool
        , filterable : Bool
        , enum : List String
        , get : record -> value
        , fieldDecoder : Decoder value
        , valueEncoder : value -> Encode.Value
        , columnKind : (Entity record -> value) -> ColumnKind record value
        }


type ColumnKind record value
    = ColText (Entity record -> String)
    | ColInt (Entity record -> Int)
    | ColFloat (Entity record -> Float)
    | ColMoney (Entity record -> Money)
    | ColDate (Entity record -> Date)
    | ColBool (Entity record -> Bool)


makeField :
    { name : String
    , fieldType : String
    , enum : List String
    , get : record -> value
    , fieldDecoder : Decoder value
    , valueEncoder : value -> Encode.Value
    , columnKind : (Entity record -> value) -> ColumnKind record value
    }
    -> Field record value
makeField spec =
    Field
        { name = spec.name
        , fieldType = spec.fieldType
        , label = { en = spec.name, nb = spec.name }
        , required = False
        , minLength = Nothing
        , maxLength = Nothing
        , readOnly = False
        , detailOnly = False
        , sortable = False
        , searchable = False
        , filterable = False
        , enum = spec.enum
        , get = spec.get
        , fieldDecoder = spec.fieldDecoder
        , valueEncoder = spec.valueEncoder
        , columnKind = spec.columnKind
        }


{-| A plain string field (`"string"` in contract JSON).
-}
text : String -> (record -> String) -> Field record String
text name getter =
    makeField
        { name = name
        , fieldType = "string"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name (Decode.oneOf [ Decode.string, Decode.null "" ])
        , valueEncoder = Encode.string
        , columnKind = ColText
        }


{-| An optional string field that decodes `null` or missing keys as `Nothing`.
-}
optionalText : String -> (record -> Maybe String) -> Field record (Maybe String)
optionalText name getter =
    makeField
        { name = name
        , fieldType = "string"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.oneOf [ Decode.field name (Decode.nullable Decode.string), Decode.succeed Nothing ]
        , valueEncoder = Maybe.map Encode.string >> Maybe.withDefault Encode.null
        , columnKind = \fn -> ColText (fn >> Maybe.withDefault "")
        }


{-| A whole-number field (`"int"` in contract JSON).
-}
int : String -> (record -> Int) -> Field record Int
int name getter =
    makeField
        { name = name
        , fieldType = "int"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name Decode.int
        , valueEncoder = Encode.int
        , columnKind = ColInt
        }


{-| A floating-point number field (`"float"` in contract JSON).
-}
float : String -> (record -> Float) -> Field record Float
float name getter =
    makeField
        { name = name
        , fieldType = "float"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name Decode.float
        , valueEncoder = Encode.float
        , columnKind = ColFloat
        }


{-| A boolean field (`"bool"` in contract JSON).
-}
bool : String -> (record -> Bool) -> Field record Bool
bool name getter =
    makeField
        { name = name
        , fieldType = "bool"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name Decode.bool
        , valueEncoder = Encode.bool
        , columnKind = ColBool
        }


{-| An exact money field matching `klar.Money` (`{ "amount": <minor>, "currency": "NOK" }`).
-}
money : String -> (record -> Money) -> Field record Money
money name getter =
    makeField
        { name = name
        , fieldType = "money"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name moneyDecoder
        , valueEncoder = encodeMoney
        , columnKind = ColMoney
        }


{-| A calendar date field encoded as ISO 8601 `"YYYY-MM-DD"`.
-}
date : String -> (record -> Date) -> Field record Date
date name getter =
    makeField
        { name = name
        , fieldType = "date"
        , enum = []
        , get = getter
        , fieldDecoder = Decode.field name dateDecoder
        , valueEncoder = Date.toIso >> Encode.string
        , columnKind = ColDate
        }


{-| A constrained string enum field whose allowed values are recorded in the contract.
-}
choice : String -> List String -> (record -> String) -> Field record String
choice name allowed getter =
    makeField
        { name = name
        , fieldType = "choice"
        , enum = allowed
        , get = getter
        , fieldDecoder = Decode.field name Decode.string
        , valueEncoder = Encode.string
        , columnKind = ColText
        }



-- FIELD MODIFIERS


{-| Sets the bilingual user-facing label shown in table headers and forms.
-}
label : { en : String, nb : String } -> Field record value -> Field record value
label textPair (Field f) =
    Field { f | label = textPair }


{-| Marks the field as required.
-}
required : Field record value -> Field record value
required (Field f) =
    Field { f | required = True }


{-| Records a minimum character length constraint in the field contract.
-}
minLength : Int -> Field record value -> Field record value
minLength n (Field f) =
    Field { f | minLength = Just n }


{-| Records a maximum character length constraint in the field contract.
-}
maxLength : Int -> Field record value -> Field record value
maxLength n (Field f) =
    Field { f | maxLength = Just n }


{-| Marks the field as server-computed / read-only so `encodeField` omits it from
`Input` payloads.
-}
readOnly : Field record value -> Field record value
readOnly (Field f) =
    Field { f | readOnly = True }


{-| Marks the field as present only on `Detail` responses (not in list `Row` responses).
When a single Elm decoder is shared between list (`Row`) and detail (`Detail`) endpoints,
define `detailOnly` text fields with `optionalText` so list rows where the key is omitted
decode as `Nothing`.
-}
detailOnly : Field record value -> Field record value
detailOnly (Field f) =
    Field { f | detailOnly = True }


{-| Marks the field as sortable in tables and server list queries.
-}
sortable : Field record value -> Field record value
sortable (Field f) =
    Field { f | sortable = True }


{-| Marks the field as included in full-text / keyword search.
-}
searchable : Field record value -> Field record value
searchable (Field f) =
    Field { f | searchable = True }


{-| Marks the field as filterable in server list queries.
-}
filterable : Field record value -> Field record value
filterable (Field f) =
    Field { f | filterable = True }



-- PROJECTIONS


{-| Decodes the field from a JSON object and feeds its value into a pipeline decoder.
For `optionalText` fields, a missing JSON key succeeds with `Nothing`.
-}
decode : Field record value -> Decoder (value -> b) -> Decoder b
decode (Field f) acc =
    andMap f.fieldDecoder acc


{-| Encodes one field as a `( name, value )` pair for a write request, returning
`Nothing` when the field is marked `readOnly`.
-}
encodeField : Field record value -> record -> Maybe ( String, Encode.Value )
encodeField (Field f) rec =
    if f.readOnly then
        Nothing

    else
        Just ( f.name, f.valueEncoder (f.get rec) )


{-| Builds a JSON object `Input` payload from a list of `encodeField` projections,
automatically skipping any `readOnly` fields.
-}
encodeInput : List (record -> Maybe ( String, Encode.Value )) -> record -> Encode.Value
encodeInput encoders rec =
    encoders
        |> List.filterMap (\fn -> fn rec)
        |> Encode.object


{-| Like `encodeInput`, and adds `"version": version` for optimistic concurrency
updates against a `Versioned` `klar-go` resource.
-}
encodeVersionedInput : Int -> List (record -> Maybe ( String, Encode.Value )) -> record -> Encode.Value
encodeVersionedInput ver encoders rec =
    let
        pairs =
            List.filterMap (\fn -> fn rec) encoders
    in
    Encode.object (( "version", Encode.int ver ) :: pairs)


{-| Derives a typed `Klar.Table.Column` for an `Entity record` from a single field
definition, with translated label, type-aware formatting and `Table.unsortable` when
the field is not marked `sortable`.
-}
column : Locale -> Field record value -> Table.Column (Entity record) msg
column locale (Field f) =
    let
        colId =
            Table.columnId f.name

        heading =
            Locale.pick locale f.label

        attrs =
            if f.sortable then
                []

            else
                [ Table.unsortable ]

        getter entity =
            f.get entity.fields
    in
    case f.columnKind getter of
        ColText toStr ->
            Table.text colId heading toStr attrs

        ColInt toInt ->
            Table.int colId heading toInt attrs

        ColFloat toFloat ->
            Table.float colId heading 2 toFloat attrs

        ColMoney toMoney ->
            Table.money colId heading toMoney attrs

        ColDate toDate ->
            Table.date colId heading toDate attrs

        ColBool toBool ->
            Table.text colId
                heading
                (\entity ->
                    if toBool entity then
                        Locale.pick locale { en = "Yes", nb = "Ja" }

                    else
                        Locale.pick locale { en = "No", nb = "Nei" }
                )
                attrs



-- CONTRACT VERIFICATION


{-| Machine-readable metadata for one field, matching `klar-go`'s `ResourceSpec.Contract()`
so automated tests catch Go-to-Elm drift without a code generator.
-}
type alias FieldContract =
    { name : String
    , fieldType : String
    , required : Bool
    , readOnly : Bool
    , detailOnly : Bool
    , sortable : Bool
    , searchable : Bool
    , filterable : Bool
    , minLength : Maybe Int
    , maxLength : Maybe Int
    , enum : List String
    }


{-| Extracts the `FieldContract` from a field definition.
-}
contract : Field record value -> FieldContract
contract (Field f) =
    { name = f.name
    , fieldType = f.fieldType
    , required = f.required
    , readOnly = f.readOnly
    , detailOnly = f.detailOnly
    , sortable = f.sortable
    , searchable = f.searchable
    , filterable = f.filterable
    , minLength = f.minLength
    , maxLength = f.maxLength
    , enum = f.enum
    }


{-| Encodes an entity name and its field contracts into JSON for comparison with
`klar-go`'s `ResourceSpec.Contract()`.
-}
encodeContract : String -> List FieldContract -> Encode.Value
encodeContract resourceName fieldContracts =
    Encode.object
        [ ( "name", Encode.string resourceName )
        , ( "fields", Encode.list encodeFieldContract fieldContracts )
        ]


encodeFieldContract : FieldContract -> Encode.Value
encodeFieldContract fc =
    Encode.object
        [ ( "name", Encode.string fc.name )
        , ( "type", Encode.string fc.fieldType )
        , ( "required", Encode.bool fc.required )
        , ( "readOnly", Encode.bool fc.readOnly )
        , ( "detailOnly", Encode.bool fc.detailOnly )
        , ( "sortable", Encode.bool fc.sortable )
        , ( "searchable", Encode.bool fc.searchable )
        , ( "filterable", Encode.bool fc.filterable )
        , ( "minLength"
          , case fc.minLength of
                Just n ->
                    Encode.int n

                Nothing ->
                    Encode.null
          )
        , ( "maxLength"
          , case fc.maxLength of
                Just n ->
                    Encode.int n

                Nothing ->
                    Encode.null
          )
        , ( "enum", Encode.list Encode.string fc.enum )
        ]



-- INTERNAL DECODER HELPERS


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


optionalIntField : String -> Decoder (Maybe Int)
optionalIntField name =
    Decode.oneOf
        [ Decode.field name (Decode.nullable Decode.int)
        , Decode.succeed Nothing
        ]


optionalStringField : String -> Decoder (Maybe String)
optionalStringField name =
    Decode.oneOf
        [ Decode.field name (Decode.nullable Decode.string)
        , Decode.succeed Nothing
        ]


moneyDecoder : Decoder Money
moneyDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "currency" Decode.string)
        (Decode.field "amount" Decode.int)
        |> Decode.andThen
            (\( code, minor ) ->
                case Money.currency code |> Maybe.andThen (\cur -> Money.fromMinor cur minor) of
                    Just value ->
                        Decode.succeed value

                    Nothing ->
                        Decode.fail ("Invalid money value: " ++ code ++ " " ++ String.fromInt minor)
            )


encodeMoney : Money -> Encode.Value
encodeMoney value =
    Encode.object
        [ ( "amount", Encode.int (Money.toMinor value) )
        , ( "currency", Encode.string (Money.currencyCode (Money.currencyOf value)) )
        ]


dateDecoder : Decoder Date
dateDecoder =
    Decode.string
        |> Decode.andThen
            (\raw ->
                case Date.fromIso raw of
                    Just value ->
                        Decode.succeed value

                    Nothing ->
                        Decode.fail ("Invalid ISO date: " ++ raw)
            )
