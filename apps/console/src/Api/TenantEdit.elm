module Api.TenantEdit exposing (Editable, decoder, encode, fieldValue)

{-| The editable part of a tenant (`GET` and `PUT /api/tenants/{id}`), with the `version` the
save sends back (COMMON 1.10).
-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


type alias Editable =
    { id : Int
    , version : Int
    , name : String
    , billingEmail : String
    , country : String
    , orgNumber : String
    , vatId : String
    , addressLine : String
    , postalCode : String
    , city : String
    , timezone : String
    , tags : List String
    , theme : Maybe String
    }


decoder : Decoder Editable
decoder =
    Decode.map8
        (\id version name billingEmail country orgNumber vatId addressLine ->
            { id = id
            , version = version
            , name = name
            , billingEmail = billingEmail
            , country = country
            , orgNumber = orgNumber
            , vatId = vatId
            , addressLine = addressLine
            , postalCode = ""
            , city = ""
            , timezone = ""
            , tags = []
            , theme = Nothing
            }
        )
        (Decode.field "id" Decode.int)
        (Decode.field "version" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "billingEmail" Decode.string)
        (Decode.field "country" Decode.string)
        (Decode.field "orgNumber" Decode.string)
        (Decode.field "vatId" Decode.string)
        (Decode.field "addressLine" Decode.string)
        |> Decode.andThen
            (\e ->
                Decode.map5
                    (\postal city zone tags theme -> { e | postalCode = postal, city = city, timezone = zone, tags = tags, theme = theme })
                    (Decode.field "postalCode" Decode.string)
                    (Decode.field "city" Decode.string)
                    (Decode.field "timezone" Decode.string)
                    (Decode.field "tags" (Decode.list Decode.string))
                    (Decode.field "theme" (Decode.nullable Decode.string))
            )


encode : Editable -> Encode.Value
encode e =
    Encode.object
        [ ( "version", Encode.int e.version )
        , ( "name", Encode.string e.name )
        , ( "billingEmail", Encode.string e.billingEmail )
        , ( "country", Encode.string e.country )
        , ( "orgNumber", Encode.string e.orgNumber )
        , ( "vatId", Encode.string e.vatId )
        , ( "addressLine", Encode.string e.addressLine )
        , ( "postalCode", Encode.string e.postalCode )
        , ( "city", Encode.string e.city )
        , ( "timezone", Encode.string e.timezone )
        , ( "tags", Encode.list Encode.string e.tags )
        , ( "theme", e.theme |> Maybe.map Encode.string |> Maybe.withDefault Encode.null )
        ]


{-| One field as text, by its JSON name: what the conflict view compares.
-}
fieldValue : String -> Editable -> String
fieldValue key e =
    case key of
        "name" ->
            e.name

        "billingEmail" ->
            e.billingEmail

        "country" ->
            e.country

        "orgNumber" ->
            e.orgNumber

        "vatId" ->
            e.vatId

        "addressLine" ->
            e.addressLine

        "postalCode" ->
            e.postalCode

        "city" ->
            e.city

        "timezone" ->
            e.timezone

        "tags" ->
            String.join ", " e.tags

        "theme" ->
            Maybe.withDefault "" e.theme

        _ ->
            ""
