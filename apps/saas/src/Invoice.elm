module Invoice exposing
    ( CommentRow
    , HistoryRow
    , Invoice
    , InvoiceFields
    , OutboxItem
    , archive
    , columns
    , contractJson
    , create
    , customerField
    , decoder
    , dueDateField
    , encodeCreateInput
    , encodeUpdateInput
    , exportUrl
    , get
    , list
    , listComments
    , listHistory
    , listOutbox
    , moneyAmountMajor
    , notesField
    , numberField
    , postComment
    , restore
    , totalField
    , transition
    , update
    )

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as Api
import Klar.Date as Date exposing (Date)
import Klar.Entity as Entity exposing (Entity, Field)
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Remote as Remote
import Klar.Settings exposing (Settings)
import Klar.Table as Table


type alias InvoiceFields =
    { number : String
    , customer : String
    , notes : Maybe String
    , total : Money
    , dueDate : Maybe Date
    }


type alias Invoice =
    Entity InvoiceFields


type alias OutboxItem =
    { id : Int
    , channel : String
    , recipient : String
    , subject : String
    , status : String
    , createdAt : String
    }


numberField : Field InvoiceFields String
numberField =
    Entity.text "number" .number
        |> Entity.label { en = "Number", nb = "Nummer" }
        |> Entity.readOnly
        |> Entity.sortable
        |> Entity.searchable


customerField : Field InvoiceFields String
customerField =
    Entity.text "customer" .customer
        |> Entity.label { en = "Customer", nb = "Kunde" }
        |> Entity.required
        |> Entity.maxLength 120
        |> Entity.sortable
        |> Entity.searchable


notesField : Field InvoiceFields (Maybe String)
notesField =
    Entity.optionalText "notes" .notes
        |> Entity.label { en = "Notes", nb = "Notater" }
        |> Entity.maxLength 2000
        |> Entity.detailOnly


totalField : Field InvoiceFields Money
totalField =
    Entity.money "total" .total
        |> Entity.label { en = "Total", nb = "Sum" }
        |> Entity.sortable


dueDateField : Field InvoiceFields (Maybe Date)
dueDateField =
    Entity.optionalDate "dueDate" .dueDate
        |> Entity.label { en = "Due date", nb = "Forfallsdato" }
        |> Entity.sortable
        |> Entity.filterable


decoder : Decoder Invoice
decoder =
    Decode.succeed InvoiceFields
        |> Entity.decode numberField
        |> Entity.decode customerField
        |> Entity.decode notesField
        |> Entity.decode totalField
        |> Entity.decode dueDateField
        |> Entity.decoder


encodeCreateInput : InvoiceFields -> Encode.Value
encodeCreateInput fields =
    Entity.encodeInput
        [ Entity.encodeField numberField
        , Entity.encodeField customerField
        , Entity.encodeField notesField
        , Entity.encodeField totalField
        , Entity.encodeField dueDateField
        ]
        fields


encodeUpdateInput : Int -> InvoiceFields -> Encode.Value
encodeUpdateInput ver fields =
    Entity.encodeVersionedInput ver
        [ Entity.encodeField numberField
        , Entity.encodeField customerField
        , Entity.encodeField notesField
        , Entity.encodeField totalField
        , Entity.encodeField dueDateField
        ]
        fields


columns : Locale -> List (Table.Column Invoice msg)
columns locale =
    [ Entity.column locale numberField
    , Entity.column locale customerField
    , Entity.column locale totalField
    , Entity.column locale dueDateField
    ]


contractJson : Encode.Value
contractJson =
    Entity.encodeContract "invoices"
        [ Entity.contract numberField
        , Entity.contract customerField
        , Entity.contract notesField
        , Entity.contract totalField
        , Entity.contract dueDateField
        ]


moneyAmountMajor : Money -> Float
moneyAmountMajor m =
    toFloat (Money.toMinor m) / 100


client : Settings -> Api.Client
client settings =
    Api.defaultClient
        |> Api.withBasePath "/apps/invoices/api"
        |> Api.withSettings settings


list : Settings -> Table.Query -> (Result Remote.Problem (Api.Page Invoice) -> msg) -> Cmd msg
list settings query msg =
    Api.get (client settings) (Api.listUrl "/invoices" query) (Api.pageDecoder decoder) msg


get : Settings -> Int -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
get settings invoiceId msg =
    Api.get (client settings) ("/invoices/" ++ String.fromInt invoiceId) decoder msg


create : Settings -> Api.Key -> InvoiceFields -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
create settings key fields msg =
    Api.post (client settings) key "/invoices" (encodeCreateInput fields) decoder msg


update : Settings -> Api.Key -> Int -> Int -> InvoiceFields -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
update settings key invoiceId ver fields msg =
    Api.put (client settings) key ("/invoices/" ++ String.fromInt invoiceId) (encodeUpdateInput ver fields) decoder msg


transition : Settings -> Api.Key -> Int -> Int -> String -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
transition settings key invoiceId ver eventName msg =
    let
        body =
            Encode.object
                [ ( "event", Encode.string eventName )
                , ( "version", Encode.int ver )
                ]
    in
    Api.post (client settings) key ("/invoices/" ++ String.fromInt invoiceId ++ "/transition") body decoder msg


archive : Settings -> Api.Key -> Int -> Int -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
archive settings key invoiceId ver msg =
    Api.post (client settings) key ("/invoices/" ++ String.fromInt invoiceId ++ "/archive") (Encode.object [ ( "version", Encode.int ver ) ]) decoder msg


restore : Settings -> Api.Key -> Int -> Int -> (Result Remote.Problem Invoice -> msg) -> Cmd msg
restore settings key invoiceId ver msg =
    Api.post (client settings) key ("/invoices/" ++ String.fromInt invoiceId ++ "/restore") (Encode.object [ ( "version", Encode.int ver ) ]) decoder msg


exportUrl : String
exportUrl =
    "/apps/invoices/api/invoices/export"


listOutbox : Settings -> (Result Remote.Problem (Api.Page OutboxItem) -> msg) -> Cmd msg
listOutbox settings msg =
    Api.get (client settings) "/outbox" (Api.pageDecoder outboxDecoder) msg


outboxDecoder : Decoder OutboxItem
outboxDecoder =
    Decode.map6 OutboxItem
        (Decode.field "id" Decode.int)
        (Decode.field "channel" Decode.string)
        (Decode.field "recipient" Decode.string)
        (Decode.field "subject" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.field "createdAt" Decode.string)


type alias HistoryRow =
    { id : Int
    , at : String
    , actor : String
    , action : String
    , summary : String
    }


listHistory : Settings -> Int -> (Result Remote.Problem (List HistoryRow) -> msg) -> Cmd msg
listHistory settings invoiceId msg =
    Api.get (client settings)
        ("/history/invoice/" ++ String.fromInt invoiceId)
        (Decode.field "items" (Decode.list historyRowDecoder))
        msg


historyRowDecoder : Decoder HistoryRow
historyRowDecoder =
    Decode.map5 HistoryRow
        (Decode.field "id" Decode.int)
        (Decode.field "at" Decode.string)
        (Decode.field "userName" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.field "summary" Decode.string)


type alias CommentRow =
    { id : Int
    , authorName : String
    , body : String
    , createdAt : String
    }


listComments : Settings -> Int -> (Result Remote.Problem (List CommentRow) -> msg) -> Cmd msg
listComments settings invoiceId msg =
    Api.get (client settings)
        ("/comments/invoice/" ++ String.fromInt invoiceId)
        (Decode.field "items" (Decode.list commentRowDecoder))
        msg


postComment : Settings -> Api.Key -> Int -> String -> (Result Remote.Problem CommentRow -> msg) -> Cmd msg
postComment settings key invoiceId bodyText msg =
    Api.post (client settings)
        key
        ("/comments/invoice/" ++ String.fromInt invoiceId)
        (Encode.object [ ( "body", Encode.string bodyText ) ])
        commentRowDecoder
        msg


commentRowDecoder : Decoder CommentRow
commentRowDecoder =
    Decode.map4 CommentRow
        (Decode.field "id" Decode.int)
        (Decode.field "authorName" Decode.string)
        (Decode.field "body" Decode.string)
        (Decode.field "createdAt" Decode.string)
