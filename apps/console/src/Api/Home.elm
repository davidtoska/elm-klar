module Api.Home exposing (Attention, Checklist, ChecklistItem, Home, decoder)

{-| The organisation home (`GET /api/tenants/{id}/home`): the meters of the month, the next
invoice, the rows the caller may act on and the setup checklist.
-}

import Api.Billing as Billing
import Api.Usage as Usage exposing (Summary)
import Json.Decode as Decode exposing (Decoder)


type alias Attention =
    { kind : String
    , subject : String
    , ref : String
    , n : Int
    }


type alias ChecklistItem =
    { key : String
    , done : Bool
    , can : Bool
    }


type alias Checklist =
    { items : List ChecklistItem
    , done : Int
    }


type alias Home =
    { usage : Summary
    , upcoming : Maybe Billing.Next
    , attention : List Attention
    , checklist : Checklist
    }


decoder : Decoder Home
decoder =
    Decode.map4 Home
        (Decode.field "usage" Usage.summaryDecoder)
        (Decode.field "upcoming" (Decode.nullable Billing.upcomingDecoder))
        (Decode.field "attention"
            (Decode.list
                (Decode.map4 Attention
                    (Decode.field "kind" Decode.string)
                    (Decode.field "subject" Decode.string)
                    (Decode.field "ref" Decode.string)
                    (Decode.field "n" Decode.int)
                )
            )
        )
        (Decode.field "checklist"
            (Decode.map2 Checklist
                (Decode.field "items"
                    (Decode.list
                        (Decode.map3 ChecklistItem
                            (Decode.field "key" Decode.string)
                            (Decode.field "done" Decode.bool)
                            (Decode.field "can" Decode.bool)
                        )
                    )
                )
                (Decode.field "done" Decode.int)
            )
        )
