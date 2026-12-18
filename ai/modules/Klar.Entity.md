# Klar.Entity

Composable entity envelopes (`{ meta, fields }`) and single-source-of-truth field descriptors that derive JSON decoders, write-input encoders, `Klar.Table` columns and Go-to-Elm contract metadata ...

Import: `import Klar.Entity as Entity` | Group: Fullstack

Types: `Field`, `Meta`, `Entity`, `FieldContract`

## Signatures

```elm
-- Entity envelope
type alias Entity a = { meta : Meta, fields : a }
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
metaDecoder : Json.Decode.Decoder Meta
decoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Entity a)
id : Entity a -> Int
version : Entity a -> Int
isArchived : Entity a -> Bool

-- Field definitions
type Field record value  -- opaque: no constructors are exposed
text : String -> (record -> String) -> Field record String
optionalText : String -> (record -> Maybe String) -> Field record (Maybe String)
int : String -> (record -> Int) -> Field record Int
optionalInt : String -> (record -> Maybe Int) -> Field record (Maybe Int)
float : String -> (record -> Float) -> Field record Float
optionalFloat : String -> (record -> Maybe Float) -> Field record (Maybe Float)
bool : String -> (record -> Bool) -> Field record Bool
optionalBool : String -> (record -> Maybe Bool) -> Field record (Maybe Bool)
money : String -> (record -> Money.Money) -> Field record Money.Money
optionalMoney : String -> (record -> Maybe Money.Money) -> Field record (Maybe Money.Money)
date : String -> (record -> Date.Date) -> Field record Date.Date
optionalDate : String -> (record -> Maybe Date.Date) -> Field record (Maybe Date.Date)
choice : String -> List String -> (record -> String) -> Field record String
optionalChoice : String -> List String -> (record -> Maybe String) -> Field record (Maybe String)
ref : String -> (record -> Int) -> Field record Int
optionalRef : String -> (record -> Maybe Int) -> Field record (Maybe Int)
email : String -> (record -> String) -> Field record String

-- Field modifiers
label : { en : String, nb : String } -> Field record value -> Field record value
required : Field record value -> Field record value
minLength : Int -> Field record value -> Field record value
maxLength : Int -> Field record value -> Field record value
readOnly : Field record value -> Field record value
detailOnly : Field record value -> Field record value
sortable : Field record value -> Field record value
searchable : Field record value -> Field record value
filterable : Field record value -> Field record value

-- Projections (decode, encode and table columns)
decode : Field record value -> Json.Decode.Decoder (value -> b) -> Json.Decode.Decoder b
encodeField : Field record value -> record -> Maybe ( String, Json.Encode.Value )
encodeInput : List (record -> Maybe ( String, Json.Encode.Value )) -> record -> Json.Encode.Value
encodeVersionedInput :
    Int
    -> List (record -> Maybe ( String, Json.Encode.Value ))
    -> record
    -> Json.Encode.Value
column : Locale.Locale -> Field record value -> Table.Column (Entity record) msg
columnWith :
    Locale.Locale
    -> List (Table.ColumnAttribute (Entity record) msg)
    -> Field record value
    -> Table.Column (Entity record) msg

-- Go-to-Elm contract verification
type alias FieldContract =
    { name : String
    , fieldType : String
    , required : Bool
    , email : Bool
    , readOnly : Bool
    , detailOnly : Bool
    , sortable : Bool
    , searchable : Bool
    , filterable : Bool
    , minLength : Maybe Int
    , maxLength : Maybe Int
    , enum : List String
    }
contract : Field record value -> FieldContract
encodeContract : String -> List FieldContract -> Json.Encode.Value
```

## Documentation

Composable entity envelopes (`{ meta, fields }`) and single-source-of-truth field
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

## Entity envelope

### `Entity`

```elm
type alias Entity a = { meta : Meta, fields : a }
```

Generic entity envelope combining server-managed `Meta` with domain `fields`.
Matches `klar.Entity[T]` (`{ "meta": ..., "fields": ... }`) in `klar-go`.

### `Meta`

```elm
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
```

Standard metadata managed by `klar-go` traits (`Identity`, `Versioned`, `Tenant`,
`Owned`, `Timestamps`, `Archivable`). Present under `"meta"` on every `Entity`.

### `metaDecoder`

```elm
metaDecoder : Json.Decode.Decoder Meta
```

Decodes the `"meta"` object emitted by `klar-go`. Optional trait fields default to
`Nothing` (and `version` defaults to `1`) when a resource does not enable those traits.

### `decoder`

```elm
decoder : Json.Decode.Decoder a -> Json.Decode.Decoder (Entity a)
```

Decodes an `Entity a` envelope from `{ "meta": ..., "fields": ... }`.

### `id`

```elm
id : Entity a -> Int
```

The entity's numeric id from `meta.id`.

### `version`

```elm
version : Entity a -> Int
```

The entity's optimistic concurrency version from `meta.version`.

### `isArchived`

```elm
isArchived : Entity a -> Bool
```

`True` when the entity carries a non-empty `archivedAt` timestamp.

## Field definitions

### `Field`

```elm
type Field record value  -- opaque: no constructors are exposed
```

Single description of one domain field on `record` with typed value `value`.
Holds no component state; define fields as module-level constants and project them
into decoders, encoders, table columns and contract descriptors.

### `text`

```elm
text : String -> (record -> String) -> Field record String
```

A plain string field (`"string"` in contract JSON).

### `optionalText`

```elm
optionalText : String -> (record -> Maybe String) -> Field record (Maybe String)
```

An optional string field that decodes `null` or missing keys as `Nothing`.

### `int`

```elm
int : String -> (record -> Int) -> Field record Int
```

A whole-number field (`"int"` in contract JSON).

### `optionalInt`

```elm
optionalInt : String -> (record -> Maybe Int) -> Field record (Maybe Int)
```

An optional whole-number field (`"int"` in contract JSON) decoding `null` or missing keys as `Nothing`.

### `float`

```elm
float : String -> (record -> Float) -> Field record Float
```

A floating-point number field (`"float"` in contract JSON).

### `optionalFloat`

```elm
optionalFloat : String -> (record -> Maybe Float) -> Field record (Maybe Float)
```

An optional floating-point number field (`"float"` in contract JSON) decoding `null` or missing keys as `Nothing`.

### `bool`

```elm
bool : String -> (record -> Bool) -> Field record Bool
```

A boolean field (`"bool"` in contract JSON).

### `optionalBool`

```elm
optionalBool : String -> (record -> Maybe Bool) -> Field record (Maybe Bool)
```

An optional boolean field (`"bool"` in contract JSON) decoding `null` or missing keys as `Nothing`.

### `money`

```elm
money : String -> (record -> Money.Money) -> Field record Money.Money
```

An exact money field matching `klar.Money` (`{ "amount": <minor>, "currency": "NOK" }`).

### `optionalMoney`

```elm
optionalMoney : String -> (record -> Maybe Money.Money) -> Field record (Maybe Money.Money)
```

An optional money field matching `klar.Money`, decoding `null`, missing keys, or a zero
struct `{ "amount": 0, "currency": "" }` as `Nothing`, and encoding `Nothing` as `{ "amount": 0, "currency": "" }`.

### `date`

```elm
date : String -> (record -> Date.Date) -> Field record Date.Date
```

A calendar date field encoded as ISO 8601 `"YYYY-MM-DD"`.

### `optionalDate`

```elm
optionalDate : String -> (record -> Maybe Date.Date) -> Field record (Maybe Date.Date)
```

An optional calendar date field decoding `null`, missing keys, or `""` as `Nothing`,
and encoding `Nothing` as `""`. Uses `Table.maybeDate` when projected into a table column.

### `choice`

```elm
choice : String -> List String -> (record -> String) -> Field record String
```

A constrained string enum field whose allowed values are recorded in the contract.
Decodes `null` as `""`.

### `optionalChoice`

```elm
optionalChoice : String -> List String -> (record -> Maybe String) -> Field record (Maybe String)
```

An optional constrained string enum field decoding `null`, missing keys, or `""` as `Nothing`.

### `ref`

```elm
ref : String -> (record -> Int) -> Field record Int
```

A foreign-key or entity reference id field (`"id"` in contract JSON, matching `klar.ID[T]`).

### `optionalRef`

```elm
optionalRef : String -> (record -> Maybe Int) -> Field record (Maybe Int)
```

An optional foreign-key or entity reference id field (`"id"` in contract JSON, matching `*klar.ID[T]`).

### `email`

```elm
email : String -> (record -> String) -> Field record String
```

An email address string field (`"string"` with `email = True` in the field contract,
matching Go `klar:",email"` tags).

## Field modifiers

### `label`

```elm
label : { en : String, nb : String } -> Field record value -> Field record value
```

Sets the bilingual user-facing label shown in table headers and forms.

### `required`

```elm
required : Field record value -> Field record value
```

Marks the field as required.

### `minLength`

```elm
minLength : Int -> Field record value -> Field record value
```

Records a minimum character length constraint in the field contract.

### `maxLength`

```elm
maxLength : Int -> Field record value -> Field record value
```

Records a maximum character length constraint in the field contract.

### `readOnly`

```elm
readOnly : Field record value -> Field record value
```

Marks the field as server-computed / read-only so `encodeField` omits it from
`Input` payloads.

### `detailOnly`

```elm
detailOnly : Field record value -> Field record value
```

Marks the field as present only on `Detail` responses (not in list `Row` responses).
When a single Elm decoder is shared between list (`Row`) and detail (`Detail`) endpoints,
define `detailOnly` text fields with `optionalText` so list rows where the key is omitted
decode as `Nothing`.

### `sortable`

```elm
sortable : Field record value -> Field record value
```

Marks the field as sortable in tables and server list queries.

### `searchable`

```elm
searchable : Field record value -> Field record value
```

Marks the field as included in full-text / keyword search.

### `filterable`

```elm
filterable : Field record value -> Field record value
```

Marks the field as filterable in server list queries.

## Projections (decode, encode and table columns)

### `decode`

```elm
decode : Field record value -> Json.Decode.Decoder (value -> b) -> Json.Decode.Decoder b
```

Decodes the field from a JSON object and feeds its value into a pipeline decoder.
For `optionalText` fields, a missing JSON key succeeds with `Nothing`.

### `encodeField`

```elm
encodeField : Field record value -> record -> Maybe ( String, Json.Encode.Value )
```

Encodes one field as a `( name, value )` pair for a write request, returning
`Nothing` when the field is marked `readOnly`.

### `encodeInput`

```elm
encodeInput : List (record -> Maybe ( String, Json.Encode.Value )) -> record -> Json.Encode.Value
```

Builds a JSON object `Input` payload from a list of `encodeField` projections,
automatically skipping any `readOnly` fields.

### `encodeVersionedInput`

```elm
encodeVersionedInput :
    Int
    -> List (record -> Maybe ( String, Json.Encode.Value ))
    -> record
    -> Json.Encode.Value
```

Like `encodeInput`, and adds `"version": version` for optimistic concurrency
updates against a `Versioned` `klar-go` resource.

### `column`

```elm
column : Locale.Locale -> Field record value -> Table.Column (Entity record) msg
```

Derives a typed `Klar.Table.Column` for an `Entity record` from a single field
definition, with translated label, type-aware formatting and `Table.unsortable` when
the field is not marked `sortable`.

### `columnWith`

```elm
columnWith :
    Locale.Locale
    -> List (Table.ColumnAttribute (Entity record) msg)
    -> Field record value
    -> Table.Column (Entity record) msg
```

Like `column`, and appends extra `Klar.Table.ColumnAttribute` values (for example
`Table.width` or `Table.filterText`) after the field's default attributes.

## Go-to-Elm contract verification

### `FieldContract`

```elm
type alias FieldContract =
    { name : String
    , fieldType : String
    , required : Bool
    , email : Bool
    , readOnly : Bool
    , detailOnly : Bool
    , sortable : Bool
    , searchable : Bool
    , filterable : Bool
    , minLength : Maybe Int
    , maxLength : Maybe Int
    , enum : List String
    }
```

Machine-readable metadata for one field, matching `klar-go`'s `ResourceSpec.Contract()`
so automated tests catch Go-to-Elm drift without a code generator.

### `contract`

```elm
contract : Field record value -> FieldContract
```

Extracts the `FieldContract` from a field definition.

### `encodeContract`

```elm
encodeContract : String -> List FieldContract -> Json.Encode.Value
```

Encodes an entity name and its field contracts into JSON for comparison with
`klar-go`'s `ResourceSpec.Contract()`.
