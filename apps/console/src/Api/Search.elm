module Api.Search exposing (Answer, Hit, decoder, hitHref, request)

{-| `GET /api/search?q=`: the exact "Go to" hits first, then at most eight per kind where a word starts with the text,
only what the caller may read. The palette and the Search page both ask through here.
-}

import Api
import Json.Decode as Decode exposing (Decoder)
import Klar.Locale exposing (Locale)
import Route
import Url


type alias Hit =
    { kind : String
    , id : Int
    , tenantId : Int
    , label : String
    , description : String
    , exact : Bool
    }


{-| `more` holds the kinds with more hits than the ones in the answer.
-}
type alias Answer =
    { hits : List Hit
    , more : List String
    }


decoder : Decoder Answer
decoder =
    Decode.map2 Answer (Decode.field "items" hits) (Decode.field "more" (Decode.list Decode.string))


hits : Decoder (List Hit)
hits =
    Decode.list
        (Decode.map6 Hit
            (Decode.field "kind" Decode.string)
            (Decode.field "id" Decode.int)
            (Decode.field "tenantId" Decode.int)
            (Decode.field "label" Decode.string)
            (Decode.field "description" Decode.string)
            (Decode.field "exact" Decode.bool)
        )


{-| Where a hit opens: an organisation, or a member inside its organisation.
-}
hitHref : Hit -> String
hitHref hit =
    case hit.kind of
        "member" ->
            Route.href (Route.TenantMember hit.tenantId hit.id)

        "apiKey" ->
            Route.href (Route.TenantApiKeys hit.tenantId)

        "delivery" ->
            Route.href (Route.Delivery hit.label)

        "tenantDelivery" ->
            Route.href (Route.TenantDelivery hit.tenantId hit.label)

        "webhookEndpoint" ->
            Route.href (Route.TenantEndpoint hit.tenantId hit.id)

        "invoice" ->
            Route.href (Route.Invoice hit.id)

        "tenantInvoice" ->
            Route.href (Route.TenantInvoice hit.tenantId hit.id)

        "apiRequest" ->
            Route.href (Route.TenantApiRequests hit.tenantId) ++ "?search=" ++ Url.percentEncode hit.label

        _ ->
            Route.href (Route.Tenant hit.id)


request : Locale -> String -> (Result Api.Failure Answer -> msg) -> Cmd msg
request locale text toMsg =
    Api.request
        { locale = locale
        , method = "GET"
        , path = "/api/search?q=" ++ Url.percentEncode text
        , key = ""
        , body = Nothing
        , decoder = decoder
        , toMsg = toMsg
        }
