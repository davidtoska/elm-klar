module Page.AccountMeta exposing
    ( Header
    , Meta
    , VatCode
    , headerName
    , metaDecoder
    , vatName
    )

{-| What the account form needs from the server: the VAT codes and the header accounts (the
possible parents), read from `GET /api/meta`.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Locale as Locale


type alias VatCode =
    { code : String
    , name : String
    , nameNb : String
    }


type alias Header =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    , kind : String
    , parentId : Maybe Int
    }


type alias Meta =
    { vatCodes : List VatCode
    , headers : List Header
    }


metaDecoder : Decoder Meta
metaDecoder =
    let
        vat =
            Decode.map3 VatCode
                (Decode.field "code" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "nameNb" Decode.string)

        chartRow =
            Decode.map2 Tuple.pair
                (Decode.field "postable" Decode.bool)
                (Decode.map6 Header
                    (Decode.field "id" Decode.int)
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                    (Decode.field "kind" Decode.string)
                    (Decode.field "parentId" (Decode.nullable Decode.int))
                )
    in
    Decode.map2 Meta
        (Decode.field "vatCodes" (Decode.list vat))
        (Decode.field "chart" (Decode.list chartRow)
            |> Decode.map (List.filterMap (\( postable, header ) -> ifHeader postable header))
        )


ifHeader : Bool -> Header -> Maybe Header
ifHeader postable header =
    if postable then
        Nothing

    else
        Just header


headerName : Locale.Locale -> Header -> String
headerName locale h =
    Locale.pick locale
        { nb =
            if String.isEmpty h.nameNb then
                h.name

            else
                h.nameNb
        , en = h.name
        }


vatName : Locale.Locale -> VatCode -> String
vatName locale v =
    Locale.pick locale
        { nb =
            if String.isEmpty v.nameNb then
                v.name

            else
                v.nameNb
        , en = v.name
        }
