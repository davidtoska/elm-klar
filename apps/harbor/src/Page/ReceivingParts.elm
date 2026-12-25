module Page.ReceivingParts exposing (Desk, Row, Up, UpState(..), nextAfter, postedRows, rowsOf, scanNote, successorOf, toUpload)

{-| What the receiving desk keeps of a purchase, and what is worked out from it: the typed rows, the
files, and what is put aside for a purchase that is not on screen.
-}

import Api exposing (Failure)
import Api.Receiving exposing (Item, Posted)
import Context exposing (Context)
import Copy.Receiving as T
import File exposing (File)
import Klar.Autocomplete as Autocomplete
import Klar.DataGrid as Grid
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Scan


type alias Row =
    { id : String
    , title : String
    , sku : String
    , ean : String
    , expected : Int
    , received : Maybe Float
    , damaged : Maybe Float
    , bin : String
    }


type UpState
    = Sending
    | Staged String
    | UpFailed Failure


type alias Up =
    { id : Int, file : File, info : UploadQueue.FileInfo, state : UpState }


{-| What is typed for a purchase while another one is on screen. It is taken up again when the purchase is
chosen, unless the purchase was changed meanwhile.
-}
type alias Desk =
    { revision : Int
    , rows : List Row
    , grid : Grid.State String
    , counts : Scan.Tally
    , bin : Autocomplete.State String
    , note : String
    , uploads : List Up
    }


rowsOf : Item -> List Row
rowsOf item =
    List.map (\l -> { id = l.id, title = l.title, sku = l.sku, ean = l.ean, expected = l.expected, received = Nothing, damaged = Nothing, bin = "" }) item.lines


{-| The item after this one in the list (else the one before): what is selected once this one is
posted.
-}
successorOf : String -> List Item -> Maybe String
successorOf id items =
    let
        ids =
            List.map .id items

        after =
            ids |> List.drop 1 |> List.map2 Tuple.pair ids |> List.filter (\( a, _ ) -> a == id) |> List.map Tuple.second |> List.head

        before =
            List.map2 Tuple.pair ids (List.drop 1 ids) |> List.filter (\( _, b ) -> b == id) |> List.map Tuple.first |> List.head
    in
    case after of
        Just next ->
            Just next

        Nothing ->
            before


{-| What is chosen in the list that came after a posting: the successor, else the first that is left. A
purchase received in part stays in the list, also when it is the only one.
-}
nextAfter : Maybe String -> List Item -> Maybe Item
nextAfter successor items =
    case List.filter (\item -> Just item.id == successor) items of
        item :: _ ->
            Just item

        [] ->
            List.head items


postedRows : List Row -> List Posted
postedRows rows =
    rows
        |> List.filter (\r -> Maybe.withDefault 0 r.received > 0)
        |> List.map (\r -> { line = r.id, received = round (Maybe.withDefault 0 r.received), damaged = round (Maybe.withDefault 0 r.damaged), bin = r.bin })


scanNote : Context -> String -> List Row -> Scan.Outcome -> ( Theme.Tone, String )
scanNote ctx code rows outcome =
    let
        titleOf id =
            List.filter (\r -> r.id == id) rows |> List.head |> Maybe.map .title |> Maybe.withDefault id
    in
    case outcome of
        Scan.Added id ->
            ( Theme.Success, T.scanned ctx.locale (titleOf id) )

        Scan.Unknown ->
            ( Theme.Warning, T.unknownCode ctx.locale code )

        Scan.OverQuantity id ->
            ( Theme.Warning, T.overCode ctx.locale (titleOf id) )


toUpload : Up -> UploadQueue.Upload Int
toUpload up =
    UploadQueue.upload { id = up.id, file = up.info }
        |> UploadQueue.withStatus
            (case up.state of
                Sending ->
                    UploadQueue.transferring { sent = 0, total = Nothing }

                Staged _ ->
                    UploadQueue.completed

                UpFailed failure ->
                    UploadQueue.failed (Api.failureProblem failure)
            )
