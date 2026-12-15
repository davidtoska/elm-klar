module Api.TenantNew exposing (Created, NewTenant, Plan, PlanPrice, createdDecoder, encode, plansDecoder, slugDecoder)

{-| The new-tenant wizard's three calls: the plans with their prices (`GET /api/plans`), the slug
check (`GET /api/tenants/slug-available`) and the create (`POST /api/tenants`).
-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode


type alias PlanPrice =
    { currency : String
    , monthlyMinor : Int
    , seatMinor : Int
    }


type alias Plan =
    { key : String
    , name : String
    , prices : List PlanPrice
    }


plansDecoder : Decoder (List Plan)
plansDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map3 Plan
                (Decode.field "key" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "prices"
                    (Decode.list
                        (Decode.map3 PlanPrice
                            (Decode.field "currency" Decode.string)
                            (Decode.field "monthlyMinor" Decode.int)
                            (Decode.field "seatMinor" Decode.int)
                        )
                    )
                )
            )
        )


{-| Free or taken, and a short name that is free.
-}
slugDecoder : Decoder { available : Bool, suggestion : String }
slugDecoder =
    Decode.map2 (\available suggestion -> { available = available, suggestion = suggestion })
        (Decode.field "available" Decode.bool)
        (Decode.field "suggestion" Decode.string)


type alias Created =
    { id : Int
    , slug : String
    , name : String
    , acceptLink : String
    }


createdDecoder : Decoder Created
createdDecoder =
    Decode.map4 Created
        (Decode.field "id" Decode.int)
        (Decode.field "slug" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "acceptLink" Decode.string)


type alias NewTenant =
    { name : String
    , slug : String
    , country : String
    , orgNumber : Maybe String
    , vatId : Maybe String
    , addressLine : String
    , postalCode : String
    , city : String
    , industry : Maybe String
    , currency : String
    , planKey : String
    , interval : String
    , seats : Int
    , trialDays : Int
    , ownerName : String
    , ownerEmail : String
    }


encode : NewTenant -> Encode.Value
encode t =
    Encode.object
        [ ( "name", Encode.string t.name )
        , ( "slug", Encode.string t.slug )
        , ( "country", Encode.string t.country )
        , ( "orgNumber", Encode.string (Maybe.withDefault "" t.orgNumber) )
        , ( "vatId", Encode.string (Maybe.withDefault "" t.vatId) )
        , ( "addressLine", Encode.string t.addressLine )
        , ( "postalCode", Encode.string t.postalCode )
        , ( "city", Encode.string t.city )
        , ( "industry", Encode.string (Maybe.withDefault "" t.industry) )
        , ( "currency", Encode.string t.currency )
        , ( "planKey", Encode.string t.planKey )
        , ( "interval", Encode.string t.interval )
        , ( "seats", Encode.int t.seats )
        , ( "trialDays", Encode.int t.trialDays )
        , ( "ownerName", Encode.string t.ownerName )
        , ( "ownerEmail", Encode.string t.ownerEmail )
        , ( "tags", Encode.list Encode.string [] )
        ]
