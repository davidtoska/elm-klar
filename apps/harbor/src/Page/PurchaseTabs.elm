module Page.PurchaseTabs exposing (history, invoices, receipts)

{-| The Receipts, Invoices and History tabs of a purchase (H17): the receipts and supplier
invoices are the purchase's child records (the `related` list of its detail), the history is the
append-only audit of the record.
-}

import Api.Records exposing (Event, Record, personOf)
import Api.Supply exposing (Purchase)
import Context exposing (Context)
import Copy
import Copy.Record
import Copy.Status as Status
import Copy.Supply as T
import Date.Text
import Dict
import Html exposing (Html)
import Json.Decode as D
import Klar.Card as Card
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Route


number : String -> Record -> Int
number key record =
    Dict.get key record.data |> Maybe.andThen (D.decodeValue D.int >> Result.toMaybe) |> Maybe.withDefault 0


receipts : Context -> msg -> Purchase -> Html msg
receipts ctx noOp purchase =
    records ctx noOp "receipts" (T.noReceipts ctx.locale) purchase.receipts [ Table.int (Table.columnId "quantity") (T.receivedQty ctx.locale) (number "quantity") [ Table.footerSum ], Table.int (Table.columnId "damaged") (T.damaged ctx.locale) (number "damaged") [ Table.footerSum ] ]


invoices : Context -> msg -> Purchase -> Html msg
invoices ctx noOp purchase =
    records ctx noOp "invoices" (T.noInvoices ctx.locale) purchase.invoices [ Table.text (Table.columnId "reference") (T.reference ctx.locale) (Api.Records.stringData "reference") [] ]


records : Context -> msg -> String -> String -> List Record -> List (Table.Column Record msg) -> Html msg
records ctx noOp kind empty rows extra =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org
    in
    Table.view (\_ -> noOp)
        [ Table.ariaLabel (Copy.kind locale kind)
        , Table.rowId Ids.string .id
        , Table.remote (Remote.Loaded rows)
        , Table.columns
            ([ Table.link (Table.columnId "title") (T.number locale) { text = .title, target = \r -> Link.internal (Route.href (Route.forRecord org kind r.id)) } [ Table.minWidth 200 ] ]
                ++ extra
                ++ [ Table.text (Table.columnId "status") (T.statusColumn locale) (.status >> Status.name locale) []
                   , Table.text (Table.columnId "updated") (T.updated locale) (.updated >> Date.Text.short locale) [ Table.width 120 ]
                   ]
            )
        , Table.unpaged
        , Table.emptyState [ EmptyState.title empty ]
        , Table.settings ctx.settings
        ]
        (Table.init ("purchase-" ++ kind))


history : Context -> { a | history : List Event } -> Html msg
history ctx purchase =
    if List.isEmpty purchase.history then
        EmptyState.view [ EmptyState.title (T.noHistory ctx.locale), EmptyState.settings ctx.settings ]

    else
        Card.view [ Card.title (T.historyTab ctx.locale), Card.id "purchase-history" ]
            (List.map (event ctx) purchase.history)


event : Context -> Event -> Html msg
event ctx e =
    Layout.stack [ Layout.gap 1 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Text.strong (personOf e ++ " · " ++ e.action), Text.caption (Copy.Record.revisionOf ctx.locale e.revision ++ " · " ++ Date.Text.moment ctx.settings e.at) ]
        , Text.paragraph e.summary
        , Layout.divider
        ]
