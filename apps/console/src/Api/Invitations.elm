module Api.Invitations exposing
    ( Created
    , Invitation
    , Offer
    , Preview
    , createBody
    , createdDecoder
    , decoder
    , listParams
    , offerDecoder
    , previewDecoder
    , statuses
    )

{-| The invitations of one tenant: the row, the answer of a create (the new rows with their
links), what the invite page offers (roles, seats), and the open accept page's preview.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Invitation =
    { id : Int
    , email : String
    , roleId : Int
    , roleName : String
    , status : String
    , invitedByName : String
    , createdAt : Time.Posix
    , expiresAt : Time.Posix
    , sentCount : Int
    , acceptLink : Maybe String
    }


statuses : List String
statuses =
    [ "pending", "accepted", "expired", "revoked" ]


decoder : Decoder Invitation
decoder =
    Decode.map8
        (\id email roleId roleName status invitedByName ( createdAt, expiresAt ) ( sentCount, link ) ->
            Invitation id email roleId roleName status invitedByName createdAt expiresAt sentCount link
        )
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "roleId" Decode.int)
        (Decode.field "roleName" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.field "invitedByName" Decode.string)
        (Decode.map2 Tuple.pair (Decode.field "createdAt" Json.momentOr) (Decode.field "expiresAt" Json.momentOr))
        (Decode.map2 Tuple.pair
            (Decode.field "sentCount" Decode.int)
            (Decode.maybe (Decode.field "acceptLink" Decode.string))
        )


{-| The answer of a create: the new invitations, each with its link, and the seats left.
-}
type alias Created =
    { items : List Invitation
    , seatsLeft : Int
    }


createdDecoder : Decoder Created
createdDecoder =
    Decode.map2 Created
        (Decode.field "items" (Decode.list decoder))
        (Decode.field "seatsLeft" Decode.int)


{-| What the invite page needs: the roles to offer, seats not taken, the price of one more.
-}
type alias Offer =
    { roles : List { id : Int, name : String }
    , seatsLeft : Int
    , seatMinor : Int
    , currency : String
    }


offerDecoder : Decoder Offer
offerDecoder =
    Decode.map4 Offer
        (Decode.field "roles" (Decode.list (Decode.map2 (\id name -> { id = id, name = name }) (Decode.field "id" Decode.int) (Decode.field "name" Decode.string))))
        (Decode.field "seatsLeft" Decode.int)
        (Decode.field "seatMinor" Decode.int)
        (Decode.field "currency" Decode.string)


createBody : List { email : String, roleId : Int } -> Encode.Value
createBody rows =
    Encode.object
        [ ( "invitations"
          , Encode.list (\r -> Encode.object [ ( "email", Encode.string r.email ), ( "roleId", Encode.int r.roleId ) ]) rows
          )
        ]


{-| What `GET /api/invitations/accept/{token}` says: a state, and for a valid token what the
card shows.
-}
type alias Preview =
    { state : String
    , tenantName : String
    , roleName : String
    , inviterName : String
    , email : String
    }


previewDecoder : Decoder Preview
previewDecoder =
    let
        text name =
            Decode.oneOf [ Decode.field name Decode.string, Decode.succeed "" ]
    in
    Decode.map5 Preview
        (Decode.field "state" Decode.string)
        (text "tenantName")
        (text "roleName")
        (text "inviterName")
        (text "email")


{-| The filter bar's `status` as the server's one-value parameter.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    Rule.valuesOf fields "status" request.rule
        |> Maybe.andThen List.head
        |> Maybe.map (\value -> [ ( "status", value ) ])
        |> Maybe.withDefault []
