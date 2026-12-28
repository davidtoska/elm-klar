module Api.Organization exposing (Organization, Site, addSite, decoder, fetch, save, saveSite, siteDecoder, sites)

{-| The organisation (N19b): `GET` and `PUT api/org`, the sites, `POST api/sites` and
`PATCH api/sites/<id>`.
-}

import Api
import Api.People exposing (Hour)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Remote exposing (Problem)
import Url.Builder as Builder


type alias Organization =
    { hours : List Hour, speedy : Bool, version : Int }


type alias Site =
    { id : String, name : String, city : String, zone : String, country : String, address : String, version : Int }


decoder : Decoder Organization
decoder =
    Decode.map3 Organization
        (Decode.field "workingHours"
            (Decode.list (Decode.map3 Hour (Decode.field "weekday" Decode.int) (Decode.field "from" Decode.string) (Decode.field "to" Decode.string)))
        )
        (Decode.field "speedyMeetings" Decode.bool)
        (Decode.field "version" Decode.int)


siteDecoder : Decoder Site
siteDecoder =
    Decode.map7 Site
        (Decode.field "id" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "city" Decode.string)
        (Decode.field "zone" Decode.string)
        (Decode.field "country" Decode.string)
        (Decode.field "address" Decode.string)
        (Decode.field "version" Decode.int)


fetch : (Result Problem Organization -> msg) -> Cmd msg
fetch =
    Api.get
        "api/org"
        (Decode.field "item" decoder)


sites : (Result Problem (List Site) -> msg) -> Cmd msg
sites =
    Api.get
        "api/sites"
        (Decode.field "items" (Decode.list siteDecoder))


save : Organization -> Api.Write Organization
save org =
    { method = "PUT"
    , path = "api/org"
    , body =
        Encode.object
            [ ( "workingHours", Encode.list (\h -> Encode.object [ ( "weekday", Encode.int h.weekday ), ( "from", Encode.string h.from ), ( "to", Encode.string h.to ) ]) org.hours )
            , ( "speedyMeetings", Encode.bool org.speedy )
            , ( "version", Encode.int org.version )
            ]
    , decoder = Decode.field "item" decoder
    }


saveSite : Site -> Api.Write Site
saveSite site =
    { method = "PATCH"
    , path = Builder.relative [ "api", "sites", site.id ] []
    , body = Encode.object (( "version", Encode.int site.version ) :: siteFields site)
    , decoder = Decode.field "item" siteDecoder
    }


{-| A new site: the server gives it its id.
-}
addSite : Site -> Api.Write Site
addSite site =
    { method = "POST"
    , path = "api/sites"
    , body = Encode.object (siteFields site)
    , decoder = Decode.field "item" siteDecoder
    }


siteFields : Site -> List ( String, Encode.Value )
siteFields site =
    [ ( "name", Encode.string site.name )
    , ( "city", Encode.string site.city )
    , ( "address", Encode.string site.address )
    , ( "zone", Encode.string site.zone )
    , ( "country", Encode.string site.country )
    ]
