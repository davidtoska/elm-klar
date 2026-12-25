module Api.Reports exposing (AuditChange, AuditRow, Period, auditRowDecoder, periodDecoder)

{-| What the periods page and the audit log read (written in run B4; S18, S21
and S22 replace them).
-}

import Api.Json exposing (andMap, nokMoney, posixDecoder, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)
import Time


type alias Period =
    { id : Int
    , label : String
    , start : String
    , end : String
    , status : String
    , requestedBy : String
    , requestedAt : String
    , closedBy : String
    , closedAt : String
    , note : String
    , entries : Int
    , drafts : Int

    -- open, and every earlier period is closed: the one to close now
    , next : Bool
    }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , detail : String
    , changes : List AuditChange
    }


type alias AuditChange =
    { field : String, from : Maybe String, to : Maybe String }


periodDecoder : Decoder Period
periodDecoder =
    Decode.succeed Period
        |> req "id" Decode.int
        |> req "label" Decode.string
        |> req "start" Decode.string
        |> req "end" Decode.string
        |> req "status" Decode.string
        |> req "requestedBy" Decode.string
        |> req "requestedAt" Decode.string
        |> req "closedBy" Decode.string
        |> req "closedAt" Decode.string
        |> req "note" Decode.string
        |> req "entries" Decode.int
        |> req "drafts" Decode.int
        |> req "next" Decode.bool


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    Decode.succeed AuditRow
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "userName" Decode.string
        |> req "action" Decode.string
        |> req "entity" Decode.string
        |> req "entityId" (Decode.nullable Decode.int)
        |> req "detail" Decode.string
        |> req "changes"
            (Decode.list
                (Decode.map3 AuditChange
                    (Decode.field "field" Decode.string)
                    (Decode.field "from" scalarText)
                    (Decode.field "to" scalarText)
                )
            )


scalarText : Decoder (Maybe String)
scalarText =
    Decode.oneOf
        [ Decode.null Nothing
        , Decode.map (Just << String.fromInt) Decode.int
        , Decode.map Just Decode.string
        , Decode.map (Just << String.fromFloat) Decode.float
        , Decode.map
            (Just
                << (\b ->
                        if b then
                            "true"

                        else
                            "false"
                   )
            )
            Decode.bool
        ]
